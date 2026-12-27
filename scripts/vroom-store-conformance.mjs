// Exercise the pinned StoreStorage and Chord storage engine. All databases
// are synthetic. Set HASHISH_STORE_CLI to compare both directions live.
import assert from 'node:assert/strict';
import {spawnSync} from 'node:child_process';
import {mkdtempSync,readFileSync,rmSync,writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {exchange} from './vroom-archive-reference.mjs';
import {storeReference} from './vroom-store-reference.mjs';

const [repo,mode]=process.argv.slice(2);
assert.ok(repo && ['--check','--write'].includes(mode) && process.argv.length===4);
const {revision,StoreStorage,sqliteBackend,openStore,openNodeSqliteDatabase,applyBatch,importStore,context,entries}=await storeReference(repo,{entries:true});
const cli=process.env.HASHISH_STORE_CLI;
const root=mkdtempSync(join(tmpdir(),'vroom-chord-reference-'));
const backend=async()=>sqliteBackend(await openNodeSqliteDatabase(':memory:'));
const empty=async()=>openStore(await backend(),context,{outbox:true});
const archive=store=>Array.fromAsync(store.export(context));
const scope={kind:'conversation',conversationId:1};
const room=id=>({type:'conversation',value:{id}});
const base=(n,version=1)=>({kind:'base',version,value:{n}});
const make=(id,kind,history,key)=>({type:'document.create',
  record:{id,kind,scope,history,fork:history==='latest'?'current':'asOf',...(key===undefined?{}:{key})},content:base(0)});
const change=(id,n)=>({type:'document.change',id,content:{kind:'delta',version:1,ops:[['s',['n'],n]]}});
const retire=id=>({type:'document.retire',id});
const task=status=>({type:'task',value:{id:6,conversationId:1,kind:'review',background:true,state:{status}}});
const submission=status=>({type:'submission',value:{id:7,conversationId:1,status,requestId:'review-🧭'}});
const history=[
  [make(2,'r','rewindable'),make(3,'l','latest')],
  [change(2,1)],
  [change(3,2),retire(3),{type:'document.create',record:{id:4,kind:'e',scope:{kind:'session'}},content:base(3)},retire(4)],
];
const tables=[
  [{type:'entry',value:{id:5,conversationId:1,head:1,kind:'note',data:{score:0.75}}}],
  [task('pending')],
  [submission('queued')],
  [task('sleeping'),submission('placed')],
];
const split=[
  [make(2,'roadmap','rewindable','plan'),make(3,'preview','latest',''),room(4)],
  [change(2,2),change(3,3)],
  [{type:'document.copy',record:{...make(5,'roadmap','rewindable','plan').record,
    scope:{kind:'conversation',conversationId:4}},source:{id:2,at:3}}],
  [{type:'document.change',id:3,content:base(4,2)},retire(2),make(6,'roadmap','rewindable','plan')],
  [{type:'document.change',id:5,content:base(8,2)}],
];
const scenarios=[
  ['history','harness',[history,tables]],
  ['copy','@studio/review',[split,[[room(7)],[room(1)],[room(8)]]]],
];
function compare(file,value) {
  const target=new URL('../hashish/internal/durable/'+file,import.meta.url);
  const text=JSON.stringify(value,null,2)+'\n';
  if(mode==='--write')writeFileSync(target,text);
  else assert.equal(readFileSync(target,'utf8'),text,file);
}
function run(mode,name,owner,requests) {
  const proc=spawnSync(cli,['vroom','chord-store',mode,name,owner,'--root',root],{
    cwd:root,input:requests.map(v=>JSON.stringify(v)+'\n').join(''),encoding:'utf8',timeout:30000,
  });
  assert.equal(proc.status,0,proc.stderr);
  return proc.stdout.trim().split('\n').map(line=>JSON.parse(line).result);
}
async function checkPi(commits,expected,parts) {
  const replica=await empty();
  await applyBatch(replica,commits,context);
  assert.deepEqual(await archive(replica),expected);
  await replica.close(context);
  const imported=await importStore(await backend(),parts,context);
  assert.deepEqual(await archive(imported),expected);
  await imported.close(context);
}
try {
  const cases=[];
  for(const [name,owner,series] of scenarios) {
    const store=await empty();
    const storage=await StoreStorage.open(store,owner,context);
    const requests=[],results=[];
    const publish=async batches=>{
      requests.push({op:'commit',expectedSequence:store.lastSeq,batches});
      const receipts=[];
      const {kind,stored}=await storage.commit(batches,(i,n)=>receipts.push([i,n]),context);
      assert.equal(stored,receipts.length);
      results.push({kind,stored,receipts});
    };
    await publish([[room(1)]]);
    for(let i=0;i<3;i++) {
      requests.push({op:'mintId'});
      results.push(await storage.mintId());
    }
    for(const batches of series)await publish(batches);
    const commits=await store.outbox.read(0,1000,context);
    const parts=await archive(store);
    assert.equal(commits.length,store.lastSeq);
    assert.equal(parts.at(-1).writes,parts.length-2);
    assert.equal(results.at(-1).kind,name==='copy'?'refused':'stored');
    const layout=commits[0].writes.map(w=>({...w,table:w.table.slice(owner.length+1)}));
    compare('chord_layout.json',layout);
    await storage.close(context);
    await store.close(context);
    await checkPi(commits,parts,parts);
    cases.push({name,owner,requests,results,commits,parts});
    if(cli) {
      const reads=[{op:'outbox',after:0,limit:1000},{op:'export'}];
      assert.deepEqual(run('create',name,owner,requests),results);
      const [outbox,exported]=run('read',name,owner,reads);
      assert.deepEqual(outbox,commits);
      assert.deepEqual(exported,parts);
      await checkPi(outbox,parts,exported);
      const copy=name+'-replica';
      assert.deepEqual(run('replica',copy,owner,[{op:'applyBatch',expectedSequence:0,commits}]),[commits.length]);
      assert.deepEqual(run('read',copy,owner,reads),[commits,parts]);
    }
    console.log(name,commits.length,'commits',parts.length,'archive parts',cli?'Pi and V':'Pi');
  }
  compare('testdata/pi-chord-store.json',{revision,cases});
  const session=await exchange({entries,make,change,create:empty,context,StoreStorage,archive,run,cli,
    restore:async parts=>importStore(await backend(),parts,context,{outbox:true})});
  compare('testdata/pi-archive-resume.json',{revision,...session});
}finally{rmSync(root,{recursive:true,force:true})}
