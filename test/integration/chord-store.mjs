// Synthetic Durable source and replica sessions. No network or live product.
import assert from 'node:assert/strict';
import {spawnSync} from 'node:child_process';
import {mkdtempSync,readFileSync,realpathSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join,resolve} from 'node:path';
import {DatabaseSync} from 'node:sqlite';
import test from 'node:test';

const path=new URL('../../hashish/internal/durable/testdata/pi-chord-store.json',import.meta.url);
const {cases}=JSON.parse(readFileSync(path,'utf8'));
const rich=JSON.parse(readFileSync(new URL('pi-archive-resume.json',path),'utf8'));
const windows=process.platform==='win32';
const program=resolve(process.env.HASHISH_STORE_CLI || (windows?'bin/hashish.exe':'bin/hashish'));
const env=windows?{SystemRoot:process.env.SystemRoot,Path:process.env.PATH}:{};
const exportAll={op:'export'},status={op:'status'},mint={op:'mintId'};
const outbox=(after=0,limit=1000)=>({op:'outbox',after,limit});
const transfer=(commits,expectedSequence=0)=>({op:'applyBatch',expectedSequence,commits});
const denied={error:'Request rejected'},result=value=>({result:value});
const line=v=>(typeof v==='string'?v:JSON.stringify(v))+'\n';

function workspace(t) {
  const root=realpathSync(mkdtempSync(join(tmpdir(),'vroom-store-')));
  t.after(()=>rmSync(root,{recursive:true,force:true,maxRetries:3}));
  function run(mode,name,requests=[],owner='harness',reject=false,extra=[]) {
    const p=spawnSync(program,['vroom','chord-store',mode,name,owner,'--root',root,...extra],{
      cwd:root,windowsHide:true,timeout:30000,env,input:Array.isArray(requests)?requests.map(line).join(''):requests,encoding:'utf8',
    });
    assert.ifError(p.error);
    if(reject) {
      assert.ok(p.status>0 && p.stdout==='',name+' unexpectedly opened');
      assert.doesNotMatch(p.stderr,/secret-value|review-🧭|Café|Prepare handoff/);
      return;
    }
    assert.equal(p.status,0,p.stderr);
    return p.stdout.trim().split('\n').filter(Boolean).map(JSON.parse);
  }
  return {root,run};
}

for(const {name,owner,requests,results,commits,parts} of cases) {
  test('Chord Durable source and restarted replica match pinned Pi '+name,t=>{
    const {run}=workspace(t);
    assert.deepEqual(run('create',name,requests,owner),results.map(result));
    const reads=[outbox(0,2),outbox(2),outbox(commits.length),exportAll];
    const expected=[commits.slice(0,2),commits.slice(2),[],parts].map(result);
    assert.deepEqual(run('read',name,reads,owner),expected);
    const copy=name+'-copy';
    assert.deepEqual(run('replica',copy,[transfer(commits.slice(0,2))],owner),[result(2)]);
    assert.deepEqual(run('replica',copy,[transfer(commits.slice(2),2)],owner),[result(commits.length)]);
    assert.deepEqual(run('read',copy,reads,owner),expected);
  });
}

