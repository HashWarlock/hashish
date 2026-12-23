// Node 24. Run Roam's query validator and entriesOf over Durable's real
// MemoryStorage. Only committed, text-only pi.user entries are compared.
// No network calls, installed packages or changes to the upstream checkout.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { registerHooks, stripTypeScriptTypes } from 'node:module';

const [repo, mode] = process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length !== 4)
  throw Error('Usage: node scripts/vroom-page-conformance.mjs <pi-repository> --check|--write');
const { revision } = JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[0-9a-f]{40}$/);
function blob(path) {
  return execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',
    revision+':'+path+'.ts'],{encoding:'utf8'});
}
function excerpt(source, marker, end='\n}') {
  const start=source.indexOf(marker);
  const last=source.indexOf(end,start);
  assert.ok(start>=0 && last>start,'Missing pinned source for '+marker);
  return source.slice(start,last+end.length);
}
const plugin = path=>blob('apps/roam/plugins/'+path);
const harness = path=>blob('packages/durable/src/harness/'+path);
const contract=plugin('sessions/contract'), images=plugin('sessions/image-references');
const mentions=plugin('harness/contract');
// Only the read queue and the harness plugin namespace need a host stand-in.
// Entry query construction, projection, pagination and reversal are upstream.
const oracle=[
  'import { int, obj, opt, oneOf } from "./chord/src/contracts/schema.ts";',
  'import { compile } from "./schema/src/index.ts";',
  'export { UserEntry } from "./durable/src/entries.ts";',
  'export { MemoryStorage } from "./durable/src/storage/memory.ts";',
  'export { commitWrites } from "./durable/src/testing/commit-writes.ts";',
  excerpt(contract,'export const EntriesQuery =','\n});'),
  'export const validator=compile(EntriesQuery);',
  'const harnessPlugin={id: name=>"pi.harness."+name};',
  excerpt(mentions,'export const INPUT_ENTRY =',';'),
  excerpt(mentions,'const NO_MENTIONS:',';'),
  excerpt(mentions,'export function inputMentions('),
  excerpt(images,'function expansions('),
  excerpt(images,'function hasImage('),
  excerpt(images,'export function shownEntry('),
  excerpt(harness('util'),'export function conversationEntries('),
  'export class Conversation { #host; constructor(id,storage){this.id=id;this.#host={harness:{readOnLine:read=>read(storage)}};}',
  excerpt(harness('harness'),'\n\tentries(\n','\n\t}'),
  '}',
  excerpt(plugin('sessions/agent-conversation'),'async function entriesOf('),
  'export { entriesOf };',
].join('\n');
const sources=new Map([['pin:/oracle.ts',oracle]]);
for (const file of [
  'durable/src/errors','durable/src/ids','durable/src/entries','durable/src/testing/commit-writes',
  'durable/src/storage/memory','durable/src/storage/scan','chord/src/contracts/schema','chord/src/json',
  ...['index','diff','pending','tracker','apply-immutable-trusted'].map(name=>'chord/src/delta/'+name),
  ...['index','builders','validator','checks','resolver','shared','annotations','coerce','compiler','explain']
    .map(name=>'schema/src/'+name),
]) sources.set('pin:/'+file+'.ts',blob('packages/'+file));
const aliases=new Map([
  ['@earendil-works/pi-schema','pin:/schema/src/index.ts'],
  ['@earendil-works/chord/delta','pin:/chord/src/delta/index.ts'],
]);
const hooks=registerHooks({
  resolve(specifier,{parentURL}) {
    const url=aliases.get(specifier)??new URL(specifier,parentURL).href;
    assert.ok(sources.has(url),'Unexpected oracle dependency '+url);
    return {url,shortCircuit:true};
  },
  load(url) {
    return {format:'module',source:stripTypeScriptTypes(sources.get(url)),shortCircuit:true};
  },
});
const pi=await import('pin:/oracle.ts').finally(()=>hooks.deregister());

const rooms=[
  {name:'root',count:7},
  {name:'child',parent:'root',at:4,count:4},
  {name:'leaf',parent:'child',at:2,count:3},
  {name:'empty',count:0},
  {name:'long',count:101},
];
const storage=new pi.MemoryStorage(), ctx={};
const conversations=new Map(), local=new Map(), origins=new Map();
for (const {name,parent,at,count} of rooms) {
  const id=name==='root' ? 1 : await storage.mintId();
  const value={id};
  if (parent) value.parent={conversationId:conversations.get(parent).id,at:local.get(parent)[at-1]};
  await pi.commitWrites(storage,[{type:'conversation',value}],ctx);
  conversations.set(name,new pi.Conversation(id,storage));
  const ids=[];
  for (let revision=1;revision<=count;revision++) {
    const entry=await storage.mintId();
    ids.push(entry);
    origins.set(entry,{source:name,revision});
    const model=[{role:'user',content:name+' '+revision+' 🚦',timestamp:entry}];
    await pi.commitWrites(storage,[{type:'entry',value:{id:entry,conversationId:id,kind:pi.UserEntry.kind,model}}],ctx);
  }
  local.set(name,ids);
}

