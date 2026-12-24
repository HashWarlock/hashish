// Node 24. Commit synthetic stores with Pi, then reopen the published files
// read-only. All expected query results and cursors come from JsonlStorage.
import assert from 'node:assert/strict';
import { readFileSync, writeFileSync } from 'node:fs';
import { dir, filesystem, reference } from './vroom-jsonl-reference.mjs';

const [repo,mode] = process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length !== 4)
  throw Error('Usage: node scripts/vroom-jsonl-query-conformance.mjs <pi-repository> --check|--write');
const {revision,JsonlStorage,StorageRequestError,commit}=await reference(repo);
const stores=[];

function query(store,r) {
  switch (r.op) {
    case 'conversation': case 'task': case 'submission': return store[r.op](r.id,{});
    case 'entry': return 'conversationId' in r
      ? store.entry(r.conversationId,r.id,{}) : store.entry(r.id,{});
    case 'findLatestHeadMarker': return store.findLatestHeadMarker(r.conversationId,r.atOrBeforeEntryId,{});
    case 'submissionByRequest': return store.submissionByRequest(r.conversationId,r.requestId,{});
    case 'document': return store.document(r.id,r.at,{});
    case 'findDocument': return store.findDocument(r.address,r.at,{});
    case 'scanConversations': case 'scanEntries': case 'scanTasks': case 'scanSubmissions': case 'scanDocuments':
      return store[r.op](r.query,r.limit,r.cursor,{});
    default: throw Error('Unknown comparison operation '+r.op);
  }
}

async function compare(name,batches,exercise) {
  const {reclaimed:files}=await commit(...batches);
  const fs=filesystem(files,{},true);
  const store=await JsonlStorage.open(dir,fs,{},{readOnly:true});
  const checks=[];
  async function ask(request,refused=false) {
    if (request.op.startsWith('scan'))
      assert.ok(Number.isInteger(request.limit) && request.limit>=1 && request.limit<=256);
    if (refused) {
      await assert.rejects(query(store,request),StorageRequestError);
      checks.push({request,ok:false});
      return;
    }
    const value=await query(store,request) ?? null;
    checks.push({request,ok:true,value});
    return value;
  }
  // Follow the actual cursor without restating the order. Compare all pages
  // with one complete read to catch omissions or duplicated boundary rows.
  async function pages(op,filters,order,limit=2) {
    const first=order ? {...filters,order} : filters;
    const items=[];
    let cursor;
    do {
      const request={op,query:cursor ? filters : first,limit,...(cursor?{cursor}:{})};
      const page=await ask(request);
      assert.ok(page.items.length<=limit);
      items.push(...page.items);
      if (page.next) {
        assert.equal(page.items.length,limit);
        assert.notEqual(page.next.after,cursor?.after);
        assert.equal(page.next.after,page.items.at(-1).id);
        assert.equal(page.next.order,order ?? 'ascending');
      }
      cursor=page.next;
    } while (cursor);
    assert.deepEqual(await query(store,{op,query:first,limit:256}),{items});
  }
  async function cursors(op,filters,after) {
    for (const order of ['ascending','descending']) await pages(op,filters,order);
    const fallback=op==='scanEntries'?'descending':'ascending';
    const opposite=fallback==='ascending'?'descending':'ascending';
    await ask({op,query:filters,limit:1,cursor:{after}});
    await ask({op,query:{...filters,order:opposite},limit:1,cursor:{after,order:fallback}},true);
    await ask({op,query:{...filters,order:opposite},limit:1,cursor:{after}},true);
  }
  try {
    await exercise(ask,pages,cursors);
    assert.deepEqual(fs.snapshot(),files);
    stores.push({name,files,checks});
  } finally {
    await store.close({});
  }
}

const room=(id,extra={})=>({type:'conversation',value:{id,...extra}});
const entry=(id,conversationId,data,head)=>({type:'entry',value:{
  id,conversationId,kind:'note',data,...(head===undefined?{}:{head}),
}});
const task=(id,conversationId,state,extra={})=>({type:'task',value:{
  id,conversationId,kind:'review',version:1,input:null,background:false,abortRequested:false,state,...extra,
}});
const pending={status:'pending',checkpoint:0};
const running={status:'running',checkpoint:1};
const outcome={status:'completed',result:'ok'};
const owner={conversationId:1,taskId:2};

