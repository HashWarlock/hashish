// Run Roam's actual retirement, crash gate, retry loop and crash-test driver.
// Chord owns the persistent job rows. The adapter controls the clock, the
// watchable registrations and when a fresh host takes the next reservation.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';
import {storeReference} from './vroom-store-reference.mjs';

const [repo,mode]=process.argv.slice(2);
assert.ok(repo && ['--check','--write'].includes(mode) && process.argv.length===4);
const {revision,sqliteBackend,openStore,openNodeSqliteDatabase,context,Batch,Documents,
  defineDocument,obj,int,str,opt,bool,defineJob,JobRecords}=await storeReference(repo,{jobs:true});
const source=(name,start,end)=>{
  const text=execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',
    revision+':apps/roam/'+name],{encoding:'utf8'});
  const a=text.indexOf(start), b=end?text.indexOf(end,a):text.length;
  assert.ok(a>=0&&b>a);
  return text.slice(a,b).replace(/^export /gm,'');
};
const js=stripTypeScriptTypes([
  source('src/things/calls.ts','type Watched ='),
  source('src/things/jobs.ts','const Retries ='),
  source('src/things/lifecycle.ts','export const RetireArgs ='),
  source('test/things/jobs.test.ts','async function crashedFiveTimes(', '/** `list`'),
].join('\n'));
const tick=()=>new Promise(resolve=>setImmediate(resolve));
const store=await openStore(await sqliteBackend(await openNodeSqliteDatabase(':memory:')),context,{outbox:true});
const fail=e=>{throw e};
const data={revision,crashes:0,reports:[],gates:[],calls:[],delays:[],attempts:[]};
const fixtureArgs={thing:'roadmap-42',kind:'card'};
const watches=()=>({value:new Map(),pending:new Set()});
const until=(ref,test,ctx)=>new Promise(resolve=>{
  const check=()=>{if(test(ref.value)){ref.pending.delete(check);resolve(ref.value)}};
  ref.pending.add(check);
  ctx?.abortSignal?.addEventListener('abort',()=>ref.pending.delete(check),{once:true});
  check();
});
const publish=async(ref,name,value)=>{
  ref.value=new Map(ref.value).set(name,{value});
  for(const check of ref.pending)check();
  await tick();
};
const helpers={
  obj,int,str,opt,bool,ThingOrWorkspaceId:str(),KindName:str(),context,open,until,
  thingsPlugin:{
    registry:name=>name,id:name=>'pi.things.'+name,
    document:(name,options)=>defineDocument(name,options),
    job:(name,options)=>defineJob('pi.things.'+name,{...options,concurrency:64}),
  },
  sleep:async delay=>{data.delays.push(delay)},
  reportError:()=>{},
  withCancel(ctx){
    const ac=new AbortController();
    return {context:{...ctx,abortSignal:ac.signal},cancel:()=>ac.abort()};
  },
  awaitWithContext:pending=>pending,
  ids:{workspace:path=>path},
  eventually:async(read,done)=>{await tick();assert.ok(done(read()))},
};
const {serveLifecycle,Retire,crashedFiveTimes,RunningCalls}=Function(...Object.keys(helpers),
  '"use strict";\n'+js+'\nreturn {serveLifecycle,Retire,crashedFiveTimes,RunningCalls};')(...Object.values(helpers));

