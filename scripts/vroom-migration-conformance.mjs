// Run the pinned Roam migration tests with the original pre-reset fixture
// writer. For each attempted store conversion give V the same SQLite input
// and compare every table, row, index and refusal. No user data is opened.
import assert from 'node:assert/strict';
import {execFileSync,spawnSync} from 'node:child_process';
import {existsSync,mkdirSync,mkdtempSync,readFileSync,readdirSync,realpathSync,rmSync,writeFileSync} from 'node:fs';
import {copyFile,lstat,mkdir,readFile,readdir,readlink,rename,rm,symlink,writeFile} from 'node:fs/promises';
import {basename,dirname,join,resolve} from 'node:path';
import {tmpdir} from 'node:os';
import {stripTypeScriptTypes} from 'node:module';
import {backup,DatabaseSync} from 'node:sqlite';
import {storeReference} from './vroom-store-reference.mjs';

const fs={copyFile,lstat,mkdir,readFile,readdir,readlink,rename,rm,symlink,writeFile};
const [repo,mode]=process.argv.slice(2);
assert.ok(repo && process.argv.length===4 && ['--write','--check'].includes(mode));
const {revision,openStore,openNodeSqliteDatabase,sqliteBackend,context,apply}=await storeReference(repo,{migration:true});
const root=realpathSync(mkdtempSync(join(tmpdir(),'vroom-migration-')));
const cli=resolve(process.env.HASHISH_STORE_CLI||'bin/hashish');
const src=path=>execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',
  revision+':apps/roam/'+path+'.ts'],{encoding:'utf8'});
function load(path,deps,names='') {
  const text=src(path).replace(/^import [\s\S]*?;\r?$/gm,'').replace(/^export /gm,'');
  assert.ok(!/^(?:import|export) /m.test(text));
  const code=stripTypeScriptTypes(text,{mode:'strip'});
  return Function(...Object.keys(deps),'"use strict";\n'+code+'\nreturn {'+names+'};')(...Object.values(deps));
}
const frozen=(name,symbols,deps={})=>load('src/migrate/'+name,deps,symbols);
const {PRERESET}=frozen('prereset','PRERESET');
const {RESET}=frozen('reset','RESET');
const legacy=frozen('legacy','LEGACY_CELLS,LEGACY_DOCUMENTS,LEGACY_DURABLE_DOCUMENTS,LEGACY_SUMMARIES,LEGACY_PREFERENCES');
const rules=frozen('reset-rules','RENAMED_TABLES,DROPPED_TABLES,SAME_SHAPE_REQUESTS,RESHAPED_JSON,RESHAPED_JOBS,THINGS,DATA_STEPS,pluginSourceOf,SOURCE_COLUMNS');
const {convertStore,Refusal}=frozen('convert-store','convertStore,Refusal',{...legacy,...rules,apply});
const {checkStore}=frozen('check-store','checkStore',rules);
const openPrivateStore=async path=>openStore(await sqliteBackend(await openNodeSqliteDatabase(path)),context,{outbox:true});
const temp=()=>mkdtempSync(join(root,'case-'));
const fixture=load('test/migrate/fixture',{context,openPrivateStore,DatabaseSync,join,PRERESET,
  mkdtemp:temp,tmpdir},'caseFolder,preResetStore,recordTable,recordDocument,catalogOf,rowsOf');
