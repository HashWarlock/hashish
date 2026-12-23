// Node 24. Run the pinned Durable JSONL writer, recovery and scans against
// a memory-backed filesystem. No live rooms or provider connections.
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { registerHooks, stripTypeScriptTypes } from 'node:module';

const [repo, mode] = process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length !== 4)
  throw Error('Usage: node scripts/vroom-jsonl-recovery-conformance.mjs <pi-repository> --check|--write');
const { revision } = JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[0-9a-f]{40}$/);
const sources=new Map();
for (const file of [
  'durable/src/storage/jsonl/storage','durable/src/errors','durable/src/ids',
  'durable/src/storage/memory','durable/src/storage/scan','chord/src/json',
  ...['index','diff','pending','tracker','apply-immutable-trusted'].map(name=>'chord/src/delta/'+name),
]) sources.set('pin:/'+file+'.ts',execFileSync('git',['--no-replace-objects','-C',repo,
  'cat-file','blob',revision+':packages/'+file+'.ts'],{encoding:'utf8'}));
const hooks=registerHooks({
  resolve(specifier,{parentURL}) {
    const url=specifier==='@earendil-works/chord/delta'?'pin:/chord/src/delta/index.ts':
      new URL(specifier,parentURL).href;
    assert.ok(sources.has(url),'Unexpected oracle dependency '+url);
    return {url,shortCircuit:true};
  },
  load(url) {
    return {format:'module',source:stripTypeScriptTypes(sources.get(url)),shortCircuit:true};
  },
});
const {JsonlStorage,JsonlCorruptionError,JsonlStorageReadOnlyError}=await import('pin:/durable/src/storage/jsonl/storage.ts').finally(()=>hooks.deregister());

const dir='/fixture';
const main='main.jsonl';
const ok=value=>({ok:true,value});
const missing={ok:false,error:{code:'not_found',message:'No such fixture file'}};
function filesystem(files={},cutBytes={},readOnly=false) {
  const map=new Map(Object.entries(files).map(([file,text])=>[file,Buffer.from(text)]));
  for (const [file,length] of Object.entries(cutBytes)) {
    const bytes=map.get(file);
    assert.ok(bytes && length>=0 && length<bytes.length);
    map.set(file,bytes.subarray(0,length));
  }
  const name=path=>{
    assert.match(path,/^\/fixture\/(?:main|(?:doc|task)-\d+)\.jsonl(?:\.reclaim)?$/);
    return path.slice(dir.length+1);
  };
  const info=file=>({kind:'file',name:file,path:dir+'/'+file,size:map.get(file).length});
  const writable=()=>assert.equal(readOnly,false,'Read-only recovery attempted a mutation');
  const put=(path,bytes)=>{ writable(); map.set(name(path),bytes); return ok(); };
  return {
    absolutePath:path=>ok(path), joinPath:parts=>ok(parts.join('/')),
    createDir(path) { writable(); assert.equal(path,dir); return ok(); },
    listDir(path) { assert.equal(path,dir); return ok([...map.keys()].sort().map(info)); },
    fileInfo(path) { return map.has(name(path)) ? ok(info(name(path))) : missing; },
    readBinaryFile(path) {
      const bytes=map.get(name(path));
      return bytes ? ok(new Uint8Array(bytes)) : missing;
    },
    appendFile(path,text) {
      return put(path,Buffer.concat([map.get(name(path)) ?? Buffer.alloc(0),Buffer.from(text)]));
    },
    writeFile:(path,text)=>put(path,Buffer.from(text)),
    truncateFile(path,size) {
      const bytes=map.get(name(path));
      assert.ok(bytes && size>=0 && size<=bytes.length);
      return put(path,bytes.subarray(0,size));
    },
    remove(path) { writable(); map.delete(name(path)); return ok(); },
    renameFile(from,to) {
      const bytes=map.get(name(from));
      assert.ok(bytes);
      put(to,bytes);
      map.delete(name(from));
      return ok();
    },
    snapshot() {
      const decoder=new TextDecoder('utf8',{fatal:true,ignoreBOM:true});
      return Object.fromEntries([...map.keys()].sort().map(file=>[file,decoder.decode(map.get(file))]));
    },
  };
}

// Capture actual sidecar bytes both before and after Pi's post-receipt reclamation.
async function commit(...batches) {
  const fs=filesystem();
  const store=await JsonlStorage.open(dir,fs,{});
  let published;
  const receipts=[];
  const result=await store.commit(batches,(i,seq)=>{
    receipts.push([i,seq]);
    if (i===batches.length-1) published=fs.snapshot();
  },{});
  if (result.kind==='refused') throw result.refused;
  assert.equal(result.stored,batches.length);
  assert.deepEqual(receipts,batches.map((_,i)=>[i,i+1]));
  await store.close({});
  return {published,reclaimed:fs.snapshot()};
}

