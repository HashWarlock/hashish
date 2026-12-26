// Execute the pinned job records against Pi's actual transaction and SQLite
// implementations. The harness supplies only the host and dispatch schedule.
import assert from 'node:assert/strict';
import {readFileSync,writeFileSync} from 'node:fs';
import {storeReference} from './vroom-store-reference.mjs';

const [repo,mode]=process.argv.slice(2);
assert.ok(repo && ['--check','--write'].includes(mode) && process.argv.length===4);
const {revision,sqliteBackend,openStore,openNodeSqliteDatabase,context,Batch,Documents,
  defineDocument,obj,int,str,defineJob,JobRecords,JobRun,storedRun,nextDelay}=
  await storeReference(repo,{jobs:true});
const store=await openStore(await sqliteBackend(await openNodeSqliteDatabase(':memory:')),context,{outbox:true});
const fail=e=>{throw e};
const progress=defineDocument('progress',{version:1,schema:obj({n:int()}),initial:()=>({n:0}),persist:true});
const definition=(version=1,resume='rerun',state=progress)=>defineJob('release.check',{
  version,args:obj({service:str()}),result:str(),concurrency:1,persist:{resume},...(state?{state}:{})});
const job=definition();
const args={service:'billing'};
const phases=[];
const run=new JobRun('run',1,job.fingerprint,'review',args,'pending');
for(const phase of ['pending','running','stopped','finishing','blocked','blocked']){
  run.phase=phase;
  if(phase==='blocked')run.blocked=run.blocked?'version':'finish_failed';
  phases.push(run.entryFor({n:0},args));
}
const tick=()=>new Promise(resolve=>setImmediate(resolve));
const normalize=x=>JSON.parse(JSON.stringify(x,(k,v)=>k==='id'?'run':v));
const reports=[];
async function open(label,def=job,activate=true){
  const owner={label,batch:new Batch(fail,context.telemetry.metrics),context,store:{store,owner:label},
    fail,report:fail,committed(){},telemetry:context.telemetry};
  const documents=new Documents(owner);
  documents.hydrate(new Map(),[],context);
  await documents.load(context);
  const records=new JobRecords(def,{...owner,documents,host:{report:e=>reports.push(e.kind)},
    countRuns(){},held(){}});
  const invoked=[],finishing=[];
  const attach=()=>records.attach({invoke:r=>invoked.push(r),finish:r=>finishing.push(r)});
  const tx=fn=>documents.tx(fn,documents.own,context);
  const start=(data=args,key='review')=>tx(t=>records.stage(t,data,context,{key}));
  await records.load(context);
  if(activate)attach();
  await tick();
  return {records,tx,start,invoked,finishing,attach,
    reserve:async()=>{const r=invoked.shift();assert.ok(r);await tx(t=>records.reserve(t,r));return r},
    entries:()=>normalize(records.running.value)};
}
const p=await open('review');
const handle=await p.start();
await tick();
const stages=[p.entries()];
assert.equal((await p.start({service:'other'})).id,handle.id);
await assert.rejects(p.start({unknown:1}),{code:'invalid'});
await assert.rejects(p.start(args,'another'),{code:'unavailable',reason:'busy'});
const accepted=await p.reserve();
const stored=storedRun(accepted);
stages.push(p.entries());
p.records.settled(accepted,{kind:'done',result:'passed'});
await tick();
stages.push(p.entries());
assert.equal(p.finishing.length,1);
const retry=await open('review');
assert.equal(retry.invoked.length,0);
const pending=retry.finishing[0];
stages.push(retry.entries());
await retry.records.record(pending,{kind:'delete',run:pending});
const done=normalize(await pending.handle.outcome(context));
stages.push((await open('review')).entries());

const abandon=await open('abandon',definition(1,'abandon'));
await abandon.start();
await tick();
await abandon.reserve();
const abandoned=await open('abandon',definition(1,'abandon'));
const restart=normalize(abandoned.finishing[0].outcome);

const stop=await open('cancel',job,false);
const cancel=await stop.start();
await stop.records.abort(cancel.id,context);
const cancelled=await open('cancel');
assert.equal(cancelled.invoked.length,0);
const aborted=normalize(cancelled.finishing[0].outcome);

let interrupted=await open('interrupted');
await interrupted.start();
await tick();
const restarts=[];
for(let i=0;i<5;i++){
  await interrupted.reserve();
  interrupted=await open('interrupted');
  const current=interrupted.invoked[0]??interrupted.finishing[0];
  restarts.push({phase:current.phase,restarts:current.restarts});
}
const limit=normalize(interrupted.finishing[0].outcome);
const blocked=await open('version');
const old=await blocked.start();
await tick();
await blocked.reserve();
const newer=await open('version',definition(2,'rerun',null));
const mismatch=newer.entries();
assert.equal(newer.invoked.length,0);
assert.equal(await newer.records.abort(old.id,context),'marked');
const retired=(await open('version')).entries();
const delays=[];
for(let i=0;i<4;i++)delays.push(nextDelay(delays.at(-1)));
await store.close(context);
const result={revision,definition:{name:job.name,version:job.version,args:job.args.normal,result:job.result.normal,
 state:{name:progress.name,schema:progress.schema,version:1,initial:{n:0},persist:true},
 concurrency:job.concurrency,persist:job.persist},phases,stages,stored,done,aborted,restart,
 restarts,limit,mismatch,retired,reports,delays};
const fixture=new URL('../hashish/internal/durable/testdata/pi-jobs.json',import.meta.url);
const text=JSON.stringify(result,null,2)+'\n';
if(mode==='--write')writeFileSync(fixture,text);
else assert.equal(readFileSync(fixture,'utf8'),text);
console.log('Pi jobs match on reservation, outcome, retry, cancellation, interruptions and retirement');
