// Node 24. Resolve only the pinned Pi sources below.
// Fixtures use synthetic records. Only the SQLite suite needs Node filesystem and database modules.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { registerHooks, stripTypeScriptTypes } from 'node:module';

export async function reference(repo,{memorySuite=false,sqliteSuite=false}={}) {
  const { revision } = JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
  assert.match(revision,/^[0-9a-f]{40}$/);
  const sources=new Map();
  for (const file of [
    'durable/src/storage/jsonl/storage','durable/src/errors','durable/src/ids',
    'durable/src/storage/memory','durable/src/storage/scan','chord/src/json',
    ...['index','diff','pending','tracker','apply-immutable-trusted'].map(name=>'chord/src/delta/'+name),
    ...(sqliteSuite ? [
      ...['commit','migrations','node','rows','schema','statements','storage'].map(n=>'durable/src/storage/sqlite/'+n),
      ...['database','index','migrations','node','schema'].map(n=>'chord/src/sqlite/'+n),
    ] : []),
    ...(memorySuite ? [
      'durable/src/testing/storage-conformance','durable/src/testing/commit-writes','durable/src/types',
      'chord/src/context/index','telemetry/src/index','telemetry/src/metrics','telemetry/src/noop','telemetry/src/memory',
    ] : []),
  ]) sources.set('pin:/'+file+'.ts',execFileSync('git',['--no-replace-objects','-C',repo,
    'cat-file','blob',revision+':packages/'+file+'.ts'],{encoding:'utf8'}));
  const native=new Set(sqliteSuite?['node:fs/promises','node:path','node:sqlite']:[]);
  const hooks=registerHooks({
    resolve(specifier,{parentURL}) {
      if (native.has(specifier)) return {url:specifier,shortCircuit:true};
      const url=specifier==='@earendil-works/chord/sqlite'?'pin:/chord/src/sqlite/index.ts':
        specifier==='@earendil-works/chord/sqlite/node'?'pin:/chord/src/sqlite/node.ts':
        specifier==='@earendil-works/chord/delta'?'pin:/chord/src/delta/index.ts':
        specifier==='@earendil-works/chord/context'?'pin:/chord/src/context/index.ts':
        specifier==='@earendil-works/pi-telemetry'?'pin:/telemetry/src/index.ts':
        new URL(specifier,parentURL).href;
      assert.ok(sources.has(url),'Unexpected oracle dependency '+url);
      return {url,shortCircuit:true};
    },
    load(url,context,next) {
      if (native.has(url)) return next(url,context);
      return {format:'module',source:stripTypeScriptTypes(sources.get(url)),shortCircuit:true};
    },
  });
  try {
    const {JsonlStorage,JsonlCorruptionError,JsonlStorageReadOnlyError}=
      await import('pin:/durable/src/storage/jsonl/storage.ts');
    const {StorageRequestError}=await import('pin:/durable/src/errors.ts');
    const {MemoryStorage}=await import('pin:/durable/src/storage/memory.ts');
    const suite=memorySuite ? await import('pin:/durable/src/testing/storage-conformance.ts') : undefined;
    const sqlite=sqliteSuite ? {
      ...await import('pin:/durable/src/storage/sqlite/node.ts'),
      ...await import('pin:/durable/src/storage/sqlite/migrations.ts'),
      ...await import('pin:/durable/src/storage/sqlite/schema.ts'),
    } : undefined;
    return {
      revision,sqlite,JsonlStorage,JsonlCorruptionError,JsonlStorageReadOnlyError,StorageRequestError,
      MemoryStorage,createStorageConformance:suite?.createStorageConformance,
      commit:(...batches)=>commit(JsonlStorage,...batches),
    };
  } finally {
    hooks.deregister();
  }
}

export const dir='/fixture';
const ok=value=>({ok:true,value});
const missing={ok:false,error:{code:'not_found',message:'No such fixture file'}};
export function filesystem(files={},cutBytes={},readOnly=false) {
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
async function commit(JsonlStorage,...batches) {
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
