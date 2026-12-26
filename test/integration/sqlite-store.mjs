// Cross-platform CLI checks using only synthetic files and pinned Pi rows.
import assert from 'node:assert/strict';
import {spawn,spawnSync} from 'node:child_process';
import {once} from 'node:events';
import {closeSync,linkSync,mkdtempSync,openSync,readFileSync,realpathSync,rmSync,symlinkSync,writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join,resolve} from 'node:path';
import {createInterface} from 'node:readline';
import {DatabaseSync} from 'node:sqlite';
import test from 'node:test';
import {fixturePath,jsonl,names,rows,seed} from './sqlite-fixture.mjs';

const {revision,exchange:e,cases}=JSON.parse(readFileSync(fixturePath,'utf8'));
const ddl=readFileSync(new URL('../pi_sqlite.sql',fixturePath),'utf8').trim().replaceAll('\r\n','\n')
  .split(/^-- version \d\n/m).slice(1);
const windows=process.platform==='win32';
const program=resolve(process.env.HASHISH_SQLITE_CLI || (windows?'bin/hashish.exe':'bin/hashish'));
const status={op:'status'}, refresh={op:'refresh'}, mint={op:'mintId'};
const doc=at=>({op:'document',id:3,at});
const commit=(expectedSequence,batches)=>({op:'commit',expectedSequence,batches});
const result=value=>({result:value}), denied={error:'Request rejected'};
const head=(lastSequence,readOnly=false)=>result({lastSequence,readOnly,schemaVersion:3});
const line=v=>(typeof v==='string'?v:JSON.stringify(v))+'\n';
const env=windows?{SystemRoot:process.env.SystemRoot,Path:process.env.PATH}:{};
function workspace(t) {
  const root=realpathSync(mkdtempSync(join(tmpdir(),'vroom-sqlite-')));
  const args=(mode,name,prefix)=>['vroom','sqlite-store',mode,name,...(prefix?[prefix]:[]),'--root',root];
  const options={cwd:root,windowsHide:true,timeout:30000,env};
  const clients=new Set();
  t.after(async()=>{
    for(const c of clients)c.proc.kill();
    await Promise.all([...clients].map(c=>c.done));
    rmSync(root,{recursive:true,force:true,maxRetries:3});
  });
  function run(mode,name,requests=[],prefix='',reject=false,extra=[]) {
    const argv=[...args(mode,name,prefix),...extra];
    const input=requests.map(line).join('');
    const opts={...options,encoding:'utf8'};
    let p;
    if(reject && input) {
      // An invalid store must fail before it reads stdin. On macOS this can
      // race spawnSync's pipe write (EPIPE). Queue the same frames in a
      // private file so the child can exit without waiting for a writer.
      const path=join(root,'rejected-input.jsonl');
      writeFileSync(path,input,{mode:0o600});
      const fd=openSync(path,'r');
      try { p=spawnSync(program,argv,{...opts,stdio:[fd,'pipe','pipe']}); }
      finally { closeSync(fd); }
    } else p=spawnSync(program,argv,{...opts,input});
    assert.ifError(p.error);
    if(reject) {
      assert.ok(p.status>0 && p.stdout==='',name+' unexpectedly opened');
      assert.doesNotMatch(p.stderr,/secret-value|Review complete|review-🧭/);
      return;
    }
    assert.equal(p.status,0,p.stderr);
    return p.stdout.trim().split('\n').filter(Boolean).map(JSON.parse);
  }
  function start(mode,name) {
    const proc=spawn(program,args(mode,name,''),options);
    const done=once(proc,'close');
    const stream=createInterface({input:proc.stdout,crlfDelay:Infinity})[Symbol.asyncIterator]();
    let errors='';
    proc.stderr.setEncoding('utf8').on('data',data=>{errors+=data});
    clients.add({proc,done});
    return async request=>{
      proc.stdin.write(line(request));
      const data=await stream.next();
      assert.equal(data.done,false,errors);
      return JSON.parse(data.value);
    };
  }
  return {root,run,start};
}
function edit(path,f) {
  const db=new DatabaseSync(path);
  try{return f(db)}finally{db.close()}
}

// Generate an old schema with the exact Pi DDL and the pre-v3 quoted
// indexes. A missing entry in record_ids or a stale index is never repaired.
function create(path,version,values,prefix='') {
  edit(path,db=>{
    for(let step=0;step<=version;step++) {
      db.exec(ddl[step].replaceAll('PiPrefix_',prefix));
      if(step)db.exec('UPDATE '+prefix+'durable_schema SET version='+step);
    }
    if(!version)return;
    db.exec('DELETE FROM '+prefix+'durable_metadata');
    for(const name of names.slice(1))for(const row of values[name]) {
      const fields=Object.entries(row).map(([k,v])=>{
        if(k==='record'||k==='content')return JSON.stringify(v);
        if(version<3 && v!==null && ((k==='kind' && ['documents','tasks'].includes(name)) ||
          k==='key_value'||k==='request_id'))return JSON.stringify(v);
        return v;
      });
      db.prepare('INSERT INTO '+prefix+name+' VALUES ('+fields.map(()=>'?').join(',')+')').run(...fields);
    }
  });
}