function emit(file,body) {
  const url=new URL('../hashish/internal/roommigration/'+file,import.meta.url);
  if(mode==='--write')writeFileSync(url,body);
  else assert.equal(readFileSync(url,'utf8'),body,file);
}
function manifest(data) {
  const members=Object.entries(data).map(([name,values])=>'  '+JSON.stringify(name)+': {\n'+
    Object.entries(values).map(([key,value])=>'    '+JSON.stringify(key)+': '+JSON.stringify(value)).join(',\n')+'\n  }');
  return '{\n  "revision": "'+revision+'",\n'+members.join(',\n')+'\n}\n';
}
const common={assert,join,DatabaseSync,...fixture,context,openPrivateStore,PRERESET,RESET,Refusal,checkStore};
async function suite(name,deps) {
  const tests=[];
  let before=()=>{};
  const result=load('test/migrate/'+name+'.test',{...common,...deps,
    beforeEach:fn=>{before=fn},describe:(_,fn)=>fn(),it:(title,fn)=>tests.push({title,fn})},
    name==='convert-store'?'close:()=>{if(db.isOpen)db.close()}':'');
  for(const {title,fn} of tests) {
    await before();
    try {await fn()} catch(e) {throw new Error(title,{cause:e})} finally {result.close?.()}
  }
  console.log('Pinned Pi',name,tests.length,'cases');
  return tests.length;
}
const values=[];
function capture(all) {
  return Object.fromEntries(Object.entries(all).map(([key,fn])=>[key,(old,version)=>{
    const expected=fn(old,version);
    values.push({key,version,old,expected});
    return expected;
  }]));
}
const layers=Object.fromEntries(Object.entries(legacy).map(([k,v])=>[k,capture(v)]));
try {
  emit('pre.json',manifest(PRERESET));
  emit('reset.json',manifest(RESET));
  assert.equal(await suite('legacy',layers),11);
  emit('testdata/pi-values.json','[\n'+values.map(v=>'  '+JSON.stringify(v)).join(',\n')+'\n]\n');
  console.log('Frozen readers',values.length,'values,',Object.keys(PRERESET.tables).length,'tables');
  if(mode==='--check')await compare();
} finally {
  rmSync(root,{recursive:true,force:true});
}