// Durable's global IDs are sparse across forks. Map each room's visible
// history to dense one-based ordinals for Vroom. Keep the source room and
// local ordinal so an incorrect fork prefix cannot pass on page length alone.
// No artificial create/fork entries are inserted into Pi's transcript.
const cases=[];
async function compare(room,queries) {
  const conversation=conversations.get(room);
  const history=await conversation.entries({order:'ascending'},200,undefined,ctx);
  assert.equal(history.next,undefined);
  const ids=history.items.map(entry=>entry.id);
  const nativeId=ordinal=>ids[ordinal-1]??((ids.at(-1)??0)+ordinal-ids.length);
  for (const query of queries) {
    assert.ok(pi.validator.check(query),JSON.stringify(query));
    const input={...query};
    for (const key of ['minEntry','maxEntry']) if (key in input) input[key]=nativeId(input[key]);
    assert.ok(pi.validator.check(input));
    const page=await pi.entriesOf(conversation,input,ctx);
    const items=page.items.map(entry=>{
      assert.ok(pi.UserEntry.is(entry));
      const id=ids.indexOf(entry.id)+1;
      assert.ok(id>0);
      const origin=origins.get(entry.id);
      assert.equal(entry.model[0].content,origin.source+' '+origin.revision+' 🚦');
      return {id,...origin};
    });
    assert.ok(items.length<=query.limit);
    assert.ok(items.every(({id},i)=>!i || items[i-1].id<id));
    cases.push({room,query,items,more:page.more});
  }
}
const asc='ascending', desc='descending';
await compare('empty',[{limit:1},{order:asc,limit:100}]);
await compare('root',[
  {limit:1},{limit:3},{limit:7},{limit:8},{order:desc,limit:3},{order:asc,limit:3},
  {limit:3,maxEntry:4},{limit:3,maxEntry:1},{limit:3,minEntry:4,order:asc},
  {limit:3,minEntry:7,order:asc},{limit:1,minEntry:4,maxEntry:4},
  {limit:2,minEntry:3,maxEntry:5},{limit:2,minEntry:3,maxEntry:5,order:asc},
  {limit:3,minEntry:3,maxEntry:5},{limit:3,minEntry:8},{limit:3,minEntry:5,maxEntry:2},
]);
await compare('child',[
  {limit:5},{limit:5,order:asc},{limit:2,maxEntry:4},{limit:2,minEntry:5,order:asc},
  {limit:4,minEntry:3,maxEntry:6},{limit:100},
]);
await compare('leaf',[
  {limit:100},{limit:4},{limit:4,maxEntry:5},{limit:4,maxEntry:1},
  {limit:4,order:asc},{limit:4,order:asc,minEntry:5},{limit:4,order:asc,minEntry:9},
  {limit:2,minEntry:4,maxEntry:7},{limit:2,minEntry:4,maxEntry:7,order:asc},
  {limit:4,minEntry:4,maxEntry:7},{limit:3,minEntry:10},
]);
await compare('long',[
  {limit:100},{limit:100,order:asc},{limit:100,maxEntry:100},{limit:100,minEntry:101},
]);
const invalid=[
  {},{limit:0},{limit:-1},{limit:101},{limit:1.5},{limit:'1'},{limit:true},{limit:null},
  {limit:1,minEntry:0},{limit:1,maxEntry:0},{limit:1,minEntry:1.5},{limit:1,maxEntry:'5'},
  {limit:1,order:'newest'},{limit:1,order:null},{limit:1,extra:true},
];
for (const query of invalid) assert.equal(pi.validator.check(query),false,JSON.stringify(query));
const path=new URL('../hashish/internal/durable/testdata/pi-page.json',import.meta.url);
const content=JSON.stringify({revision,kind:pi.UserEntry.kind,rooms,cases,invalid},null,2)+'\n';
if (mode==='--write') writeFileSync(path,content);
else assert.equal(readFileSync(path,'utf8'),content,'Roam transcript pages changed');
console.log('Roam transcript:',cases.length,'pages and',invalid.length,'invalid queries',mode);