test('34 Pi SQLite commit cases agree on receipts, projections, retained revisions and ID watermarks',t=>{
  assert.equal(revision,jsonl.revision);
  assert.equal(cases.length,34);
  const {root,run}=workspace(t);
  for(const [index,expected] of cases.entries()) {
    const {name,request,files}=jsonl.cases[index];
    assert.equal(name,expected.name);
    const file='case-'+index+'.sqlite';
    const [initial,reply,reopened]=run('create',file,[commit(0,seed(files)),{op:'commit',...request},refresh]);
    assert.equal(initial.result.stored,request.expectedSequence,name);
    assert.deepEqual(reply,result(expected.reply),name);
    assert.deepEqual(reopened,result(request.expectedSequence+expected.reply.stored),name);
    assert.deepEqual(rows(join(root,file)),expected.rows,name);
  }
});

test('Pi rows, V append, historical and current documents, task state and next ID survive reopen',t=>{
  const {root,run}=workspace(t);
  for(const prefix of ['','product_']) {
    const file=prefix+'review.sqlite', path=join(root,file);
    create(path,3,e.before,prefix);
    create(path,3,e.before,'neighbor_');
    assert.deepEqual(run('write',file,[status,commit(3,e.append),doc(2),doc('current'),{op:'task',id:4},
      {op:'entry',id:6},mint],prefix),[head(3),result(e.reply),result(e.snapshot.original),
        result(e.snapshot.current),result(e.snapshot.second),result(e.snapshot.entry),result(e.nextId)]);
    assert.deepEqual(rows(path,prefix),e.after);
    assert.deepEqual(run('read',file,[status,mint,commit(4,e.next),doc('current')],prefix),
      [head(4,true),denied,denied,result(e.snapshot.current)]);
    assert.deepEqual(rows(path,'neighbor_'),e.before);
  }
});

test('Open versions 0 through 3 twice, keep stable IDs and neighboring tables, leave read-only files alone',t=>{
  const {root,run}=workspace(t);
  for(const prefix of ['','board_'])for(let version=0;version<=3;version++) {
    const target=structuredClone(e.after);
    target.tasks[1]=e.before.tasks[1];
    target.documents[0].kind=target.documents[0].record.kind='plan-🧭';
    target.documents[0].key_value=target.documents[0].record.key='\\u0000/"';
    target.documents[0].family=1;
    const name=prefix+'v'+version+'.sqlite', path=join(root,name);
    create(path,version,target,prefix);
    create(path,3,e.before,'neighbor_');
    const bytes=readFileSync(path);
    if(version<3)run('read',name,[status],prefix,true);
    assert.deepEqual(readFileSync(path),bytes);
    const last=version?4:0;
    for(let round=0;round<2;round++) {
      assert.deepEqual(run('write',name,[status,mint],prefix),[head(last),result(version?8:2)]);
      if(version)assert.deepEqual(rows(path,prefix),target);
      assert.deepEqual(rows(path,'neighbor_'),e.before);
    }
    assert.deepEqual(run('read',name,[status],prefix),[head(last,true)]);
  }
});

test('An invalid migration rolls back every step and retries safely after repair',t=>{
  const {root,run}=workspace(t);
  for(const version of [1,2])for(const kind of ['"\\ud800"','"\\u0000"','"secret-value"']) {
    const name='bad'+version+'-'+kind.charCodeAt(1)+'-'+kind.charCodeAt(3)+'.sqlite', path=join(root,name);
    create(path,version,e.before);
    const replace=text=>edit(path,db=>db.prepare('UPDATE tasks SET kind=? WHERE id=2').run(text));
    replace(kind);
    const before=readFileSync(path);
    run('write',name,[status],'',true);
    assert.deepEqual(readFileSync(path),before);
    replace(JSON.stringify(e.before.tasks[0].kind));
    assert.deepEqual(run('write',name,[status]),[head(3)]);
    assert.deepEqual(rows(path),e.before);
  }
});

