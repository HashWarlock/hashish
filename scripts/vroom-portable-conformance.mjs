// Node 24. Run the pinned Durable JSONL writer, recovery and scans against
// a memory-backed filesystem. No live rooms or provider connections.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { readFileSync, writeFileSync } from 'node:fs';
import { registerHooks, stripTypeScriptTypes } from 'node:module';

const [repo, mode] = process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length !== 4)
  throw Error('Usage: node scripts/vroom-portable-conformance.mjs <pi-repository> --check|--write');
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
const {JsonlStorage}=await import('pin:/durable/src/storage/jsonl/storage.ts').finally(()=>hooks.deregister());
const ok=value=>({ok:true,value});
function filesystem(bytes=Buffer.alloc(0)) {
  const main='/fixture/main.jsonl';
  return {
    absolutePath:path=>ok(path), joinPath:parts=>ok(parts.join('/')),
    createDir:()=>ok(), listDir:()=>ok([]),
    readBinaryFile(path) { assert.equal(path,main); return ok(new Uint8Array(bytes)); },
    appendFile(path,text) {
      assert.equal(path,main);
      bytes=Buffer.concat([bytes,Buffer.from(text)]);
      return ok();
    },
    fileInfo(path) { assert.equal(path,main); return ok({size:bytes.length}); },
    snapshot:()=>bytes,
  };
}
const entry=(id,kind,data)=>({type:'entry',value:{id,conversationId:1,kind,data}});
function batches(messages) {
  const hash=createHash('sha256');
  for (const {role,text} of messages) hash.update(role+' '+Buffer.byteLength(text)+'\n'+text);
  const metadata={version:1,messages:messages.length,digest:'sha256:'+hash.digest('hex')};
  return [
    [{type:'conversation',value:{id:1}},entry(2,'vroom.transcript',metadata)],
    ...messages.map((message,index)=>[entry(index+3,'vroom.message',message)]),
  ];
}
async function write(writes) {
  const fs=filesystem();
  const storage=await JsonlStorage.open('/fixture',fs,{});
  const receipts=[];
  const result=await storage.commit(writes,(index,seq)=>receipts.push([index,seq]),{});
  if (result.kind==='refused') throw result.refused;
  assert.equal(result.stored,writes.length);
  assert.deepEqual(receipts,writes.map((_,i)=>[i,i+1]));
  await storage.close({});
  return fs.snapshot();
}
async function recover(bytes) {
  const fs=filesystem(bytes);
  const storage=await JsonlStorage.open('/fixture',fs,{},{readOnly:true});
  const entries=[];
  let cursor;
  do {
    const page=await storage.scanEntries({conversationId:1,order:'ascending'},37,cursor,{});
    entries.push(...page.items);
    cursor=page.next;
  } while(cursor);
  await storage.close({});
  assert.equal(fs.snapshot(),bytes);
  return entries;
}
const user=text=>({role:'user',text});
const assistant=text=>({role:'assistant',text});
const cases=[];
for (const messages of [
  [], [user('First decision')],
  [user('Map 🧭\r\ncafé\t東京'),assistant('Review "scope" \\ folder\nΔ'),user('{"status":"open"}')],
  Array.from({length:103},(_,i)=>(i%2?assistant:user)('Stage '+(i+1))),
]) {
  const writes=batches(messages);
  const bytes=await write(writes);
  const lengths=new Set([bytes.length]);
  const header=bytes.indexOf(10)+1;
  if (messages.length) {
    lengths.add(header);
    lengths.add(header+1);
    lengths.add(bytes.length-1);
    lengths.add(bytes.lastIndexOf(10,bytes.length-2)+1);
    if (bytes.includes('🧭')) lengths.add(bytes.indexOf('🧭')+2);
    if (messages.length>100) lengths.add(bytes.indexOf('"Stage 101"')+3);
  }
  const cuts=[];
  for (const length of lengths) {
    const prefix=bytes.subarray(0,length);
    const entries=await recover(prefix);
    const completeBytes=prefix.lastIndexOf(10)+1;
    const records=prefix.subarray(0,completeBytes).toString().split('\n').length-1;
    assert.equal(entries.length,records);
    for (const [index,row] of entries.entries()) {
      const {id,conversationId,kind,data}=row;
      assert.deepEqual({id,conversationId,kind,data},writes[index].at(-1).value);
    }
    cuts.push({length,completeBytes,entries:entries.length-1});
  }
  await assert.rejects(recover(Buffer.concat([bytes,Buffer.from('{\n')])),/json/i);
  cases.push({messages,jsonl:bytes.toString(),cuts});
}
const fixture=new URL('../hashish/internal/durable/testdata/pi-portable.json',import.meta.url);
const expected=JSON.stringify({revision,cases},null,2)+'\n';
if (mode==='--write') writeFileSync(fixture,expected);
else assert.equal(readFileSync(fixture,'utf8'),expected);
console.log('Pi JsonlStorage',cases.length,'transcripts,',cases.flatMap(c=>c.cuts).length,
  'full or partial scans,',cases.length,'corrupt records rejected');
