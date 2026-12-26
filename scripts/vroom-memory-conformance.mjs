// Node 24. Run the pinned Durable conformance suite against Pi's own
// MemoryStorage and record the calls at the backend boundary for V.
import assert from 'node:assert/strict';
import { readFileSync, writeFileSync } from 'node:fs';
import { reference } from './vroom-jsonl-reference.mjs';

const [repo,mode]=process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length!==4)
  throw Error('Usage: node scripts/vroom-memory-conformance.mjs <pi-repository> --check|--write');
const {revision,MemoryStorage,createStorageConformance}=await reference(repo,{memorySuite:true});
const scenarios=[];
const snapshot=value=>JSON.parse(JSON.stringify(value ?? null));

function request(op,[a,b,c]) {
  switch (op) {
    case 'close': case 'mintId': return {op};
    case 'commit': return {op,batches:a};
    case 'conversation': case 'task': case 'submission': return {op,id:a};
    case 'entry': return c===undefined ? {op,id:a} : {op,conversationId:a,id:b};
    case 'submissionByRequest': return {op,conversationId:a,requestId:b};
    case 'findLatestHeadMarker': return {op,conversationId:a,atOrBeforeEntryId:b};
    case 'findDocument': return {op,address:a,at:b};
    case 'document': return {op,id:a,at:b};
    case 'scanConversations': case 'scanEntries': case 'scanTasks': case 'scanSubmissions': case 'scanDocuments':
      return {op,query:a,limit:b,cursor:c};
    default: throw Error('Unexpected operation '+String(op));
  }
}

// Copy inputs before a test mutates them. Reserve the step before the call,
// so reads started in receipt callbacks appear after their enclosing commit.
// Return the original objects to Pi so its ownership checks remain meaningful.
function record(store,steps) {
  return new Proxy(store,{
    get(target,op) {
      return async (...args)=>{
        const step={request:snapshot(request(op,args))};
        steps.push(step);
        const receipts=[];
        if (op==='commit') {
          const receive=args[1];
          args[1]=(index,seq)=>{
            receipts.push([index,seq]);
            receive(index,seq);
          };
        }
        try {
          const result=await target[op](...args);
          step.result=op==='commit' ? {kind:result.kind,stored:result.stored,receipts} : snapshot(result);
          return result;
        } catch (error) {
          step.error=true;
          throw error;
        }
      };
    },
  });
}

const cases=createStorageConformance({
  assertions:{
    ok:assert.ok,
    strictEqual:assert.strictEqual,
    deepEqual:assert.deepStrictEqual,
    partialDeepEqual:assert.partialDeepStrictEqual,
    greaterThan:(a,b)=>assert.ok(a>b),
    rejects:(operation,message)=>assert.rejects(operation,error=>
      error instanceof Error && error.message.includes(message)),
  },
  async withStorage(use) {
    const store=new MemoryStorage();
    try { await use(record(store,scenarios.at(-1).steps)); }
    finally { await store.close({}); }
  },
});
assert.equal(cases.length,32);
for (const test of cases) {
  const scenario={name:test.name,steps:[]};
  scenarios.push(scenario);
  await test.run();
  assert.ok(scenario.steps.length);
}

const root={type:'conversation',value:{id:1}};
const entry=id=>({type:'entry',value:{id,conversationId:1,kind:'note',data:'Entry '+id}});
const commit=(...batches)=>({op:'commit',batches});
const prepare=(writes,seq)=>({op:'prepareCommit',writes,...(seq===undefined?{}:{seq})});
const apply={op:'apply'};
const mint={op:'mintId'};