test('Chord refuses every malformed suffix atomically and preserves the prior archive',t=>{
  const {run}=workspace(t);
  const {commits,parts}=cases[0];
  const copy='replica';
  const [head,prior]=run('replica',copy,[transfer(commits.slice(0,2)),exportAll]);
  assert.deepEqual(head,result(2));
  const mutations=[
    c=>c[1].seq++, c=>c[1].nextId--, c=>c[1].writes[0].revision++,
    c=>c[0].writes.shift(), c=>c[0].writes[0].row.record_type='task',
    c=>c[0].writes[1].record.owner='elsewhere', c=>c[0].writes[1].record.namespace='session',
    c=>c[0].writes[1].record.meta='{"id":4,"id":2}', c=>c[0].writes[1].base.fingerprint='other',
    c=>c[2].writes[1].revision--, c=>c[2].writes[3].record.retiredAt++,
    c=>c[3].writes.pop(), c=>c[3].writes[1].row.commit_seq--, c=>c[3].writes[1].row.conversation_id++,
    c=>c[4].writes[1].columns.record++, c=>c[4].writes[1].row.status='sleeping',
    c=>c[5].writes[1].table='other:submissions', c=>c[6].writes[0].extra=true,
  ];
  const requests=mutations.flatMap(mutate=>{
    const data=structuredClone(commits.slice(2));
    mutate(data);
    return [transfer(data,2),exportAll];
  });
  assert.deepEqual(run('replica',copy,requests),mutations.flatMap(()=>[denied,prior]));
  assert.deepEqual(run('read',copy,[exportAll]),[prior]);
  assert.deepEqual(run('replica',copy,[transfer(commits.slice(2),2),exportAll]),[result(commits.length),result(parts)]);
});

test('Chord restricts the role, frame, owner, safe IDs and read cursor',t=>{
  const {run}=workspace(t);
  const {commits,requests}=cases[0];
  const first=requests[0],apply=transfer(commits);
  run('read','absent',[],'harness',true);
  run('create','bad',[],'Bad owner',true);
  run('create','source',[],'harness',true,['--policy','policy.json']);
  const malformed=['{"op":"status","op":"export"}','{"op":"outbox","after":0.0,"limit":1}',
    '{"op":"commit","expectedSequence":0.9999999999999999999,"batches":[[]]}',
    {op:'export',owner:'other'},outbox(-1),outbox(2),outbox(0,0),outbox(0,1001),apply];
  assert.deepEqual(run('create','source',malformed),malformed.map(()=>denied));
  run('create','source',[],'harness',true);
  run('replica','source',[],'harness',true);
  run('write','source',[],'other',true);
  assert.deepEqual(run('read','source',[mint,first,apply]),[denied,denied,denied]);
  const max=Number.MAX_SAFE_INTEGER;
  const write=id=>({op:'commit',expectedSequence:1,batches:[[{type:'conversation',value:{id}}]]});
  assert.deepEqual(run('write','source',[write(max),mint,first]),[
    result({kind:'stored',stored:1,receipts:[[0,2]]}),denied,denied]);
  assert.deepEqual(run('write','source',[mint]),[denied]);
  assert.deepEqual(run('replica','copy',[mint,first,apply,apply]),[denied,denied,result(commits.length),denied]);
  run('write','copy',[],'harness',true);
  const schema=structuredClone(commits.slice(0,1));
  schema[0].writes[0].fingerprint='faked';
  assert.deepEqual(run('replica','new',[transfer(schema),outbox()]),[denied,result([])]);
  const rounded=JSON.stringify(transfer(commits)).replace('"record":{"id":1}', '"record":{"id":0.999999999999999999}');
  assert.notEqual(rounded,JSON.stringify(transfer(commits)));
  assert.deepEqual(run('replica','new',[rounded,outbox()]),[denied,result([])]);
  run('read','new',[],'harness',true);
});

test('Chord exposes historical records after retirement and detects changed on-disk revisions',t=>{
  const {root,run}=workspace(t);
  const {commits}=cases[1];
  const owner=cases[1].owner;
  run('replica','history',[transfer(commits)],owner);
  const doc=(id,at='current')=>({op:'document',id,at});
  const find=(kind,key,at='current')=>({op:'findDocument',address:{kind,key,scope:{kind:'conversation',conversationId:1}},at});
  const rows=run('read','history',[doc(2,3),doc(2,4),doc(2),doc(5),find('preview'),find('roadmap','plan'),status],owner);
  assert.deepEqual(rows.slice(0,4).map(x=>x.result?.value?.n??x.result),[0,2,null,8]);
  assert.equal(rows[4].result.id,3);
  assert.equal(rows[5].result.id,6);
  assert.equal(rows[6].result.lastSequence,commits.length);
  const db=new DatabaseSync(join(root,'.hashstack','vroom.sqlite'));
  try {
    assert.equal(db.prepare("UPDATE chord_versions SET body=replace(body,'roadmap','roadmop') WHERE revision=1").run().changes,1);
  }finally{db.close()}
  run('read','history',[],owner,true);
});