async function snapshot(store) {
  async function scan(method,query={}) {
    const rows=[];
    let cursor;
    do {
      const page=await store[method](query,2,cursor,{});
      rows.push(...page.items);
      cursor=page.next;
    } while (cursor);
    return rows;
  }
  const conversations=await scan('scanConversations');
  const tasks=await scan('scanTasks');
  const submissions=await scan('scanSubmissions');
  const entries=[];
  const scopes=[{kind:'session'},...tasks.map(({id})=>({kind:'task',taskId:id}))];
  for (const {id:conversationId} of conversations) {
    scopes.push({kind:'conversation',conversationId});
    const visible=await scan('scanEntries',{conversationId,order:'ascending'});
    // A fork's inherited rows already belong to their original conversation.
    entries.push(...visible.filter(row=>row.conversationId===conversationId));
  }
  entries.sort((a,b)=>a.id-b.id);
  const documents=[];
  for (const scope of scopes) {
    for (const record of await scan('scanDocuments',{scope,at:'current'})) {
      const doc=await store.document(record.id,'current',{});
      assert.deepEqual(doc.record,record);
      documents.push(doc);
    }
  }
  documents.sort((a,b)=>a.record.id-b.record.id);
  return {conversations,entries,tasks,submissions,documents};
}

async function recover(files,cutBytes,readOnly) {
  const fs=filesystem(files,cutBytes,readOnly);
  let store;
  try {
    store=await JsonlStorage.open(dir,fs,{},{readOnly});
  } catch (error) {
    if (error instanceof JsonlCorruptionError) return {ok:false};
    throw error;
  }
  if (readOnly) await assert.rejects(store.commit([[]],()=>assert.fail(),{}),JsonlStorageReadOnlyError);
  const state=await snapshot(store);
  await store.close({});
  return {ok:true,snapshot:state,...(readOnly?{}:{repaired:fs.snapshot()})};
}

const cases=[];
async function check(name,files,expect,cutBytes) {
  assert.ok(!cases.some(c=>c.name===name));
  const reader=await recover(files,cutBytes,true);
  const writer=await recover(files,cutBytes,false);
  assert.equal(reader.ok,expect,name);
  assert.equal(writer.ok,reader.ok,name);
  const sample={name,files,...(cutBytes?{cutBytes}:{}),ok:reader.ok};
  if (reader.ok) {
    assert.deepEqual(reader.snapshot,writer.snapshot,name);
    // Repair must be idempotent and preserve every current record.
    assert.deepEqual(await recover(writer.repaired,{},false),writer,name);
    sample.repaired=writer.repaired;
    sample.counts=Object.fromEntries(Object.entries(reader.snapshot).map(([k,rows])=>[k,rows.length]));
    sample.snapshot=reader.snapshot;
  }
  cases.push(sample);
}

// All valid records come from JsonlStorage.commit. Corruption cases edit one
// file in a copy, preserving every other record emitted by the real writer.
const omit=(files,file)=>Object.fromEntries(Object.entries(files).filter(([k])=>k!==file));
function edit(files,file,line,change) {
  const rows=files[file].split('\n');
  const record=JSON.parse(rows[line]);
  change(record);
  rows[line]=JSON.stringify(record);
  return {...files,[file]:rows.join('\n')};
}
function splitRune(text) {
  const start=Buffer.from(text).indexOf('🧭');
  assert.ok(start>=0);
  return start+2;
}

const root={type:'conversation',value:{id:1}};
const entry=(id,conversationId,data)=>({type:'entry',value:{id,conversationId,kind:'note',data}});
const submission=(status,fields={})=>({type:'submission',value:{
  id:2,conversationId:1,requestId:'review',type:'input',status,...fields,
}});
const basic=(await commit([root],[entry(2,1,'Map 🧭')])).published;
const branch=await commit(
  [root,submission('queued')],
  [entry(3,1,'Scope'),submission('placed',{entry:3})],
  [entry(4,1,'Accepted'),submission('done',{entry:3,answer:4})],
  [{type:'conversation',value:{id:5,parent:{conversationId:1,at:3}}},entry(6,5,'Alternative')],
);
await check('empty-main',{[main]:''},true);
await check('fork-and-submission-replacements',branch.published,true);
await check('torn-first-marker',{[main]:'{'},true);
await check('torn-main-utf8',basic,true,{[main]:splitRune(basic[main])});
await check('marker-without-lf',basic,true,{[main]:Buffer.byteLength(basic[main])-1});
await check('noncontiguous-sequence',edit(basic,main,1,r=>r.seq=9),true);
await check('duplicate-sequence',edit(basic,main,1,r=>r.seq=1),false);
await check('global-id-collision',edit(basic,main,1,r=>r.writes[0].value.id=1),false);
await check('malformed-complete-marker',{[main]:basic[main]+'{\n'},false);