// Direct calls cover the prepare/apply extension and additional boundaries.
// Failures must be intentional and matched against the pinned implementation.
async function extra(name,exercise) {
  const store=new MemoryStorage();
  const steps=[];
  scenarios.push({name,steps});
  let prepared;
  async function call(r) {
    switch (r.op) {
      case 'prepareCommit': {
        prepared=store.prepareCommit(r.writes,r.seq);
        return {seq:prepared.seq,writes:prepared.writes};
      }
      case 'apply': return prepared.apply();
      case 'mintId': return store.mintId();
      case 'close': return store.close({});
      case 'commit': {
        const receipts=[];
        const {kind,stored}=await store.commit(r.batches,(i,seq)=>receipts.push([i,seq]),{});
        return {kind,stored,receipts};
      }
      case 'conversation': case 'entry': return store[r.op](r.id,{});
      case 'document': return store.document(r.id,r.at,{});
      default: throw Error('Unexpected direct call '+r.op);
    }
  }
  async function ask(r,expectedError) {
    const step={request:snapshot(r)};
    steps.push(step);
    if (expectedError) {
      await assert.rejects(call(r),expectedError);
      step.error=true;
      return;
    }
    const result=await call(r);
    step.result=snapshot(result);
    return result;
  }
  try { await exercise(ask); }
  finally { await store.close({}); }
}

await extra('prepares detached writes without publishing and applies only once',async ask=>{
  await ask(commit([root]));
  const nested={...entry(8).value,data:{nested:[1]}};
  const proposal=await ask(prepare([{type:'entry',value:nested}],7));
  nested.data.nested.push(2);
  assert.throws(()=>proposal.writes[0].value.data.nested.push(3),TypeError);
  assert.equal(await ask({op:'entry',id:8}),undefined);
  assert.equal(await ask(mint),2);
  assert.equal(await ask(apply),7);
  assert.equal(await ask(apply),7);
  const record=await ask({op:'entry',id:8});
  assert.deepEqual(record.entry.data,{nested:[1]});
  assert.equal(record.commitSeq,7);
  assert.equal(await ask(mint),9);
  await ask(prepare([],7),/does not strictly increase/);
  await ask(prepare([entry(8)]),/already belongs/);
  await ask(prepare([entry(10)]));
  assert.equal(await ask(apply),8);
  await ask({op:'entry',id:10});
});

await extra('distinguishes no batches from an empty batch and discards a failed write set',async ask=>{
  assert.deepEqual(await ask(commit()),{kind:'stored',stored:0,receipts:[]});
  const result=await ask(commit([], [root], [entry(88),root], [entry(89)]));
  assert.deepEqual(result,{kind:'refused',stored:2,receipts:[[0,1],[1,2]]});
  assert.equal(await ask(mint),2);
  await ask({op:'entry',id:88});
  await ask({op:'entry',id:89});
  await ask(prepare([]));
  assert.equal(await ask(apply),3);
  assert.equal(await ask(apply),3);
  await ask(commit([entry(3)]));
  await ask({op:'entry',id:3});
});

await extra('resolves a historical copy to an independent base before applying it',async ask=>{
  const plan=(id,conversationId)=>({id,kind:'plan',scope:{kind:'conversation',conversationId},
    history:'rewindable',fork:'asOf'});
  const count=n=>({type:'document.change',id:3,content:{kind:'delta',version:2,ops:[['s',['count'],n]]}});
  const copy={type:'document.copy',record:plan(31,2),source:{id:3,at:1}};
  await ask(commit([root,{type:'conversation',value:{id:2}},
    {type:'document.create',record:plan(3,1),content:{kind:'base',version:2,value:{count:1}}}],
    [count(2)]));
  await ask(prepare([count(3),copy]),/was rejected/);
  const proposal=await ask(prepare([copy]));
  assert.equal(proposal.writes[0].type,'document.create');
  assert.deepEqual(proposal.writes[0].content.value,{count:1});
  const current=id=>({op:'document',id,at:'current'});
  assert.equal(await ask(current(31)),undefined);
  await ask(apply);
  await ask(commit([count(4)]));
  assert.deepEqual((await ask(current(31))).value,{count:1});
  assert.deepEqual((await ask(current(3))).value,{count:4});
  assert.equal(await ask(mint),32);
});

