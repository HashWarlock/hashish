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
      cwd:root,windowsHide:true,timeout:30000,env,input:requests.map(line).join(''),encoding:'utf8',
    });
    assert.ifError(p.error);
    if(reject) {
      assert.ok(p.status>0 && p.stdout==='',name+' unexpectedly opened');
      assert.doesNotMatch(p.stderr,/secret-value|review-🧭/);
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
