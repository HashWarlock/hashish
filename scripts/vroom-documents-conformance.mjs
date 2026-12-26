// Run the actual document definitions, trackers, line, seal and SQLite
// store from the pinned Pi tree. The test controls only scheduling.
import assert from 'node:assert/strict';
import {readFileSync,writeFileSync} from 'node:fs';
import {storeReference} from './vroom-store-reference.mjs';

const [repo,mode]=process.argv.slice(2);
assert.ok(repo && ['--check','--write'].includes(mode) && process.argv.length===4);
const {revision,sqliteBackend,openStore,openNodeSqliteDatabase,context,Batch,
  Documents,SealToken,defineDocument,obj,int,str}=await storeReference(repo,{documents:true});
const store=await openStore(await sqliteBackend(await openNodeSqliteDatabase(':memory:')),context,{outbox:true});
const fail=error=>{throw error};
const batch=new Batch(fail,context.telemetry.metrics);
const owner={label:'releases',batch,context,store:{store,owner:'releases'},fail,
  report:fail,committed(){},telemetry:context.telemetry};
const keyed=defineDocument('billing',{schema:obj({n:int()}),version:1,initial:()=>({n:0}),keyed:true,persist:true});
const singleton=defineDocument('status',{schema:obj({s:str()}),version:1,initial:()=>({s:'draft'}),persist:true});
const declared=new Map([keyed,singleton].map(d=>[d.name,d]));
const open=async()=>{
  const docs=new Documents(owner);
  const handles=token=>[docs.declare(keyed,token,{}),docs.declare(singleton,token,{})];
  const [billing,status]=handles(docs.own);
  docs.hydrate(declared,[],context);
  await docs.load(context);
  const pair=async()=>[(await billing.get('us',context))?.n??null,status.value.s];
  async function update(tx,n,s) {
    (await tx.draft(billing,'us')).n=n;
    (await tx.draft(status)).s=s;
  }
  return {docs,handles,billing,status,pair,update};
};
const {docs,handles,billing,status,pair,update}=await open();
const start=await pair();
await docs.tx(tx=>update(tx,1,'ready'),docs.own,context);
const ready=await pair();
const invalid=defineDocument('billing',{schema:obj({n:str()}),version:1,initial:()=>({n:''}),keyed:true,persist:true});
assert.throws(()=>docs.check(invalid),/schema changed/);
const annotated=defineDocument('billing',{schema:{...keyed.schema,title:'Billing'},version:1,initial:()=>({n:0}),keyed:true,persist:true});
docs.check(annotated);
assert.equal(annotated.fingerprint,keyed.fingerprint);
// A cut must make room for a new attempt while the old callback is still waiting.
const attempt=new SealToken();
const [cached]=handles(attempt);
const drafted=Promise.withResolvers(),resume=Promise.withResolvers();
const first=docs.tx(async tx=>{
  await update(tx,2,'hidden');
  drafted.resolve();
  await resume.promise;
},attempt,context);
await drafted.promise;
const during=await pair();
const blocked=docs.tx(()=>assert.fail('sealed callback ran'),attempt,context);
const blockedResult=assert.rejects(blocked,{code:'released'});
docs.fence(attempt);
await blockedResult;
const afterCut=await pair();
await docs.tx(tx=>update(tx,3,'successor'),docs.own,context);
resume.resolve();
await assert.rejects(first,{code:'released',reason:'discarded'});
const successor=await pair();
assert.equal((await cached.get('us',context)).n,successor[0]);
await assert.rejects(cached.get('cold',context),{code:'released'});

// Gate the backend once just before admission, then once just after.
const commit=store.commit.bind(store);
async function race(admitted) {
  const token=new SealToken();
  const held=Promise.withResolvers(),resume=Promise.withResolvers(),finished=Promise.withResolvers();
  store.commit=async(writes,fence,ctx)=>{
    try {
      if(!admitted) {
        held.resolve();
        await resume.promise;
      } else {
        writes=[...writes,{order:'write',apply:async()=>{
          held.resolve();
          await resume.promise;
          return [];
        }}];
      }
      return await commit(writes,fence,ctx);
    }finally{finished.resolve()}
  };
  const writing=docs.tx(tx=>update(tx,4,'approved'),token,context);
  await held.promise;
  docs.fence(token);
  if(!admitted)await assert.rejects(writing,{code:'released',reason:'discarded'});
  const before=await pair();
  resume.resolve();
  if(admitted)await writing;
  await finished.promise;
  store.commit=commit;
  return {before,after:await pair(),revision:store.lastSeq};
}
const early=await race(false),late=await race(true);
docs.end();

// A deterministic clock observes Pi's real pin, sweep and reactivation.
const {now}=Date, schedule=globalThis.setTimeout,cancel=globalThis.clearTimeout;
let elapsed=0,timer;
Date.now=()=>elapsed;
globalThis.setTimeout=(fn,delay)=>timer={fn,delay};
globalThis.clearTimeout=id=>{if(timer===id)timer=undefined};
const pins=[];
let restored;
try {
  const next=await open();
  const slot=next.billing.slot;
  const a=slot.pin('us',context),b=slot.pin('us',context);
  await slot.ensure('us',context);
  const resident=()=>pins.push(slot.current('us')!==undefined);
  resident();
  a(); a(); resident();
  b(); resident();
  const deadline=timer.delay;
  elapsed=deadline-1;
  timer.fn();
  await next.docs.settled();
  resident();
  elapsed++;
  timer.fn();
  await next.docs.settled();
  resident();
  restored=await next.pair();
  resident();
  next.docs.end();
}finally{
  Date.now=now;
  globalThis.setTimeout=schedule;
  globalThis.clearTimeout=cancel;
}
await store.close(context);
const result={revision,definitions:[keyed,singleton].map(({name,schema,version,keyed,persist,fingerprint})=>
  ({name,schema,version,keyed,persist,fingerprint})),start,ready,during,afterCut,successor,early,late,
  retentionMs:elapsed,pins,restored};
const fixture=new URL('../hashish/internal/durable/testdata/pi-documents.json',import.meta.url);
const text=JSON.stringify(result,null,2)+'\n';
if(mode==='--write')writeFileSync(fixture,text);
else assert.equal(readFileSync(fixture,'utf8'),text);
console.log('Pi document contracts, cancellation, admission, pins and reactivation match');
