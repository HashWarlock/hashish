// Exercise only the pinned, allowlisted Pi and Chord sources. All paths
// point into a newly created private directory. No live Vroom data.
import assert from 'node:assert/strict';
import {readFileSync,writeFileSync,mkdtempSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {spawnSync} from 'node:child_process';
import {jsonl,rows,seed} from '../test/integration/sqlite-fixture.mjs';
import {reference} from './vroom-jsonl-reference.mjs';

const [repo,mode]=process.argv.slice(2);
assert.ok(repo && ['--check','--write'].includes(mode) && process.argv.length===4);
const {revision,sqlite}=await reference(repo,{sqliteSuite:true});
const base=new URL('../hashish/internal/durable/',import.meta.url);
function compare(file,data) {
  const target=new URL(file,base);
  if(mode==='--write')writeFileSync(target,data);
  else assert.equal(readFileSync(target,'utf8'),data,file);
}
const prefix='PiPrefix_';
const schema=sqlite.createSqliteSchema(prefix);
const versions=sqlite.createSqliteMigrations(schema);
assert.equal(sqlite.CURRENT_SQLITE_SCHEMA_VERSION,3);
const root=mkdtempSync(join(tmpdir(),'vroom-sqlite-reference-'));
try {
  // Compile Pi’s three migrations as a fixed template. Only the checked
  // identifier prefix is substituted by V. No SQL is read from requests.
  const file=join(root,'schema.sqlite');
  const db=await sqlite.openNodeSqliteDatabase(file);
  for(let i=0;i<=3;i++) {
    await sqlite.applySqliteMigrationsForSchema(db,schema,versions.slice(0,i));
    const [row]=await db.all('SELECT version FROM PiPrefix_durable_schema');
    assert.equal(row.version,i);
  }
  const table=await db.get("SELECT sql FROM sqlite_schema WHERE name='PiPrefix_durable_schema'");
  await db.close();
  const migrations=[[table.sql,'INSERT INTO PiPrefix_durable_schema (singleton, version) VALUES (1, 0)'],
    ...versions.map(v=>v.statements)];
  compare('pi_sqlite.sql',migrations.map((list,i)=>'-- version '+i+'\n'+list.join(';\n')+';\n').join(''));
  const cli=process.env.HASHISH_SQLITE_CLI;
  const frame=(mode,name,prefix,requests)=>{
    const proc=spawnSync(cli,['vroom','sqlite-store',mode,name,...(prefix?[prefix]:[]),'--root',root],{
      cwd:root,input:requests.map(v=>JSON.stringify(v)+'\n').join(''),encoding:'utf8',timeout:30000,
    });
    assert.equal(proc.status,0,proc.stderr);
    return proc.stdout.trim().split('\n').map(line=>JSON.parse(line));
  };
  async function publish(store,batches) {
    const receipts=[];
    const {kind,stored}=await store.commit(batches,(i,seq)=>receipts.push([i,seq]),{});
    assert.equal(stored,receipts.length);
    return {kind,stored,receipts};
  }
  async function inspect(store) {
    return {
      original:await store.document(3,2,{}),current:await store.document(3,'current',{}),
      first:await store.task(2,{}),second:await store.task(4,{}),entry:await store.entry(6,{}),
    };
  }
  const cases=[];
  assert.equal(jsonl.revision,revision);
  for(const {name,files,request} of jsonl.cases) {
    const path=join(root,name+'.sqlite');
    const session=await sqlite.openNodeSqliteStorage(path);
    const initial=await publish(session,seed(files));
    assert.equal(initial.stored,request.expectedSequence,name);
    const reply=await publish(session,request.batches);
    await session.close({});
    cases.push({name,reply,rows:rows(path)});
  }
  const sample=jsonl.cases.find(c=>c.name==='interleaved-ordinals');
  const initial=[...seed(sample.files),...sample.request.batches];
  const task=initial[2][1].value;
  const change=count=>({type:'document.change',id:3,content:{kind:'delta',version:1,ops:[['s',['count'],count]]}});
  const append=[[change(2),{type:'task',value:{...task,state:{status:'sleeping',checkpoint:2,until:10}}},
    {type:'entry',value:{id:6,conversationId:1,kind:'note',data:'Review complete',head:5}},
    {type:'submission',value:{id:7,conversationId:1,status:'queued',requestId:'review-🧭'}}]];
  const next=[[change(3)]];
  const golden=join(root,'golden.sqlite');
  const control=await sqlite.openNodeSqliteStorage(golden);
  await publish(control,initial);
  const before=rows(golden);
  const reply=await publish(control,append);
  const after=rows(golden);
  const snapshot=await inspect(control);
  const nextId=await control.mintId();
  await control.close({});
  assert.equal(nextId,8);
  assert.deepEqual([snapshot.original.value.count,snapshot.current.value.count],[0,2]);
  assert.deepEqual(reply.receipts,[[0,4]]);
  const exchange={initial,append,next,before,reply,after,snapshot,nextId};
  compare('testdata/pi-sqlite.json',JSON.stringify({revision,exchange,cases},null,0)+'\n');

  // Optional executable check against two independent real Pi sessions.
  // The native CI jobs also compare against the same rows on every platform.
  if(cli)for(const p of ['','room_']) {
    const name=p+'handoff.sqlite', path=join(root,name);
    const other=await sqlite.openNodeSqliteStorage(path,{prefix:'other_'});
    await publish(other,initial);
    await other.close({});
    const open=()=>sqlite.openNodeSqliteStorage(path,p?{prefix:p}:{});
    const source=await open();
    await publish(source,initial);
    await source.close({});
    assert.deepEqual(rows(path,p),before);
    const requests=[{op:'commit',expectedSequence:3,batches:append},{op:'document',id:3,at:'current'}];
    assert.deepEqual(frame('write',name,p,requests),[{result:reply},{result:snapshot.current}]);
    assert.deepEqual(rows(path,p),after);
    const reader=await open();
    assert.deepEqual(await inspect(reader),snapshot);
    assert.equal(await reader.mintId(),nextId);
    assert.deepEqual((await publish(reader,next)).receipts,[[0,5]]);
    const latest=await reader.document(3,'current',{});
    await reader.close({});
    assert.deepEqual(frame('read',name,p,[{op:'status'},requests[1]]),[
      {result:{lastSequence:5,readOnly:true,schemaVersion:3}},{result:latest},
    ]);
    assert.deepEqual(rows(path,'other_'),before);
    console.log('Pi → V → Pi → V',p||'default','3 → 4 → 5, documents, entry, tasks, next ID and neighbor verified');
  }
  console.log('Pi SQLite',revision.slice(0,7),versions.length,'migrations,',cases.length,'commit cases');
}finally{rmSync(root,{recursive:true,force:true})}
