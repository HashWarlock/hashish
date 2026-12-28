// Node 24. Pinned, static ES modules only. No npm install, bundler, network,
// deployment, account or dynamic code execution inside the Worker.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync,mkdirSync,mkdtempSync,rmSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';
import {tmpdir} from 'node:os';
import {join,posix,resolve} from 'node:path';

const [repo,mode]=process.argv.slice(2);
assert.ok(repo&&process.argv.length===4&&['--write','--check'].includes(mode));
const local=path=>new URL('../'+path,import.meta.url);
const {revision,projects}=JSON.parse(readFileSync(local('docs/vroom/upstream.json')));
assert.equal(revision,'24110871cb139a4a4cfb77fcec32cc6ceb147708');
const git=(...args)=>execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'},maxBuffer:16*1024*1024,
});
for (const name of ['packages/chord','packages/durable'])
  assert.equal(git('rev-parse','--verify',revision+':'+name).trim(),projects[name].tree);
const blob=file=>git('cat-file','blob',revision+':'+file);
const ts=file=>blob('packages/'+file+'.ts');
const js=stripTypeScriptTypes;
function section(source,start,stop) {
  const i=source.indexOf(start),j=stop?source.indexOf(stop,i):source.length;
  assert.ok(i>=0&&j>i,'Missing section '+start);
  return source.slice(i,j);
}

