// Node 24. Execute the pinned transcript implementation against controlled
// watch windows and a paged loader, including loads that complete out of order.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { readFileSync, writeFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';

const [repo, mode] = process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length !== 4)
  throw Error('Usage: node scripts/vroom-transcript-view-conformance.mjs <pi-repository> --check|--write');
const {revision,projects} = JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json', import.meta.url)));
assert.match(revision,/^[0-9a-f]{40}$/);
const git = (...args) => execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'},
});
assert.equal(git('cat-file','-t',revision).trim(),'commit');
const root = revision+':packages/durable';
assert.equal(git('rev-parse','--verify',root).trim(),projects['packages/durable'].tree);
function source(name) {
  return stripTypeScriptTypes(git('cat-file','blob',root+'/src/'+name+'.ts'),{mode:'strip'});
}
const ids = source('ids');
const transcript = source('harness/transcript');
const imported = 'import { idFromNumber } from "../ids.ts";';
assert.ok(transcript.includes(imported));
const js = ids + '\n' + transcript.replace(imported, '');
assert.doesNotMatch(js,/\bimport\s*[(.'"]|^\s*import\s/m);
const { ConversationTranscript } = await import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));

const context = {};
const conversation = {id:1};
const records = ids => ids.map(id=>({id,conversationId:1,kind:'note'}));
const docs = new Map([0,1,2].map(edition=>[edition,{edition}]));
const shape = view => view.items.map(row=>row.kind==='entry'?row.entry.id:
    row.kind==='gap'?'g'+row.after+'-'+row.upTo:'e').join(',');
const windowOf = ({before,ids,edition}) => ({
  conversation, docs:docs.get(edition), before:before||undefined, entries:records(ids),
});
const gap = (after,upTo) => ({kind:'gap',after,upTo});

for (const pageSize of [0,-1,0.5,Infinity,Number.MAX_SAFE_INTEGER+1])
  assert.throws(()=>new ConversationTranscript(()=>{}, {pageSize}),RangeError);
const cold = new ConversationTranscript(()=>{throw Error('unexpected load')});
assert.equal(cold.newest,undefined);
assert.equal(cold.resume,undefined);
await assert.rejects(cold.loadEarlier(context),/merge a view first/);
await assert.rejects(cold.fillGap(gap(1,3),context),/merge a view first/);

const window = (before,...ids) => ({action:'merge',before,ids,edition:0});
const earlier = {action:'earlier'};
const fill = (after,up_to) => ({action:'fill',after,up_to});
const page = (token,more,...ids) => ({action:'page',token,ids,more});
const fail = token => ({action:'fail',token});
const series = [];
async function trace(name, size, commands) {
  let serial = 0, view, version = 0, last;
  const pending = new Map(), steps = [];
  const t = new ConversationTranscript((q,limit,ctx)=>{
    assert.equal(ctx,context);
    assert.equal(limit,size??50);
    const query = {token:++serial,start:true,ascending:q.order==='ascending',
      min_entry_id:q.minEntryId??0,max_entry_id:q.maxEntryId,limit};
    const gate = Promise.withResolvers();
    pending.set(serial,{query,gate});
    return gate.promise;
  },size?{pageSize:size}:{});
  for (const command of commands) {
    const {action,after,up_to,token,more,ids} = command;
    let query;
    if(action==='merge') {
      view = t.merge(windowOf(command));
    } else if(action==='earlier'||action==='fill') {
      const n = serial;
      const p = action==='earlier'?t.loadEarlier(context):t.fillGap(gap(after,up_to),context);
      await Promise.resolve(); // Pi defers loader invocation for shared reads.
      if(serial!==n) {
        const call = pending.get(serial);
        call.promise=p;
        query=call.query;
      } else {
        const call = [...pending.values()].find(x=>x.promise===p);
        if(call) query = {...call.query,start:false};
        else assert.equal(await p,view);
      }
    } else {
      const {gate,promise} = pending.get(token);
      if(action==='fail') {
        gate.reject(Error('storage unavailable'));
        await assert.rejects(promise,/storage unavailable/);
      } else {
        gate.resolve({items:records(ids),next:more?'cursor':undefined});
        view = await promise;
      }
      pending.delete(token);
    }
    if(view.items!==last) version++;
    last = view.items;
    steps.push({...command,query,items:shape(view),version,docs:view.docs.edition,
      newest:t.newest??0,resume:t.resume.from??0});
  }
  assert.equal(pending.size,0);
  series.push({name,size:size??50,steps});
}

await trace('resume from empty and append after drops',undefined,[
  window(0),earlier,window(0,1,2,4),window(1,2,4),{...window(2,4),edition:1},window(4),
  window(8),window(5),window(0),window(10),window(10,13,15),fill(4,9),page(1,false,5,8,10),fill(4,9),
]);
await trace('concurrent earlier and gap requests',2,[
  window(5,8),window(16,19),earlier,earlier,fill(8,19),fill(8,19),page(2,true,11,12),
  fill(8,19),fill(12,19),page(1,true,5,3),earlier,page(4,false,2),page(3,false,15,16),earlier,fill(8,19),
]);
await trace('failure and retry',1,[
  window(3,4),window(6,7),earlier,fill(4,7),fail(1),fail(2),earlier,fill(4,7),page(4,false,6),page(3,false,3),
]);
await trace('split a gap and fill independent gaps in reverse order',3,[
  window(0,1),window(13,14),window(4,7,9),fill(1,14),fill(9,14),page(2,false,11,13),
  fill(9,14),page(1,false,3,4),fill(1,14),
]);
await trace('earlier result arrives after empty watch has advanced',1,[
  window(2),earlier,window(5),window(4),earlier,page(1,true,2),earlier,page(2,false,1),
  fill(2,6),page(3,true,4),fill(2,6),page(4,false,5),
]);
await trace('unchanged placeholder with a narrower query',1,[
  window(16,17),earlier,page(1,true,16),window(0,13),window(14,16,17),
  fill(14,16),fill(13,16),page(2,false,14),
]);
await trace('upper edge moves while a page is in flight',2,[
  window(0,9),window(19,20),fill(9,20),window(11,19,20),fill(9,19),fill(9,20),
  page(1,true,10,11),window(11,19,20),
]);
await trace('a gap widens while loading',2,[
  window(0,1),window(3),fill(1,4),window(5),fill(1,6),page(1,false,2,3),fill(1,4),
  fill(3,6),page(2,false,4,5),
]);
for (const reverse of [true,false]) {
  const pages = [page(1,true,2,3),page(2,true,3,5)];
  await trace('gap start moves during a read, reverse = '+reverse,2,[
    window(0,1),window(6,8),fill(1,8),window(1,2),fill(1,8),fill(2,8),
    ...(reverse?pages.reverse():pages),fill(1,8),page(3,false,6),
  ]);
}
await trace('empty final pages with cursors',2,[
  window(4,6),window(8,9),earlier,page(1,true,4,2),earlier,page(2,true),
  fill(6,9),page(3,true),fill(6,9),
]);
await trace('narrow the start over holes',2,[
  window(6,8),earlier,page(1,true,6,5),window(2,5,6,8),window(0,1,2),earlier,
]);
await trace('disjoint earlier windows and repeated pages',1,[
  window(10,12),window(2,4),window(18,22),earlier,page(1,true,2),earlier,page(2,false,1),
  fill(12,22),fill(4,12),page(3,false,18),page(4,true,6),fill(4,12),page(5,false,10),
]);
await trace('large sparse identifiers',2,[
  window(0,1),window(9007199254740987,9007199254740990),fill(1,9007199254740990),
  page(1,false,8000000000000000,9007199254740987),
]);

// Enumerate every triple of contiguous windows over four sparse IDs. Start
// one earlier or gap request after the second merge. Complete it after the
// third. Compare every intermediate state and every query, including drain.
const pool=[1,2,4,6];
const windows=[];
for(let i=0;i<=pool.length;i++) for(let j=i;j<=pool.length;j++)
  windows.push(windowOf(window(pool[i-1],...pool.slice(i,j))));
let traces=0, reads=0, states=0;
const checks=[];
for(const a of windows) {
  const digest=createHash('sha256');
  for(const b of windows) for(const c of windows) for(const loadGap of [false,true]) {
    traces++;
    let last,version=0;
    const t=new ConversationTranscript(async(q,limit)=>{
      reads++;
      const min=q.minEntryId??0,max=q.maxEntryId;
      digest.update('q'+min+','+max+'\n');
      const matching=pool.filter(id=>id>=min&&id<=max);
      if(q.order==='descending') matching.reverse();
      return {items:records(matching.slice(0,limit)),next:matching.length>limit?'cursor':undefined};
    },{pageSize:1});
    function mark(view) {
      if(last!==view.items) version++;
      last=view.items;
      states++;
      digest.update(version+':'+(t.resume.from??0)+':'+shape(view)+'\n');
      return view;
    }
    mark(t.merge(a));
    const current=mark(t.merge(b));
    const gap=current.items.find(item=>item.kind==='gap');
    const pending=loadGap&&gap?t.fillGap(gap,context):current.items[0]?.kind==='earlier'?t.loadEarlier(context):undefined;
    let view=mark(t.merge(c));
    if(pending) view=mark(await pending);
    for(let i=0;i<12;i++) {
      const next=view.items.find(item=>item.kind==='gap');
      if(next) view=mark(await t.fillGap(next,context));
      else if(view.items[0]?.kind==='earlier') view=mark(await t.loadEarlier(context));
      else break;
    }
    assert.equal(shape(view),pool.filter(id=>id<=t.newest).join(','),JSON.stringify({a,b,c,loadGap,view}));
  }
  checks.push('sha256:'+digest.digest('hex'));
}
const matrix={pool,checks,traces,reads,states};
const lines=series.map(({name,size,steps})=>'    {"name":'+JSON.stringify(name)+',"size":'+size+',"steps":[\n      '+
  steps.map(item=>JSON.stringify(item)).join(',\n      ')+'\n    ]}');
const text='{\n  "revision":"'+revision+'",\n  "series":[\n'+lines.join(',\n')+'\n  ],\n  "matrix":'+JSON.stringify(matrix)+'\n}\n';
const path=new URL('../hashish/internal/durable/testdata/pi-transcript-view.json',import.meta.url);
if(mode==='--write') writeFileSync(path,text);
else assert.equal(readFileSync(path,'utf8'),text,'Transcript fixture differs from pinned Pi');
const steps=series.flatMap(trace=>trace.steps);
console.log('Durable transcript:',series.length,'traces,',steps.length,'steps,',steps.filter(s=>s.query?.start).length,
  'loads,',steps.filter(s=>s.query&&!s.query.start).length,'joins,',traces,'window triples,',reads,'reads,',states,'states',mode);