test('Pi rich entries and document history survive import, restart and another turn',t=>{
  const {run}=workspace(t);
  const {owner,reserved,initial,accepted,unused,parts,reads,ids,request,outcome,suffix,after,updated}=rich;
  const {lastSeq,nextId}=parts[0];
  const name='restored';
  const original=run('create','original',[...reserved.map(()=>mint),initial,mint,exportAll],owner);
  assert.deepEqual(original,[...reserved,accepted,unused,parts].map(result));
  const current={readOnly:false,replica:false,owner,lastSequence:lastSeq,nextId,outboxFloor:lastSeq};
  assert.deepEqual(run('import',name,JSON.stringify(original.at(-1))+'\r\n'),[result(current)]);
  run('import',name,[result(parts)],owner,true);
  run('replica',name,[],owner,true);
  run('write',name,[],'other',true);
  const lookup=(pairs,commands=[],expected=[])=>{
    assert.deepEqual(run('read',name,[...pairs.map(([q])=>q),...commands]),
      [...pairs.map(([,v])=>result(v)),...expected]);
  };
  lookup(reads,[outbox(lastSeq-1),outbox(lastSeq),exportAll,mint,request],
    [denied,result([]),result(parts),denied,denied]);
  const forFork=run('read',name,[{op:'readContext',conversationId:11},
    {op:'readContext',conversationId:1,at:10},{op:'readContext',conversationId:1}]);
  assert.deepEqual(forFork[0],forFork[1]);
  assert.deepEqual(forFork[0].result.entries.map(e=>e.id),[10,5,6,7,8,9]);
  assert.deepEqual(forFork[2].result.entries.map(e=>e.id),[12]);
  assert.deepEqual(run('write',name,[{...request,expectedSequence:0},mint,mint,request,request,status]),
    [denied,...ids.map(result),result(outcome),denied,result({...current,nextId:17,lastSequence:11})]);
  const stable=reads.filter(([q])=>q.op!=='scanEntries');
  lookup([...stable,...after],[outbox(lastSeq),outbox(lastSeq,1),outbox(lastSeq+1),outbox(lastSeq+2),
    outbox(lastSeq+3),exportAll],[result(suffix),result(suffix.slice(0,1)),result(suffix.slice(1)),
      result([]),denied,result(updated)]);
  assert.deepEqual(run('read',name,[{op:'readContext',conversationId:11}]),[forFork[0]]);
  run('import','third',[result(updated)]);
  assert.deepEqual(run('write','third',[outbox(lastSeq),outbox(lastSeq+2),mint]),[denied,result([]),result(17)]);
});

