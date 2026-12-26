// Node 24. Append real Pi Durable batches to independent, clean memory stores.
// Receipt callbacks observe the main marker before post-commit reclamation.
import assert from 'node:assert/strict';
import { readFileSync, writeFileSync } from 'node:fs';
import { dir, filesystem, reference } from './vroom-jsonl-reference.mjs';

const [repo,mode]=process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length!==4)
  throw Error('Usage: node scripts/vroom-jsonl-commit-conformance.mjs <pi-repository> --check|--write');
const {revision,JsonlStorage,commit}=await reference(repo);
const cases=[];
const main='main.jsonl';
const source=async (...batches)=>(await commit(...batches)).reclaimed;

async function check(name,files,batches,accepted=batches.length) {
  assert.ok(!cases.some(row=>row.name===name));
  assert.ok(batches.length>=1 && batches.length<=64);
  const markers=files[main].split('\n').filter(Boolean).map(line=>JSON.parse(line));
  // expectedSequence is the Vroom precondition, not a Pi commit argument.
  const request={expectedSequence:markers.at(-1)?.seq ?? 0,batches};
  const before=structuredClone(request);
  const fs=filesystem(files);
  const store=await JsonlStorage.open(dir,fs,{});
  assert.deepEqual(fs.snapshot(),files,'Source required repair: '+name);
  const receipts=[];
  let published;
  const result=await store.commit(batches,(index,seq)=>{
    receipts.push([index,seq]);
    const snapshot=fs.snapshot();
    if (published) assert.deepEqual(snapshot,published,name);
    published=snapshot;
  },{});
  const reclaimed=fs.snapshot();
  await store.close({});
  const stored=result.stored;
  const refused=result.kind==='refused';
  assert.deepEqual(request,before,name);
  assert.equal(stored,accepted,name);
  assert.equal(refused,accepted<batches.length,name);
  assert.deepEqual(receipts,Array.from({length:stored},(_,i)=>[i,request.expectedSequence+i+1]),name);
  if (stored===0) assert.deepEqual(reclaimed,files,name);

  // A stop immediately after a receipt must recover the same final bytes.
  const reopened=filesystem(published ?? files);
  const recovered=await JsonlStorage.open(dir,reopened,{});
  await recovered.close({});
  assert.deepEqual(reopened.snapshot(),reclaimed,name);
  cases.push({name,files,request,stored,refused,receipts,published:published ?? files,reclaimed});
}

const room=(id,extra={})=>({type:'conversation',value:{id,...extra}});
const entry=(id,data,extra={})=>({type:'entry',value:{id,conversationId:1,kind:'note',data,...extra}});
const task=(id,state,extra={})=>({type:'task',value:{
  id,conversationId:1,kind:'review',version:1,input:null,background:false,abortRequested:false,state,...extra,
}});
const pending={status:'pending',checkpoint:0};
const running={status:'running',checkpoint:1};
const terminal={status:'terminal',outcome:{status:'completed',result:'accepted'}};
const submission=(status,fields={})=>({type:'submission',value:{
  id:6,conversationId:1,type:'input',requestId:'review',status,...fields,
}});
const base=(count,version=1)=>({kind:'base',version,value:{count}});
const delta=(count,version=1)=>({kind:'delta',version,ops:[['s',['count'],count]]});
const create=(record,count=0)=>({type:'document.create',record,content:base(count)});
const change=(id,content)=>({type:'document.change',id,content});
const retire=id=>({type:'document.retire',id});
const copy=(record,id,at='current')=>({type:'document.copy',record,source:{id,at}});
const root=room(1);
const empty={[main]:''};
const initial=await source([root]);
const scope=conversationId=>({kind:'conversation',conversationId});
const plan={id:3,kind:'plan',scope:scope(1),history:'rewindable',fork:'asOf'};
const latest={...plan,history:'latest',fork:'current'};
const session={id:3,kind:'settings',scope:{kind:'session'}};

await check('first-marker',empty,[[root,entry(2,'Map 🧭')]]);
await check('empty-batch',initial,[[]]);
await check('multiple-batches',initial,[[entry(2,'First')],[],[entry(3,'Second',{head:2})]]);
const gap=await source([root],[entry(2,'Earlier')]);
gap[main]=gap[main].replace('"seq":2','"seq":9');
await check('noncontiguous-source',gap,[[entry(3,'After gap')],[entry(4,'Next')]]);
await check('fork-and-submission-metadata',initial,[
  [task(2,pending),submission('queued')],
  [entry(3,'Scope',{head:3}),submission('placed',{entry:3})],
  [room(4,{parent:{conversationId:1,at:3},owner:{conversationId:1,taskId:2}}),
   entry(5,'Reviewed',{byTaskId:2}),submission('done',{entry:3,answer:5})],
]);

// Sidecar ordinals advance across files, restart at each batch and count
// repeated writes to a live task. A terminal record lives in the main log.
await check('interleaved-ordinals',initial,[
  [task(2,pending),create(plan),task(4,pending),task(2,running),entry(5,'Review')],
  [change(3,delta(1)),task(4,running),task(2,running,{abortRequested:true})],
]);
const live=await source([root,task(2,pending)]);
await check('live-to-terminal',live,[[task(2,running)],[task(2,terminal)]]);
await check('terminal-in-same-batch',initial,[[task(2,pending),task(2,running),task(2,terminal)]]);
await check('task-and-session-retirement',live,[
  [create(session),create({id:4,kind:'scratch',scope:{kind:'task',taskId:2}})],
  [retire(3),task(2,terminal),retire(4)],
]);