await extra('rejects further batches at the sequence ceiling and permits independent IDs',async ask=>{
  const max=Number.MAX_SAFE_INTEGER;
  await ask(prepare([root],max-1));
  await ask(apply);
  const result=await ask(commit([entry(7)], [entry(8)]));
  assert.deepEqual(result,{kind:'refused',stored:1,receipts:[[0,max]]});
  await ask(prepare([]),/does not strictly increase/);
  await ask({op:'entry',id:7});
  await ask({op:'entry',id:8});
  assert.equal(await ask(mint),8);
});

await extra('tracks explicit task, submission and retired document IDs without reusing them',async ask=>{
  const task={id:20,conversationId:1,kind:'check',version:1,input:null,
    background:false,abortRequested:false,state:{status:'pending',checkpoint:0}};
  const submission={id:40,conversationId:1,type:'input',status:'queued'};
  await ask(commit([root,{type:'task',value:task}]));
  assert.equal(await ask(mint),21);
  await ask(commit([{type:'submission',value:submission}]));
  assert.equal(await ask(mint),41);
  await ask(commit([{type:'document.create',record:{id:60,kind:'settings',scope:{kind:'session'}},
    content:{kind:'base',version:1,value:{}}},{type:'document.retire',id:60}]));
  assert.equal(await ask(mint),61);
  await ask(commit([entry(60)]));
  assert.equal(await ask(mint),62);
});

await extra('allows repeated close and rejects preparation on a closed store',async ask=>{
  await ask({op:'close'});
  await ask({op:'close'});
  await ask(prepare([root]),/closed/);
  await ask({op:'conversation',id:1},/closed/);
});

// Pi memory-storage.test.ts includes a fault from a subclass. It has no
// external command equivalent. Exercise the failure without a fixture opcode.
const failure=Error('Injected apply failure');
class FailingApply extends MemoryStorage {
  prepareCommit(writes,seq) {
    const plan=super.prepareCommit(writes,seq);
    return plan.seq===3 ? {...plan,apply(){throw failure;}} : plan;
  }
}
const broken=new FailingApply();
await broken.commit([[root]],()=>{},{});
const delivered=[];
await assert.rejects(broken.commit([[entry(2)],[entry(3)]],(i,seq)=>delivered.push([i,seq]),{}),e=>e===failure);
assert.deepEqual(delivered,[[0,2]]);
assert.equal((await broken.entry(2,{})).commitSeq,2);
assert.equal(await broken.entry(3,{}),undefined);
await broken.close({});

const all=scenarios.flatMap(s=>s.steps);
const ops=new Set(all.map(s=>s.request.op));
assert.equal(ops.size,18);
for (const {request,result,error} of all) {
  assert.ok(Buffer.byteLength(JSON.stringify(request))<=65536);
  assert.equal(result===undefined,error===true);
}
const fixture=new URL('../hashish/internal/durable/testdata/pi-memory.json',import.meta.url);
const expected='{"revision":"'+revision+'","scenarios":[\n'+scenarios.map(s=>
  '{"name":'+JSON.stringify(s.name)+',"steps":[\n'+s.steps.map(step=>JSON.stringify(step)).join(',\n')+'\n]}').join(',\n')+'\n]}\n';
if (mode==='--write') writeFileSync(fixture,expected);
else assert.equal(readFileSync(fixture,'utf8'),expected);

