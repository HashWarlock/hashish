// Node 24, a trusted local checkout of the pinned Pi revision, no Pi installation.
// The CI reference job runs the original storage tests in a disposable browser.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo,mode]=process.argv.slice(2);
assert.ok(repo && process.argv.length===4 && ['--write','--check'].includes(mode));
const {revision,projects}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.equal(revision,'24110871cb139a4a4cfb77fcec32cc6ceb147708');
const git=(...args)=>execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'},
});
for (const name of ['packages/chord','packages/durable']) {
  assert.equal(git('rev-parse','--verify',revision+':'+name).trim(),projects[name].tree);
}
const ts=file=>git('cat-file','blob',revision+':packages/'+file+'.ts');
const data=ts('durable/src/storage/indexeddb');
const start=data.indexOf('const DATABASE_VERSION');
const stop=data.indexOf('export class IndexedDbStorage');
assert.ok(start>0 && stop>start);
const js=source=>stripTypeScriptTypes(source).replace(/^export\s+/gm,'');
const schema=await import('data:text/javascript;base64,'+Buffer.from(js(data.slice(start,stop))+
  '\nexport {DATABASE_VERSION, createSchema};').toString('base64'));
const shape={version:schema.DATABASE_VERSION,stores:{}};
schema.createSchema({createObjectStore(name,{keyPath}) {
  const indexes={};
  shape.stores[name]={keyPath,indexes};
  return {createIndex:(key,columns)=>{indexes[key]=columns;},add:row=>{shape.initial=row;}};
}});
assert.equal(Object.keys(shape.stores).length,8);
const count=Object.values(shape.stores).reduce((n,t)=>n+Object.keys(t.indexes).length,0);
assert.equal(count,16);
const target=new URL('../cmd/vroom_indexeddb/schema.json',import.meta.url);
const text=JSON.stringify(shape,null,2)+'\n';
if (mode==='--write') writeFileSync(target,text);
else assert.equal(readFileSync(target,'utf8').replaceAll('\r\n','\n'),text);
console.log('Matched IndexedDB version',shape.version,'with 8 stores and',count,'indexes');

// Keep the pinned test functions and state transitions intact. Supply only
// the context, browser factory and assertion bindings in the browser test.
function after(file,marker) {
  const src=ts('durable/'+file);
  assert.ok(src.includes(marker),marker);
  return src.slice(src.indexOf(marker));
}
const root=ts('durable/src/types').match(/export const ROOT_CONVERSATION_ID = .+;/)[0];
const shared='const BACKGROUND_CONTEXT={};\n'+js(
  after('src/ids','export function idFromNumber')+'\n'+root+'\n'+
  after('src/testing/commit-writes','export async function commitWrites'));
const delta=ts('chord/src/delta/index');
const storage=js(after('src/errors','export class StorageRequestError')+'\n'+
  after('src/storage/scan','export type ScanStart')+'\n'+
  delta.match(/^const isObj = .+;$/m)[0]+'\n'+
  delta.slice(delta.indexOf('export const RESERVED_SEGMENTS'))+'\n'+data.slice(start));
const cases=js(after('src/testing/storage-conformance','const context = BACKGROUND_CONTEXT'));
const test=after('test/indexeddb-storage.test','const context = BACKGROUND_CONTEXT');
const extras=js(test.slice(test.indexOf('function pendingTask')));
const reopen=js(test.slice(test.indexOf('class ReopeningStorage'),test.indexOf('async function withStorage')));
for (const script of [shared,storage,cases,extras,reopen]) assert.doesNotMatch(script,/\bimport\s*[(.'"]|^\s*import\s/m);
if (process.env.HASHISH_INDEXEDDB_BROWSER==='1') {
  const {compareStorage}=await import('../test/integration/indexeddb-reference.mjs');
  await compareStorage({shared,storage,cases,extras,reopen});
}