const current=await source([root,create(latest)],[change(3,delta(1))]);
await check('latest-replace-and-append',current,[
  [change(3,base(2,2))],[change(3,delta(3,2))],[change(3,delta(4,2))],
]);
await check('latest-repeated-replacement',current,[
  [change(3,base(2))],[change(3,delta(3))],[change(3,base(4))],[change(3,delta(5))],
]);
await check('latest-retire-and-recreate',current,[
  [create({...latest,id:4},7),retire(3)],[change(4,delta(8))],
]);
const timeline=await source([root,create(plan)],[change(3,delta(1))]);
await check('rewindable-retains-history',timeline,[
  [change(3,base(2,2))],[change(3,delta(3,2))],[retire(3),create({...plan,id:4},4)],
]);

// Pi resolves a document.copy into a document.create and a materialized base
// before encoding. A copy can use an earlier batch but never its own edits.
const target={...plan,id:5,scope:scope(4)};
await check('copy-current-after-prior-batch',timeline,[
  [change(3,base(2,2))],[change(3,delta(3,2))],[room(4),copy(target,3)],
]);
await check('copy-retired-rewindable-at-prior-point',timeline,[
  [retire(3)],[room(4),copy(target,3,2)],
]);
await check('copy-historical-and-current',timeline,[
  [room(4),room(6),copy(target,3,1),copy({...target,id:7,scope:scope(6)},3)],
]);
await check('copy-latest-current',current,[[room(4),copy({...latest,id:5,scope:scope(4)},3)]]);
await check('copy-source-changed-after-copy',timeline,[[room(4),copy(target,3),change(3,delta(2))]],0);
await check('copy-source-retired-before-copy',timeline,[[retire(3),room(4),copy(target,3,1)]],0);
await check('copy-unavailable-source',initial,[[room(4),copy(target,3)]],0);
await check('copy-before-creation',timeline,[[room(4),copy(target,3,0)]],0);
await check('copy-latest-history-unavailable',current,[[room(4),copy({...latest,id:5,scope:scope(4)},3,1)]],0);
const single=await source([root,create(plan)]);
for (const [name,record] of [
  ['kind',{...target,kind:'other'}],['key',{...target,key:''}],
  ['fork',{...target,fork:'initial'}],['scope',{id:5,kind:'plan',scope:{kind:'session'}}],
]) {
  await check('copy-mismatched-'+name,single,[[room(4),copy(record,3)]],0);
}
await check('copy-mismatched-history',current,[[room(4),copy({...target,fork:'current'},3)]],0);

// Preparation rejects a whole batch. Earlier receipts stand and later
// batches are never attempted, even when independently valid.
await check('global-id-conflict',initial,[[entry(1,'Duplicate')]],0);
await check('duplicate-id-within-batch',initial,[[task(2,pending),entry(2,'Conflict')]],0);
await check('occupied-address',single,[[create({...plan,id:4})]],0);
await check('two-changes-to-one-document',single,[[change(3,delta(1)),change(3,delta(2))]],0);
await check('version-change-needs-base',single,[[change(3,delta(1,2))]],0);
await check('refused-after-accepted-prefix',initial,[
  [entry(2,'Committed')],[task(3,pending),entry(2,'Conflict')],[entry(4,'Skipped')],
],1);
await check('prefix-reclamation-survives-refusal',live,[
  [task(2,terminal)],[entry(3,'Committed')],[room(4),copy(target,99)],[entry(6,'Skipped')],
],2);

// Record the reference call order with filesystem sync enabled. Also check
// the live projection against the projection reconstructed on a second open.
{
  const sample=cases.find(c=>c.name==='interleaved-ordinals');
  const raw=filesystem(sample.files);
  const events=[];
  const fs={
    ...raw,
    exists(path) { assert.equal(path,dir); return {ok:true,value:true}; },
    appendFile(path,bytes) {
      events.push('append:'+path.slice(dir.length+1));
      return raw.appendFile(path,bytes);
    },
    flushFile(path) { events.push('flush:'+path.slice(dir.length+1)); return {ok:true}; },
    flushDir(path) { assert.equal(path,dir); events.push('directory'); return {ok:true}; },
  };
  const writer=await JsonlStorage.open(dir,fs,{},{fsync:true});
  const reader=await JsonlStorage.open(dir,fs,{},{readOnly:true});
  events.length=0;
  await writer.commit(sample.request.batches,(_,seq)=>events.push('receipt:'+seq),{});
  assert.deepEqual(events,['append:task-2.jsonl','append:doc-3.jsonl','append:task-4.jsonl',
    'flush:task-2.jsonl','flush:doc-3.jsonl','flush:task-4.jsonl','directory','append:main.jsonl',
    'receipt:2','receipt:3']);
  assert.equal((await reader.document(3,'current',{}))==null,true);
  const reopened=await JsonlStorage.open(dir,fs,{},{readOnly:true});
  for (const [at,count] of [[2,0],['current',1]]) {
    const live=await writer.document(3,at,{});
    assert.equal(live.value.count,count);
    assert.deepEqual(await reopened.document(3,at,{}),live);
  }
  for (const store of [reader,writer,reopened]) await store.close({});
}

const fixture=new URL('../hashish/internal/durable/testdata/pi-jsonl-commit.json',import.meta.url);
const expected='{"revision":"'+revision+'","cases":[\n'+cases.map(c=>JSON.stringify(c)).join(',\n')+'\n]}\n';
if (mode==='--write') writeFileSync(fixture,expected);
else assert.equal(readFileSync(fixture,'utf8'),expected);
console.log('Pi JsonlStorage commits:',cases.length,'cases,',cases.reduce((n,c)=>n+c.stored,0),'receipts,',
  cases.filter(c=>c.refused).length,'refusals including',cases.filter(c=>c.refused && c.stored>0).length,
  'stored prefixes');