test('Independent readers hold their snapshot, competing writers recheck the head and reject stale retries',async t=>{
  const {start,run}=workspace(t);
  const name='writers.sqlite';
  assert.deepEqual(run('create',name,[status]),[head(0)]);
  const a=start('write',name), b=start('write',name), reader=start('read',name);
  assert.deepEqual(await Promise.all([a(status),b(status),reader(status)]),[head(0),head(0),head(0,true)]);
  const request=commit(0,e.initial);
  const answers=await Promise.all([a(request),b(request)]);
  assert.equal(answers.filter(r=>r.result?.stored===3).length,1);
  assert.equal(answers.filter(r=>r.error===denied.error).length,1);
  assert.deepEqual(await reader(doc('current')),result(null));
  assert.deepEqual(await reader(refresh),result(3));
  const stale=answers[0].error?a:b;
  assert.deepEqual(await stale(request),denied);
  assert.deepEqual(await stale(refresh),result(3));
  assert.deepEqual(await stale(commit(3,e.append)),result(e.reply));
  assert.equal((await reader(doc('current'))).result.value.count,1);
  assert.deepEqual(await reader(refresh),result(4));
  assert.deepEqual(await reader(doc('current')),result(e.snapshot.current));
  assert.deepEqual(await stale(commit(3,e.append)),denied);
});

test('Invalid schemas, triggers, lifetimes, indexes, JSON and metadata fail closed',t=>{
  const {root,run}=workspace(t);
  const errors=[
    'UPDATE durable_schema SET version=4',
    'DELETE FROM durable_metadata',
    "UPDATE durable_metadata SET next_id='5'",
    "UPDATE durable_metadata SET next_id='06'",
    'UPDATE durable_metadata SET next_seq=2',
    'DELETE FROM record_ids WHERE id=2',
    "UPDATE record_ids SET record_type='task' WHERE id=1",
    'DROP INDEX tasks_by_kind',
    'CREATE TRIGGER neighbor AFTER UPDATE ON tasks BEGIN DELETE FROM entries; END',
    'DROP TABLE tasks; CREATE VIEW tasks AS SELECT * FROM entries',
    "UPDATE tasks SET kind='secret-value'",
    "UPDATE conversations SET record='{\"id\":1,\"id\":1}'",
    "UPDATE conversations SET record='{\"id\":0.9999999999999999999}'",
    'UPDATE entries SET commit_seq=0',
    "UPDATE documents SET record=replace(record,'\"createdAt\":2','\"createdAt\":1.99999999999999999')",
    'DELETE FROM document_revisions WHERE seq=2',
    'UPDATE document_revisions SET version=2 WHERE seq=3',
    'UPDATE document_revisions SET seq=8 WHERE seq=3',
    'UPDATE document_revisions SET document_id=77 WHERE seq=3',
    "UPDATE documents SET record=json_set(record,'$.retiredAt',2),retired_at=2",
    "UPDATE documents SET record=json_set(record,'$.createdAt',1),created_at=1",
  ];
  for(const [i,statement] of errors.entries()) {
    const name='damaged-'+i+'.sqlite', path=join(root,name);
    create(path,3,e.before);
    edit(path,db=>db.exec(statement));
    const bytes=readFileSync(path);
    run('write',name,[status],'',true);
    assert.deepEqual(readFileSync(path),bytes,statement);
  }
});

test('Host chooses path, prefix, permissions and mode. No frame can switch them',t=>{
  const {root,run}=workspace(t);
  const name='access.sqlite', path=join(root,name);
  for(const prefix of ['1bad','a"b','sqlite_test','a;--','a'.repeat(65)])run('create',name,[],prefix,true);
  for(const bad of ['../bad.sqlite','bad.db','x.sqlite-wal','nul.sqlite'])run('create',bad,[],'',true);
  run('write',name,[],'',true);
  run('read',name,[],'',true);
  run('create',name,[],'',true,['--policy','allow']);
  assert.deepEqual(run('create',name,[
    {...status,path:'secret-value'},{...commit(0,[[]]),prefix:'other_'},commit(0,Array(65).fill([])),
    '{"op":"commit","expectedSequence":0.0,"batches":[[]]}',status,
  ]),[denied,denied,denied,denied,head(0)]);
  run('create',name,[],'',true);
  run('write',name,[],'another_',true);
  writeFileSync(path+'-other','secret-value');
  if(!windows) {
    symlinkSync(path,join(root,'link.sqlite'));
    run('write','link.sqlite',[],'',true);
    symlinkSync(path+'-other',path+'-wal');
    run('read',name,[],'',true);
  }
  linkSync(path,join(root,'hard.sqlite'));
  run('write','hard.sqlite',[],'',true);
});

test('Exhausted metadata and rollback preserve the last safe sequence',t=>{
  const {run,root}=workspace(t);
  const name='limits.sqlite', path=join(root,name);
  create(path,3,e.before);
  edit(path,db=>db.exec("UPDATE durable_metadata SET next_id='9007199254740992', next_seq=9007199254740991"));
  const before=rows(path);
  const seq=Number.MAX_SAFE_INTEGER-1;
  assert.deepEqual(run('write',name,[status,mint,commit(seq,[[]]),status]),[head(seq),denied,denied,head(seq)]);
  assert.deepEqual(rows(path),before);
});