const taskFile='task-2.jsonl';
const task=state=>({type:'task',value:{
  id:2,conversationId:1,kind:'review',version:1,input:null,background:false,abortRequested:false,state,
}});
const pending=task({status:'pending',checkpoint:'ready'});
const running=task({status:'running',checkpoint:'Map 🧭'});
const terminal=task({status:'terminal',outcome:{status:'completed',result:'accepted'}});
const live=(await commit([root,pending])).published;
const progress=(await commit([root,pending],[running])).published;
const same=(await commit([root,pending,running])).published;
const ended=await commit([root,pending],[terminal]);
const unpublished={...progress,[main]:live[main]};
await check('same-commit-task-replacement',same,true);
await check('terminal-task-before-reclamation',ended.published,true);
await check('terminal-task-after-reclamation',ended.reclaimed,true);
await check('orphaned-sidecar',{...live,[main]:''},true);
await check('unconfirmed-task-and-reclaim-file',{...unpublished,'doc-3.jsonl.reclaim':'partial'},true);
await check('torn-unconfirmed-task-utf8',unpublished,true,{[taskFile]:splitRune(progress[taskFile])});
await check('torn-confirmed-task-utf8',progress,false,{[taskFile]:splitRune(progress[taskFile])});
await check('missing-live-task',omit(live,taskFile),false);
await check('task-payload-id-mismatch',edit(live,taskFile,0,r=>r.payload.value.id=7),false);
await check('reclaimable-task-wrong-id',edit(ended.published,taskFile,0,r=>r.payload.value.id=7),false);
await check('task-ordinal-mismatch',edit(live,taskFile,0,r=>r.ordinal=1),false);
await check('double-confirmation',edit(same,main,0,r=>r.writes[2].ordinal=0),false);
await check('unordered-sidecar',edit(same,taskFile,1,r=>r.ordinal=0),false);
await check('confirmed-after-orphan',edit(same,main,0,r=>r.writes.splice(1,1)),false);
await check('malformed-unconfirmed-record',{...live,[taskFile]:live[taskFile]+'{\n'},false);
await check('terminal-state-in-sidecar',edit(live,taskFile,0,r=>r.payload.value.state=terminal.value.state),false);

const docFile='doc-3.jsonl';
const base=(count,version=1)=>({kind:'base',version,value:{count}});
const delta=(count,version=1)=>({kind:'delta',version,ops:[['s',['count'],count]]});
const create=(record,count=0)=>({type:'document.create',record,content:base(count)});
const change=(content,id=3)=>({type:'document.change',id,content});
const retire=id=>({type:'document.retire',id});
const scope={kind:'conversation',conversationId:1};
const latest={id:3,kind:'plan',scope,history:'latest',fork:'current'};
const history={...latest,history:'rewindable',fork:'asOf'};
const session={id:4,kind:'settings',scope:{kind:'session'}};
const owned={id:5,kind:'progress',scope:{kind:'task',taskId:2}};
const current=await commit([root,create(latest)],[change(delta(1))],[change(base(2,2))],[change(delta(3,2))]);
const retained=await commit([root,create(history)],[change(delta(1))],[change(base(2,2))],[retire(3)]);
const replaced=await commit([root,create(latest)],[retire(3),create({...latest,id:4},7)]);
const mixed=await commit([root,pending,create(session),create(owned)],[change(delta(1),5)]);
const closed=await commit([root,pending,create(session),create(owned)],[retire(4),retire(5),terminal]);
const draft=(await commit([root,create(history)])).published;
const changes=(await commit([root,create(history)],[change(delta(1))])).published;
// The public example stops after writing the fifth sidecar, before its
// marker. The first four markers point at the same store as the fixture.
const exampleCommit=await commit([root,create(latest)],[change(delta(1))],[change(base(2,2))],
  [change(delta(3,2))],[change(delta(4,2))]);
const example={'main.jsonl':current.published['main.jsonl'],[docFile]:exampleCommit.published[docFile]};
for (const [name,text] of Object.entries(example))
  assert.equal(readFileSync(new URL('../examples/vroom/recovery/'+name,import.meta.url),'utf8'),text);