async function open(path){
  const owner={label:path,batch:new Batch(fail,context.telemetry.metrics),context,store:{store,owner:path},
    fail,report:fail,committed(){},telemetry:context.telemetry};
  const documents=new Documents(owner);
  documents.hydrate(new Map(),[],context);
  await documents.load(context);
  const errors=[],invoked=[],finishing=[];
  const records=new JobRecords(Retire,{...owner,documents,host:{report:e=>errors.push(e)},countRuns(){},held(){}});
  const tx=fn=>documents.tx(fn,documents.own,context);
  const handle={start:(args,ctx,opts)=>tx(t=>records.stage(t,args,ctx,opts))};
  await records.load(context);
  records.attach({invoke:r=>invoked.push(r),finish:r=>finishing.push(r)});
  await tick();
  return {path,errors,records,invoked,finishing,tx,handle,
    crash:async()=>{assert.ok(!invoked.length&&!finishing.length);data.crashes++},
    reserve:async()=>{await tick();const r=invoked.shift();assert.ok(r);await tx(t=>records.reserve(t,r));return r},
  };
}
const hooks=watches(),cleanups=watches();
const kind={deleted:async()=>data.calls.push('demo.kind')};
const cleanup={retire:async()=>data.calls.push('demo.records')};
const incarnation='recovery';
const calls=new RunningCalls();
const bindings={hooks,cleanups,incarnation:()=>incarnation,calls:()=>calls,
  recordOwners:async()=>['demo.records','demo.notes'],
  deleteOf:row=>({kind:'hook',deleted:hooks.value.get(row.kind).value.deleted})};
const bind=w=>{
  let impl;
  const api=serveLifecycle({job(def,ops){assert.equal(def,Retire);impl=ops;return w.handle}},bindings);
  return {api,impl};
};
const first=await open('retirement');
const {api}=bind(first);
await api.retire(fixtureArgs,context);
await api.retire({...fixtureArgs,kind:'post'},context);
assert.equal(first.records.running.value.length,1);
const reserved=await first.reserve();
const last=await crashedFiveTimes(first,w=>w.reserve());
data.reports=last.errors.map(e=>e.kind);
const {impl}=bind(last);
const failed=last.finishing[0];
assert.equal(failed.outcome.error.kind,'restart_limit');
await last.tx(t=>{
  last.records.staging(t).finishing=failed;
  impl.finish(last.records.outcomeOf(failed,context),{start:(job,args,opts)=>{
    assert.equal(job,last.handle);
    return last.records.stage(t,args,context,opts);
  }});
  last.records.change(t,{kind:'delete',run:failed});
});
await tick();
assert.equal(last.records.running.value.length,1);
const fresh=await last.reserve();
assert.notEqual(fresh.id,reserved.id);
assert.equal(fresh.key,fixtureArgs.thing);
assert.deepEqual({...fresh.args},{...fixtureArgs,crashedIn:incarnation});
data.target=fresh.args.thing;
const state={value:{attempts:0},async change(edit){edit(this.value)}};
const ctx={incarnation,state};
await publish(hooks,'card',kind);
await publish(cleanups,'demo.records',cleanup);
let attempt=0;
await publish(cleanups,'demo.notes',{retire:async()=>{
  data.calls.push('demo.notes');
  data.attempts.push(state.value.attempts);
  if(++attempt<=9)throw new Error('retry fixture');
}});
const running=impl.run(fresh.args,ctx);
await tick();
data.gates.push(!!state.value.passed);
await publish(hooks,'card',kind);
data.gates.push(!!state.value.passed);
await publish(hooks,'unrelated',{});
data.gates.push(!!state.value.passed);
await publish(cleanups,'demo.other',{});
data.gates.push(!!state.value.passed);
assert.equal(data.calls.length,0);
await publish(cleanups,'demo.records',{...cleanup});
await running;
assert.equal(hooks.pending.size+cleanups.pending.size,0);
data.gates.push(!!state.value.passed);
assert.equal(state.value.attempts,9);
assert.equal(data.calls.length,30);
await impl.run(fresh.args,ctx); // A store reload, same process and state.
await impl.run(fresh.args,{incarnation:'next',state:{value:{attempts:0}}});
assert.equal(data.calls.length,36);
assert.equal(calls.size,0);
await store.close(context);
const fixture=new URL('../hashish/testing/testdata/pi-thing-recovery.json',import.meta.url);
const text=JSON.stringify(data,null,2)+'\n';
if(mode==='--write')writeFileSync(fixture,text);
else assert.equal(readFileSync(fixture,'utf8'),text);
console.log('Pi retirement compared across '+data.crashes+' crashes, '+data.calls.length+' hook calls and '+data.delays.length+' retry delays.');