function run(data,action='apply') {
  const args=['vroom',action==='inspect'?'inspect-install':'migrate',basename(data)];
  if(action==='apply')args.push('apply');
  const result=spawnSync(cli,[...args,'--root',dirname(data)],{encoding:'utf8',timeout:30000});
  if(result.error)throw result.error;
  assert.ok([0,1].includes(result.status),result.stderr);
  return result;
}
function success(result) {
  assert.equal(result.status,0,result.stderr);
  return JSON.parse(result.stdout);
}
function inspect(data) {
  const result=run(data,'inspect');
  if(result.status)throw new Error(result.stderr);
  assert.equal(success(result).compatible,true);
}
async function migrate(data,{dryRun,now}) {
  const result=run(data,dryRun?'preview':'apply');
  if(result.status)throw new Error(result.stderr);
  const report=success(result);
  if(report.backup && now) {
    // The V command always uses UTC from the host. Normalize the clock
    // only after checking the actual path, so Pi's fixed-time test runs.
    assert.equal(dirname(report.backup),dirname(data));
    assert.match(basename(report.backup),/^data\.pre-reset-\d{8}-\d{6}$/);
    const fixed=data+'.pre-reset-'+now.toISOString().replace(/[-:]/g,'').replace('T','-').slice(0,15);
    if(fixed!==report.backup)await fs.rename(report.backup,fixed);
    report.backup=fixed;
  }
  return {backup:undefined,...report};
}
function decoded(value) {
  if(typeof value==='string' && (value.startsWith('{') || value.startsWith('['))) {
    try {return JSON.parse(value)} catch {}
  }
  return value;
}
function dump(db) {
  const tables={};
  for(const {name} of db.prepare("SELECT name FROM sqlite_master WHERE type='table' ORDER BY name").all()) {
    const entries=db.prepare('SELECT * FROM "'+name.replaceAll('"','""')+'"').all();
    tables[name]=entries.map(row=>Object.fromEntries(Object.entries(row).map(([k,v])=>[k,decoded(v)])));
  }
  const indexes=db.prepare("SELECT name,tbl_name FROM sqlite_master WHERE type='index' ORDER BY name").all()
    .map(row=>({...row,columns:db.prepare('SELECT name FROM pragma_index_info(?) ORDER BY seqno').all(row.name)}));
  return {tables,indexes};
}
async function compare() {
  let count=0, refused=0;
  function compareStore(db,manifests) {
    const parent=temp(), data=join(parent,'data'), file=join(data,'server','store.sqlite');
    mkdirSync(dirname(file),{recursive:true,mode:0o700});
    db.prepare('VACUUM INTO ?').run(file);
    const before=readFileSync(file);
    const native=run(data);
    count++;
    let result;
    try {result=convertStore(db,manifests)}
    catch(error) {
      if(!(error instanceof Refusal))throw error;
      assert.equal(native.status,1);
      const reason=[/which the pre-reset build does not have/,/pre-reset build's 3/i,
        /start this Pi once with the pre-reset build/,/finish it with the pre-reset build first/]
        .find(pattern=>pattern.test(error.message));
      if(reason)assert.match(native.stderr,reason);
      assert.deepEqual(readdirSync(parent),['data']);
      assert.deepEqual(readFileSync(file),before);
      refused++;
      throw error;
    }
    const {backup:old}=success(native);
    assert.deepEqual(readFileSync(join(old,'server','store.sqlite')),before);
    const output=new DatabaseSync(file,{readOnly:true});
    try {
      assert.deepEqual(checkStore(output,RESET),[]);
      const expected=dump(db);
      // The reference test re-opens through Chord after convertStore.
      // Its sole schema change is the reset version marker.
      assert.equal(expected.tables.chord_store_schema[0].version,3);
      expected.tables.chord_store_schema[0].version=4;
      assert.deepEqual(dump(output),expected);
    } finally {output.close()}
    return result;
  }
  assert.equal(await suite('convert-store',{convertStore:compareStore}),17);
  console.log('Compared',count,'attempts including',refused,'refusals');
  assert.deepEqual([count,refused],[18,5]);
  const path=join(temp(),'catalog.sqlite');
  const all=await fixture.preResetStore(path);
  try {
    for(const key of Object.keys(PRERESET.tables))
      fixture.recordTable(all,key.startsWith('pi.things.')?'pi.things.store':'sample.store',key);
    compareStore(all,{pre:PRERESET,target:RESET});
    console.log('Compared all 80 pre-reset tables in one catalog');
  } finally {all.close()}
  for(const history of ['latest','rewindable']) {
    const db=await fixture.preResetStore(join(temp(),'history.sqlite'));
    try {
      const id=fixture.recordDocument(db,{owner:'pi.harness',namespace:'session',kind:'pi.subagents.delivered',
        history,version:2,fingerprint:'',value:{delivered:1,stops:0}});
      db.exec('UPDATE chord_meta SET last_seq=2');
      db.prepare('INSERT INTO chord_revisions VALUES(?,?,?,?,?)')
        .run(id,2,'delta',2,JSON.stringify([['s',['stops'],3]]));
      const attempt=()=>compareStore(db,{pre:PRERESET,target:RESET});
      if(history==='rewindable')assert.throws(attempt,Refusal);
      else {
        attempt();
        assert.deepEqual(JSON.parse(db.prepare('SELECT content FROM chord_revisions').get().content),
          {senders:{main:{answer:1,stops:3}}});
      }
    } finally {db.close()}
  }
  console.log('Compared Durable delta replay and rewindable refusal');
  const pi=frozen('migrate','migrateDataDir',{...common,...fs,basename,dirname,backup,BACKGROUND_CONTEXT:context,
    privateDirectory:p=>fs.mkdir(p,{recursive:true,mode:0o700}),stagedDir:p=>join(p,'staged'),
    writePrivate:fs.writeFile,askServer:async()=>({kind:'none'}),convertStore});
  const guard=frozen('pre-reset-check','refusePreResetData',{existsSync,join,DatabaseSync,PRERESET_STORE_SCHEMA:3});
  assert.equal(await suite('migrate',{...fs,...pi,...guard}),8);
  assert.equal(await suite('migrate',{...fs,migrateDataDir:migrate,refusePreResetData:inspect}),8);
  if(process.env.HASHISH_MIGRATION_BENCH==='1')await measure();
}

async function measure() {
  const samples={preview:[],apply:[]};
  for(let trial=-3;trial<30;trial++) {
    const data=join(temp(),'data');
    for(const part of ['server','workers/a','workers/b']) {
      const dir=join(data,part);
      await mkdir(dir,{recursive:true,mode:0o700});
      const db=await fixture.preResetStore(join(dir,'store.sqlite'));
      try {
        fixture.recordTable(db,'pi.tools.coding-store','pi.tools.coding');
        for(let i=0;i<16;i++)fixture.recordDocument(db,{owner:'pi.mcp.store',kind:'pi.mcp.servers',
          key:String(i),version:5,fingerprint:'old',value:{transport:null,alias:'',source:'',token:'',retired:[]}});
      } finally {db.close()}
    }
    for(const mode of ['preview','apply']) {
      const start=performance.now();
      const report=success(run(data,mode));
      const elapsed=performance.now()-start;
      assert.equal(report.stores.length,3);
      assert.equal(Boolean(report.backup),mode==='apply');
      if(trial>=0)samples[mode].push(+elapsed.toFixed(3));
    }
  }
  console.log('Migration ms',JSON.stringify(samples));
}