test('Archive import is single-use and refuses damaged layouts, rows, metadata and histories',t=>{
  const {run}=workspace(t);
  const {parts}=rich;
  const target='clean';
  const mutations=[
    p=>p[0].format++,p=>p[0].schema--,p=>p[0].host='other',p=>p[0].lastSeq=65537,p=>p[0].nextId=12,
    p=>p[0].lastSeq=4,p=>p.at(-1).writes--,p=>p.pop(),p=>p[1].fingerprint='other',
    p=>p[4].table='other:conversations',p=>p[5]=p[4],p=>p[7].columns.record++,
    p=>p[8].row.conversation_id++,p=>p[9].row.commit_seq=1,p=>p[10].row.record.id=6,
    p=>p[11].row.commit_seq=10,p=>p[12].row.record.head=9,p=>p[17].row.id++,
    p=>p[21].row.record_type='task',p=>p[38].row.status='waiting',
    p=>p[44].record.revision++,p=>p[44].record.version++,p=>p[44].record.namespace='session',
    p=>p[44].record.owner='foreign',p=>p[44].record.meta='{"id":2,"id":2}',
    p=>p[44].record.createdAt++,p=>p[44].record.retiredAt=3,p=>p[45].seq++,
    p=>p[46].id=3,p=>p[46].content.version++,p=>p[46].content.extra='secret-value',
    p=>p[46].content.ops=[['unknown']],p=>{p.splice(46,1);p.at(-1).writes--},
    p=>{p.splice(26,1);p.at(-1).writes--},p=>{[p[2],p[3]]=[p[3],p[2]]},
  ];
  for(const damage of mutations){
    const copy=structuredClone(parts);
    damage(copy);
    run('import',target,[result(copy)],'harness',true);
  }
  const frame=JSON.stringify(result(parts));
  for(const [from,to] of [['"nextId":15','"nextId":14.9999999999999999999'],
    ['"lastSeq":9','"lastSeq":9e0'],['"id":11','"id":11.0'],['"at":10','"at":1e1'],
    ['"commit_seq":3','"commit_seq":3.0'],['"revision":2','"revision":2e0'],
    ['"schema":4','"schema":3,"sche\\u006da":4']]){
    const changed=frame.replace(from,to);
    assert.notEqual(changed,frame);
    run('import',target,[changed],'harness',true);
  }
  for(const input of ['',frame,frame+'\n\n',frame+'\n'+line(mint),line({result:parts,extra:true}),
    frame+' '.repeat(1048576)+'\n','['.repeat(65)+']'.repeat(65)+'\n']){
    run('import',target,input,'harness',true);
  }
  run('import',target,[result(parts)],'other',true);
  run('import',target,[result(parts)],'harness',true,['--policy','policy.json']);
  run('read',target,[],'harness',true);
  run('create',target,[]);
  run('import',target,[result(parts)],'harness',true);
  assert.deepEqual(run('write',target,[mint]),[result(2)]);
  run('replica','replica',[transfer(cases[0].commits)]);
  run('import','replica',[result(parts)],'harness',true);
  assert.deepEqual(run('read','replica',[exportAll]),[result(cases[0].parts)]);
});

test('A private archive can span input chunks and normal request limits',t=>{
  const {run}=workspace(t);
  const parts=structuredClone(rich.parts);
  for(const p of parts.filter(p=>p.table==='harness:entries'&&p.row)){
    p.row.record.data={text:'📎'.repeat(3600)};
  }
  assert.ok(Buffer.byteLength(line(result(parts)))>65536);
  run('import','large',[result(parts)]);
  assert.deepEqual(run('read','large',[exportAll]),[result(parts)]);
});

test('Archive restore checks singleton aliases, discarded revisions and the stored snapshot',t=>{
  const {root,run}=workspace(t);
  const {parts,owner}=cases[1];
  const target='snap';
  const collision=structuredClone(parts);
  const record=collision.find(p=>p.kind==='document.create'&&p.record.id===6).record;
  // The live preview uses an explicit empty key. Its engine address
  // also excludes a second document whose metadata omits the key.
  const meta=JSON.parse(record.meta);
  delete meta.key;
  delete record.key;
  meta.kind=record.kind='preview';
  record.meta=JSON.stringify(meta);
  run('import',target,[result(collision)],owner,true);
  for(const revision of [1,5]){
    const invalid=structuredClone(parts);
    invalid.find(p=>p.kind==='document.create'&&p.record.id===3).record.revision=revision;
    run('import',target,[result(invalid)],owner,true);
  }
  run('import',target,[result(parts)],owner);
  const find=key=>({op:'findDocument',address:{kind:'preview',key,scope:{kind:'conversation',conversationId:1}},at:'current'});
  const [first,second]=run('read',target,[find(),find('')],owner);
  assert.equal(first.result.id,3);
  assert.deepEqual(first,second);
  const db=new DatabaseSync(join(root,'.hashstack','vroom.sqlite'));
  try {
    assert.equal(db.prepare("UPDATE chord_versions SET body=replace(body,'preview','changed') WHERE revision=1").run().changes,1);
  }finally{db.close()}
  run('read',target,[],owner,true);
});