// Enumerate the legal serial results of two applies of the same handle,
// two page reads and an ID allocation. The V test also checks real-time
// precedence when comparing overlapping calls with these serial histories.
function* orders(left,prefix=[]) {
  if (!left.length) yield prefix;
  for (const i of left) yield* orders(left.filter(j=>j!==i),[...prefix,i]);
}
const schedules=[];
const writes=[entry(8),entry(9)];
for (const order of orders([0,1,2,3,4])) {
  const memory=new MemoryStorage();
  try {
    await memory.commit([[root]],()=>{},{});
    const plan=memory.prepareCommit(writes,7);
    const observed=[];
    for (const index of order) {
      if (index<2) observed[index]=plan.apply();
      else if (index===4) observed[index]=await memory.mintId();
      else {
        const page=await memory.scanEntries({conversationId:1,order:'ascending'},4,undefined,{});
        assert.deepEqual(page,{items:page.items.length ? writes.map(w=>w.value) : []});
        observed[index]=page.items.length;
      }
    }
    assert.equal((await memory.entry(9,{})).commitSeq,7);
    schedules.push({order,observed});
  } finally { await memory.close({}); }
}
assert.equal(schedules.length,120);
assert.equal(new Set(schedules.map(s=>s.observed.join(','))).size,8);
const race=new URL('../hashish/internal/durable/testdata/pi-memory-race.json',import.meta.url);
const serial='{"revision":"'+revision+'","writes":'+JSON.stringify(writes)+',"schedules":[\n'+
  schedules.map(s=>JSON.stringify(s)).join(',\n')+'\n]}\n';
if (mode==='--write') writeFileSync(race,serial);
else assert.equal(readFileSync(race,'utf8'),serial);

// All variants start from the same prepared inputs, with a fresh store
// inside the timer. Validate every receipt, item and cursor after the timer.
if (process.env.HASHISH_PI_MEMORY_BENCH==='1') {
  const batches=16,entries=256,writes=entries+1,pages=16,limit=16;
  const values=Array.from({length:entries},(_,i)=>entry(i+2));
  const inputs=Array.from({length:batches},(_,i)=>values.slice(i*limit,(i+1)*limit));
  inputs[0].unshift(root);
  const after=p=>({after:p*limit+1,order:'ascending'});
  const queries=Array.from({length:pages},(_,p)=>({
    query:{conversationId:1,order:'ascending'},limit,cursor:p>0 ? after(p) : undefined,
  }));
  const expectedPages=queries.map((_,p)=>({
    items:values.slice(p*limit,(p+1)*limit).map(w=>w.value),
    ...(p+1<pages ? {next:after(p+1)} : {}),
  }));
  const expectedReceipts=inputs.map((_,i)=>[i,i+1]);
  const ns=[],warmup=10,samples=100;
  for (let i=0;i<warmup+samples;i++) {
    const receipts=[],results=[],context={};
    const start=process.hrtime.bigint();
    const store=new MemoryStorage();
    const status=await store.commit(inputs,(index,seq)=>receipts.push([index,seq]),context);
    for (const q of queries) results.push(await store.scanEntries(q.query,q.limit,q.cursor,context));
    await store.close(context);
    const elapsed=Number(process.hrtime.bigint()-start);
    assert.deepEqual(status,{kind:'stored',stored:batches});
    assert.deepEqual(receipts,expectedReceipts);
    assert.deepEqual(results,expectedPages);
    if (i>=warmup) ns.push(elapsed);
  }
  const sorted=ns.toSorted((a,b)=>a-b);
  const rank=p=>sorted[Math.ceil(p*sorted.length/100)-1];
  console.log(JSON.stringify({batches,writes,entries,pages,warmup,samples,
    p50Ns:rank(50),p95Ns:rank(95),p99Ns:rank(99),ns}));
} else {
  const refused=all.filter(s=>s.result?.kind==='refused');
  console.log('Pi MemoryStorage:',cases.length,'upstream cases,',scenarios.length-cases.length,
    'additional scenarios,',all.length,'steps,',ops.size,'operations,',
    all.reduce((count,s)=>count+(s.result?.receipts?.length ?? 0),0),'receipts,',
    refused.length,'refusals including',refused.filter(s=>s.result.stored>0).length,'stored prefixes,',
    all.filter(s=>s.error).length,'request errors, injected apply failure verified,',schedules.length,'serial orders');
}
