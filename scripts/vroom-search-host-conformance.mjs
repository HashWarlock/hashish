// Execute pinned search decisions with local transcript and grant adapters.
// All data stays in a disposable directory. No npm install or remote calls.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {mkdtempSync, readFileSync, rmSync, writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {pinnedDatabase} from './vroom-search-database.mjs';

const [repo, mode] = process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length !== 4) {
  throw Error('Usage: node scripts/vroom-search-host-conformance.mjs <pi-repository> --check|--write');
}
const {revision} = JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[a-f0-9]{40}$/);
const source = path => stripTypeScriptTypes(execFileSync('git',[
  '--no-replace-objects','-C',repo,'cat-file','blob',revision+':'+path
],{encoding:'utf8'}),{mode:'strip'});
const url = js => 'data:text/javascript;base64,'+Buffer.from(js).toString('base64');
const base = 'apps/roam/plugins/search/';
const SearchDatabase = await pinnedDatabase(source,url);
const worker = source(base+'worker.ts');
const server = source(base+'server.ts');
const grants = source(base+'session-search.ts');
const harness = source('apps/roam/plugins/harness/contract.ts');
const ids = source('apps/roam/src/api/v1/shared/ids.ts');
function extract(raw,start,end='\n}') {
  const from = raw.indexOf(start);
  const to = raw.indexOf(end,from);
  assert.ok(from >= 0 && to > from,start);
  return raw.slice(from,to+(end==='\n}'?2:0));
}
const {workerOnly,searchable,catchUp,search} = await import(url([
  'const INPUT_ENTRY="pi.harness.input", NO_MENTIONS=[], conversationKey=String;',
  'const constant=x=>x, allow=x=>x, deny=()=>null;',
  extract(ids,'function epochOf('),
  ...['saidParts','inputChat','inputMentions'].map(name=>extract(harness,'function '+name)),
  extract(server,'function workerOnly('),
  extract(worker,'const READ_SIZE','async function catchUp('),
  ...['catchUp','indexPage'].map(name=>extract(worker,'async function '+name+'(')),
  extract(worker,'function searchable('),
  extract(grants,'const ACCESS_BATCH','async function mayReadLive('),
  'const mayReadLive=(person,id,ctx)=>ctx.may(id);',
  extract(grants,'async function places('),
  'const searchPlace=(person,id,ctx)=>ctx.place(id);',
  'export {workerOnly,searchable,catchUp,search};'
].join('\n')));
const session = 'aaaaaaaa-abcd-4abc-8abc-0123456789ab';
const other = 'bbbbbbbb-abcd-4abc-8abc-0123456789ab';
const admission = ['worker','person','guest'].map(kind => ({
  kind,allowed:workerOnly({session:other},{kind,session})?.session===session,
}));
const text = text=>({type:'text',text});
function entry(id,kind,role,content,data) {
  return {id,kind,data,model:[{role,content,timestamp:100+id+0.5}]};
}
const entries = [
  entry(2,'pi.user','user','Invoice review'),
  entry(4,'pi.assistant','assistant',[text('Invoice approved'),{type:'thinking',thinking:'private'},text('Ship')]),
  entry(5,'pi.user','assistant','wrong role'),
  entry(6,'pi.tool','toolResult','secret output'),
  entry(7,'pi.harness.input','user',[text('sender'),text('digest'),text('Invoice paid'),text('expansion')],{chat:{messages:1},mentions:[{blocks:1}]}),
  entry(8,'pi.harness.input','user',[text('sender'),text('Receipt')],{}),
  entry(10,'pi.assistant','assistant',' \n\ufeff'),
  entry(11,'pi.user','user',[{type:'image',data:'hidden'}]),
  {id:13,kind:'pi.control'},
];
const projected = entries.map(row=>({row,message:searchable(row)??null}));
const folder = mkdtempSync(join(tmpdir(),'vroom-history-'));
const file = join(folder,'search.sqlite');
const conversation = '1';
const key = {session,conversation};
const boundaries = [],pages = [],ranges = [],traces = [];
let db;
try {
  assert.throws(()=>new SearchDatabase(file,'running'));
  db = new SearchDatabase(file,'startup');
  const bookmark = () => db.bookmark(session,conversation);
  const feed = {
    bookmark,
    index(batch) {
      ranges.push({after:batch.after,through:batch.through,entries:batch.messages.map(m=>m.entry)});
      return db.index({session,...batch});
    },
    trim(args) {return db.trim({session,...args});},
  };
  const transcript = rows=>({conversation:()=>({entries:({minEntryId,maxEntryId},size)=>({
    items:minEntryId===undefined ? rows.slice(-1) :
      rows.filter(row=>row.id>=minEntryId && row.id<=maxEntryId).slice(0,size),
  })})});
  function page(label) {
    const {hits,more,indexedThrough} = db.history({...key,query:'invo*',limit:2});
    pages.push({label,indexedThrough,entries:hits.map(row=>row.entry),more});
  }
  const start = bookmark();
  await catchUp(feed,transcript(entries.slice(0,3)),{id:1},{});
  page('first');
  const batch = (held,after,through,messages=[])=>db.index({...key,generation:held.generation,after,through,messages});
  boundaries.push(batch(start,0,5,[searchable(entries[0])]).through);
  boundaries.push(batch(start,7,9).through);
  const held = bookmark();
  await catchUp(feed,transcript(entries),{id:1},{});
  page('catch up');
  assert.throws(()=>batch(start,13,14,[searchable(entries[0])]));
  assert.equal(feed.trim({...key,bookmark:held,through:2}),null);
  const before = bookmark();
  db.close();
  db = new SearchDatabase(file,'running');
  assert.notEqual(before.generation,bookmark().generation);
  assert.equal(batch(before,13,15),null);
  page('reload');
  const stale = bookmark();
  await catchUp(feed,transcript(entries.slice(0,2)),{id:1},{});
  assert.equal(batch(stale,4,16),null);
  page('trim');
  await catchUp(feed,transcript(entries),{id:1},{});
  page('regrow');
  const second = db.bookmark(other,conversation);
  db.index({session:other,conversation,generation:second.generation,after:0,through:2,messages:[searchable(entries[0])]});
  for (const rule of ['allow','deny','revoke']) {
    const log = [];
    const result = await search({
      matchingSessions:({query})=>db.matchingSessions(query),
      visibleMatches:args=>db.visibleMatches(args),
    },'person',{query:'invoice',limit:1},{
      may:id=>rule!=='deny'||id!==session,
      place:id=>{log.push(id);return rule==='revoke'&&id===session?null:{title:id};},
    });
    assert.equal(result[0].session,rule==='allow'?session:other);
    traces.push({rule,log,session:result[0].session,entry:result[0].entry});
  }
  const pending = bookmark();
  db.remove(session);
  assert.equal(batch(pending,13,15),null);
  db.close();
  db = new SearchDatabase(file,'running');
  assert.equal(bookmark(),null);
  page('removed');
  const fixture = new URL('../hashish/internal/roomsearch/testdata/pi-search-host.json',import.meta.url);
  const data = JSON.stringify({revision,session,other,admission,projected,ranges,boundaries,pages,traces},null,2)+'\n';
  if (mode==='--write') writeFileSync(fixture,data);
  else assert.equal(readFileSync(fixture,'utf8'),data);
  console.log('Pi search host',projected.length,'entries,',pages.length,'pages,',traces.length,'grant traces');
} finally {
  db?.close();
  rmSync(folder,{recursive:true,force:true});
}