const workerd=JSON.parse(blob('package-lock.json')).packages['node_modules/@cloudflare/workerd-linux-64'];
assert.equal(workerd.version,'1.20261208.1');
const compatibility=JSON.parse(blob('packages/durable/test-workers/wrangler.jsonc'));
const test=ts('durable/test-workers/storage.test');
const driver=section(ts('chord/test/sqlite/cloudflare.test'),'describe("Durable Object SQLite driver"','describe("the outcome');
const shared=ts('durable/src/testing/storage-conformance');
const cases=[...shared.matchAll(/createCase\(\s*options,\s*"([^"]+)"/g)].map(m=>m[1]);
const titles=src=>[...src.matchAll(/\bit\("([^"]+)"/g)].map(m=>m[1]);
assert.deepEqual([cases.length,titles(test).length,titles(driver).length],[32,2,9]);
const manifest={revision,compatibilityDate:compatibility.compatibility_date,
  linuxX64:{version:workerd.version,integrity:workerd.integrity},
  durable:cases,workers:titles(test),chord:titles(driver)};
const fixture=local('cmd/vroom_cloudflare/pi.json');
if (mode==='--write') writeFileSync(fixture,JSON.stringify(manifest,null,2)+'\n');
else assert.deepEqual(JSON.parse(readFileSync(fixture)),manifest);
console.log('Matched 32 Durable cases, two Worker cases and nine Chord driver cases at',revision);
const runtime=process.env.HASHISH_WORKERD,output=process.env.HASHISH_WORKER_DIR;
if (!runtime&&!output) {
  console.log('Source check only. Set HASHISH_WORKERD and HASHISH_WORKER_DIR to run the local Worker.');
  process.exit(0);
}
assert.ok(runtime&&output,'Supply both the workerd binary and V Worker output directory');
const version=execFileSync(runtime,['--version'],{encoding:'utf8'}).trim();
assert.equal(version,'workerd 2026-12-08');
const modules=new Map();
const label=file=>file.replaceAll('/','-')+'.mjs';
const files=[
  'durable/src/ids','durable/src/errors','durable/src/storage/scan','durable/src/types',
  'durable/src/testing/storage-conformance','durable/src/testing/commit-writes','durable/src/testing/assertions',
  ...['cloudflare','commit','migrations','rows','schema','statements','storage'].map(name=>'durable/src/storage/sqlite/'+name),
  ...['cloudflare','database','index','migrations','schema'].map(name=>'chord/src/sqlite/'+name),
  ...['index','diff','pending','tracker','apply-immutable-trusted'].map(name=>'chord/src/delta/'+name),
  'chord/src/json',
];
const aliases=new Map([
  ['@earendil-works/chord/sqlite','chord/src/sqlite/index'],
  ['@earendil-works/chord/sqlite/cloudflare','chord/src/sqlite/cloudflare'],
  ['@earendil-works/chord/delta','chord/src/delta/index'],
  ['@earendil-works/chord/context','context'],
]);
modules.set('context.mjs','export const BACKGROUND_CONTEXT=Object.freeze({});');
for (const file of files) {
  const source=js(ts(file)).replace(/(from\s+["'])([^"']+)(["'])/g,(_,before,spec,after)=>{
    const target=aliases.get(spec)??posix.join(posix.dirname(file),spec).replace(/\.ts$/,'');
    assert.ok(files.includes(target)||target==='context','Unexpected Worker dependency '+file+' → '+spec);
    return before+'./'+label(target)+after;
  });
  assert.doesNotMatch(source,/\bimport\s*[(.'"]/);
  modules.set(label(file),source);
}

// Keep the test bodies intact. Pass the Vitest assertion subset and actual
// object state to the worker tests. Only the reopen factory changes engines.
const runner=section(ts('durable/src/testing/runner'),'export function registerStorageConformance',
  '/** Registers the runner-independent `ExecutionEnv`');
const changes=ts('chord/test/sqlite/helpers');
const reopen=section(ts('durable/test/indexeddb-storage.test'),'class ReopeningStorage','async function withStorage');
modules.set('pinned.mjs',js(`
import {applySqliteMigrationsForSchema,createSqliteMigrations} from './durable-src-storage-sqlite-migrations.mjs';
import {createSqliteSchema} from './durable-src-storage-sqlite-schema.mjs';
import {createStorageConformance} from './durable-src-testing-storage-conformance.mjs';
import {createExpectAssertions} from './durable-src-testing-assertions.mjs';
import {idFromNumber} from './durable-src-ids.mjs';
import {BACKGROUND_CONTEXT as context} from './context.mjs';
${runner}
${section(changes,'export async function runChanges','/** What `runChanges`')}
${changes.match(/^export const RUN_CHANGES = .+;$/m)[0]}
export function reopening(IndexedDbStorage,current,name) {
  ${reopen}
  return new ReopeningStorage(current,name,{});
}
export function register({env,runInDurableObject,openDurableObjectSqliteStorage,
    DurableObjectSqliteDatabase,durableObjectStorage,DatabaseSync,describe,expect,it}) {
  ${section(test,'const fresh =')}
  ${driver}
}
`));
modules.set('storage.mjs',readFileSync(join(output,'storage.mjs')));
modules.set('storage.wasm',readFileSync(join(output,'storage.wasm')));
modules.set('storage-harness.mjs',readFileSync(local('test/integration/storage-harness.mjs')));
const worker=readFileSync(local('test/integration/cloudflare.test.mjs'),'utf8');
const dir=mkdtempSync(join(tmpdir(),'vroom-worker-'));
try {
  mkdirSync(join(dir,'state'));
  for (const [name,code] of modules) writeFileSync(join(dir,name),code);
  const defs=['worker.mjs',...modules.keys()].map(name=>
    `(name="${name}", ${name.endsWith('.wasm')?'wasm':'esModule'}=embed "${name}")`);
  writeFileSync(join(dir,'suite.capnp'),`using Workerd = import "/workerd/workerd.capnp";
    const test :Workerd.Config = (services=[
      (name="suite",worker=(compatibilityDate="${manifest.compatibilityDate}",
        modules=[${defs.join(',\n')}],
        bindings=[(name="SESSIONS",durableObjectNamespace="Session")],
        durableObjectNamespaces=[(className="Session",uniqueKey="${'1'.repeat(64)}",enableSql=true)],
        durableObjectStorage=(localDisk="data"))),
      (name="data",disk=(path="state",writable=true))]);`);
  for (const phase of ['initial','restart']) {
    writeFileSync(join(dir,'worker.mjs'),worker.replace("'@PHASE@'",JSON.stringify(phase)));
    const start=performance.now();
    execFileSync(resolve(runtime),['test','suite.capnp'],{cwd:dir,env:{PWD:dir},stdio:'inherit',timeout:120000});
    console.log(version,phase,'passed in',Math.ceil(performance.now()-start),'ms including startup');
  }
} finally {rmSync(dir,{recursive:true,force:true});}