assert.deepEqual(await recover(example,{},false),await recover(current.published,{},false));

// The line reader consumes one UTF-8 signature per line. Preserve it in
// untouched on-disk bytes and check that a second signature fails.
const signed=Object.fromEntries(Object.entries(changes).map(([name,text])=>
  [name,text.replace(/^./gm,c=>'\uFEFF'+c)]));
await check('byte-order-mark-on-each-line',signed,true);
await check('duplicate-byte-order-mark',{...signed,[main]:'\uFEFF'+signed[main]},false);
await check('rewindable-delta',changes,true);
await check('retired-rewindable-retains-history',retained.reclaimed,true);
await check('latest-before-base-reclamation',current.published,true);
await check('latest-after-base-reclamation',current.reclaimed,true);
await check('retire-and-recreate-before-reclamation',replaced.published,true);
await check('retire-and-recreate-after-reclamation',replaced.reclaimed,true);
await check('task-and-session-documents',mixed.published,true);
await check('terminal-and-retired-before-reclamation',closed.published,true);
await check('terminal-and-retired-after-reclamation',closed.reclaimed,true);
await check('unconfirmed-document-delta',{...changes,[main]:draft[main]},true);
await check('missing-rewindable-history',omit(retained.reclaimed,docFile),false);
await check('missing-current-delta',{...changes,[docFile]:draft[docFile]},false);
await check('wrong-document-id',edit(draft,docFile,0,r=>r.payload.id=9),false);
await check('wrong-reclaimed-id',edit(replaced.published,docFile,0,r=>r.payload.id=9),false);
await check('document-in-task-file',edit(live,taskFile,0,r=>r.payload={type:'document',id:2,content:base(0)}),false);
await check('delta-at-create',edit(draft,docFile,0,r=>r.payload.content=delta(0)),false);
await check('delta-changes-version',edit(changes,docFile,1,r=>r.payload.content.version=2),false);
await check('duplicate-document-address',edit(replaced.published,main,1,r=>r.writes.shift()),false);
await check('retire-unknown-document',edit(draft,main,0,r=>r.writes.push(retire(9))),false);

const fixture=new URL('../hashish/internal/durable/testdata/pi-jsonl-recovery.json',import.meta.url);
const expected=JSON.stringify({revision,cases},null,2)+'\n';
if (mode==='--write') writeFileSync(fixture,expected);
else assert.equal(readFileSync(fixture,'utf8'),expected);
const accepted=cases.filter(c=>c.ok).length;
console.log('Pi JsonlStorage recovery:',cases.length,'cases,',accepted,
  'accepted in both modes with idempotent repairs,',cases.length-accepted,'rejected in both modes');

// Create the same interrupted update as recovery_workload in the V tests.
// Time only in-memory writable recovery and materialization of the current value.
if (process.env.HASHISH_PI_JSONL_RECOVERY_BENCH==='1') {
  const writes=Array.from({length:256},(_,i)=>[change([65,129,257].includes(i+2)?base(i+2):delta(i+2))]);
  const {published}=await commit([root,create(latest,1)],...writes);
  const markers=published[main].split('\n').slice(0,256).join('\n')+'\n';
  const data={...published,[main]:markers+'{"format":1,'};
  const repaired={[main]:markers,[docFile]:published[docFile].split('\n').slice(128,256).join('\n')+'\n'};
  const bytes=files=>files[main]+files[docFile];
  const digest=files=>'sha256:'+createHash('sha256').update(bytes(files)).digest('hex');
  assert.equal(Buffer.byteLength(bytes(data)),64224);
  const ns=[];
  for (let round=0;round<110;round++) {
    const fs=filesystem(data);
    const start=process.hrtime.bigint();
    const store=await JsonlStorage.open(dir,fs,{});
    const doc=await store.document(3,'current',{});
    const elapsed=Number(process.hrtime.bigint()-start);
    await store.close({});
    assert.equal(doc.value.count,256);
    assert.equal(doc.deltasSinceBase,127);
    assert.deepEqual(fs.snapshot(),repaired);
    if (round>=10) ns.push(elapsed);
  }
  const sorted=ns.toSorted((a,b)=>a-b);
  console.log(JSON.stringify({commits:256,records:257,bytes:Buffer.byteLength(bytes(data)),
    input:digest(data),output:digest(repaired),samples:ns.length,warmup:10,
    p50Ns:sorted[49],p95Ns:sorted[94],p99Ns:sorted[98],ns}));
}