// Two generations, a sibling and a fork whose cut precedes all local rows
// of its parent. Owner edges and inherited entry edges are distinct.
await compare('forks',[
  [room(1),task(2,1,running),entry(3,1,'Map 🧭'),entry(4,1,'First head',3)],
  [entry(5,1,'Shared')],
  [room(6,{parent:{conversationId:1,at:5},owner}),entry(7,1,'Root only',7)],
  [entry(8,6,'Child head',8),entry(9,6,'Child'),task(11,6,pending)],
  [room(10,{parent:{conversationId:6,at:9},owner:{conversationId:6,taskId:11}}),
   room(12,{parent:{conversationId:1,at:4},owner})],
  [entry(13,6,'Child only',13),entry(14,10,'Grandchild'),entry(15,10,'New head',14)],
  [entry(16,12,'Sibling'),room(17,{parent:{conversationId:6,at:4}}),room(18)],
],async (ask,pages,cursors)=>{
  for (const id of [1,6,10,404]) await ask({op:'conversation',id});
  await cursors('scanConversations',{},6);
  for (const query of [{ownerConversationId:1},{ownerTaskId:11},{ownerConversationId:1,ownerTaskId:11},
    {ownerConversationId:1,ownerTaskId:2,order:'descending'},{ownerTaskId:404}]) {
    await ask({op:'scanConversations',query,limit:256});
  }
  for (const id of [4,7,13,15,404]) await ask({op:'entry',id});
  for (const [conversationId,id] of [[1,8],[6,4],[10,3],[10,7],[10,8],[10,13],[10,15],
    [12,5],[17,4],[17,5],[18,404],[404,4]]) {
    await ask({op:'entry',conversationId,id},conversationId===404);
  }
  for (const [conversationId,at] of [[1],[6],[10],[10,14],[10,8],[10,7],[10,4],[10,3],
    [12],[17],[18],[404]]) {
    await ask({op:'findLatestHeadMarker',conversationId,...(at===undefined?{}:{atOrBeforeEntryId:at})},
      conversationId===404);
  }
  await cursors('scanEntries',{conversationId:10},9);
  await pages('scanEntries',{conversationId:10,minEntryId:4,maxEntryId:9},'ascending',1);
  for (const query of [{conversationId:10},{conversationId:10,minEntryId:9,maxEntryId:9},
    {conversationId:10,minEntryId:9,maxEntryId:4},{conversationId:17,order:'ascending'},
    {conversationId:18},{conversationId:404}]) {
    await ask({op:'scanEntries',query,limit:256},query.conversationId===404);
  }
});

const submission=(id,conversationId,requestId,status,extra={})=>({type:'submission',value:{
  id,conversationId,requestId,type:'input',status,...extra,
}});
// Request keys can be replaced or reassigned. Removing an earlier record's
// key must not remove the later record now occupying the same index slot.
await compare('work',[
  [room(1),room(2),task(3,1,pending),task(5,1,pending),submission(12,1,'early','queued')],
  [task(3,1,running,{abortRequested:true}),task(4,1,{status:'waiting',checkpoint:1,on:[3],policy:'allSettled'}),
   task(5,1,{status:'terminal',outcome}),task(6,2,pending,{background:true}),
   task(7,1,{status:'completing',outcome}),task(8,2,{status:'sleeping',checkpoint:1,until:20},{kind:'timer'}),
   task(9,1,pending,{background:true,abortRequested:true})],
  [entry(10,1,'Request'),entry(11,1,'Answer'),submission(12,1,'current','placed',{entry:10}),
   submission(13,2,'current','queued'),submission(14,1,'shared','queued')],
  [submission(12,1,'current','done',{entry:10,answer:11}),submission(15,1,'shared','queued')],
  [submission(14,1,'moved','unanswered',{reason:'cancelled'}),submission(16,1,'last','placed',{entry:10})],
],async (ask,pages,cursors)=>{
  for (const id of [3,5,404]) await ask({op:'task',id});
  await cursors('scanTasks',{},5);
  for (const status of ['pending','running','waiting','sleeping','completing','terminal']) {
    await ask({op:'scanTasks',query:{status},limit:256});
  }
  for (const query of [{kind:'timer'},{background:true,abortRequested:false},{conversationId:1,status:'pending'},
    {conversationId:2,kind:'review',background:true},{conversationId:2,abortRequested:true},
    {kind:'missing'},{conversationId:1,background:false,abortRequested:true}]) {
    await ask({op:'scanTasks',query,limit:1});
  }
  await pages('scanTasks',{kind:'review',abortRequested:true},'descending',1);
  for (const id of [12,14,404]) await ask({op:'submission',id});
  for (const [conversationId,requestId] of [[1,'current'],[2,'current'],[1,'early'],[1,'shared'],
    [1,'moved'],[2,'moved'],[404,'current']]) {
    await ask({op:'submissionByRequest',conversationId,requestId});
  }
  await cursors('scanSubmissions',{},13);
  for (const status of ['queued','placed','done','unanswered']) {
    await ask({op:'scanSubmissions',query:{status},limit:256});
  }
  await ask({op:'scanSubmissions',query:{status:'queued',conversationId:2},limit:1});
  await ask({op:'scanSubmissions',query:{conversationId:404},limit:1});
});

const scope={kind:'conversation',conversationId:1};
const singleton={kind:'plan',scope};
const family={...singleton,key:'review'};
const emptyKey={...singleton,key:''};
const session={kind:'settings',scope:{kind:'session'}};
const owned={kind:'scratch',scope:{kind:'task',taskId:2}};
const base=(count,version=1)=>({kind:'base',version,value:{count}});
const delta=(count,version=1)=>({kind:'delta',version,ops:[['s',['count'],count]]});
const create=(id,address,count,history='rewindable')=>({type:'document.create',record:{
  id,...address,...(address.scope.kind==='conversation'?{history,fork:history==='latest'?'current':'asOf'}:{}),
},content:base(count)});
const change=(id,content)=>({type:'document.change',id,content});
const retire=id=>({type:'document.retire',id});

// Membership is historical even for current-only content. An address may
// refer to a retired incarnation or its replacement depending on the point.
await compare('documents',[
  [room(1),task(2,1,pending),create(3,singleton,0),create(4,emptyKey,10,'latest'),create(5,session,20)],
  [create(6,owned,30),create(7,family,40),change(3,delta(1)),change(4,delta(11))],
  [change(3,base(2,2)),change(4,base(12,2)),change(5,delta(21))],
  [change(3,delta(3,2)),change(4,delta(13,2)),retire(6)],
  [retire(3),create(8,singleton,50)],
  [change(8,delta(51)),change(7,delta(41))],
],async (ask,pages)=>{
  for (const [id,points] of [[3,[0,1,2,3,4,5,'current']],[4,[0,2,'current']],[5,[3,'current']],
    [6,[2,'current']],[7,[1,2,'current']],[8,[4,5,6,99,'current']],[404,[1,'current']]]) {
    for (const at of points) {
      await ask({op:'document',id,at},[4,5,6].includes(id) && at!=='current');
    }
  }
  for (const [address,points] of [[singleton,[0,1,4,5,'current']],[family,[1,2,'current']],
    [emptyKey,[1,'current']],[session,[2,'current']],[owned,[2,4,'current']],
    [{...family,key:'missing'},['current']]]) {
    for (const at of points) await ask({op:'findDocument',address,at});
  }
  await pages('scanDocuments',{scope,at:'current'},undefined,1);
  await pages('scanDocuments',{scope,at:3,kind:'plan'},undefined,2);
  for (const query of [{scope,at:0},{scope,at:5},{scope,at:1,kind:'missing'},{scope:session.scope,at:'current'},
    {scope:owned.scope,at:2},{scope:owned.scope,at:'current'},{scope:{kind:'conversation',conversationId:404},at:2}]) {
    await ask({op:'scanDocuments',query,limit:256});
  }
  await ask({op:'scanDocuments',query:{scope,at:'current'},limit:2,cursor:{after:4}});
});

const checks=stores.flatMap(s=>s.checks);
const operations=new Set(checks.map(c=>c.request.op));
assert.equal(operations.size,13);
const fixture=new URL('../hashish/internal/durable/testdata/pi-jsonl-query.json',import.meta.url);
// Keep one case per line so a changed response yields a focused diff.
const expected='{"revision":"'+revision+'","stores":[\n'+stores.map(({name,files,checks})=>
  '{"name":'+JSON.stringify(name)+',"files":'+JSON.stringify(files)+',"checks":[\n'+
  checks.map(c=>JSON.stringify(c)).join(',\n')+'\n]}').join(',\n')+'\n]}\n';
if (mode==='--write') writeFileSync(fixture,expected);
else assert.equal(readFileSync(fixture,'utf8'),expected);

const errors=checks.filter(c=>!c.ok).length;
const missing=checks.filter(c=>c.ok && c.value===null).length;
if (process.env.HASHISH_PI_JSONL_QUERY_BENCH==='1') {
  // Replay the fixture in order, including every continuation request. Open
  // each store once. Keep the result checks and all I/O outside the timer.
  const opened=[], inputs=[], ns=[];
  const warmup=10, samples=100;
  try {
    for (const {files,checks} of stores) {
      const store=await JsonlStorage.open(dir,filesystem(files,{},true),{},{readOnly:true});
      opened.push(store);
      for (const {request} of checks) inputs.push({store,request});
    }
    assert.deepEqual([opened.length,inputs.length,errors,missing],[3,175,15,28]);
    for (let round=0;round<warmup+samples;round++) {
      const results=new Array(inputs.length);
      const start=process.hrtime.bigint();
      for (let i=0;i<inputs.length;i++) {
        const {store,request}=inputs[i];
        try {
          results[i]=await query(store,request);
        } catch (error) {
          results[i]={error};
        }
      }
      const elapsed=Number(process.hrtime.bigint()-start);
      for (const [i,check] of checks.entries()) {
        if (!check.ok) assert.ok(results[i]?.error instanceof StorageRequestError);
        else if (check.value===null) assert.equal(results[i],undefined);
        else assert.deepEqual(results[i],check.value);
      }
      if (round>=warmup) ns.push(elapsed);
    }
  } finally {
    for (const store of opened) await store.close({});
  }
  const sorted=ns.toSorted((a,b)=>a-b);
  const rank=p=>sorted[Math.ceil(p*sorted.length/100)-1];
  console.log(JSON.stringify({stores:stores.length,requests:checks.length,errors,missing,samples,warmup,
    p50Ns:rank(50),p95Ns:rank(95),p99Ns:rank(99),ns}));
} else {
  console.log('Pi JsonlStorage queries:',stores.length,'stores,',operations.size,'operations,',
    checks.length,'checks,',errors,'request errors,',missing,'missing results');
}
