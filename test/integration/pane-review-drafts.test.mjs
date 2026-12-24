import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {readFileSync} from 'node:fs';
import test from 'node:test';
import {runInNewContext} from 'node:vm';

await import('../../hashish/internal/canvas/tiling.js');
const {review_batch:batch,review_anchor:anchor,review_evidence:evidence} = globalThis.VroomPanes;
const json = path => JSON.parse(readFileSync(new URL('../../'+path,import.meta.url),'utf8'));
const max = 2147483647;

test('V matches the pinned Roam Markdown batch changes, locks, reloads and replies', () => {
  const {revision,cases} = json('hashish/internal/roomfs/testdata/pi-review-drafts.json');
  assert.equal(revision,json('docs/vroom/upstream.json').revision);
  assert.equal(cases.length,29);
  assert.equal(new Set(cases.map(c=>c.name)).size,cases.length);
  for (const {name,count,changed,sending,confirmed,refused,expected} of cases) {
    assert.equal(batch(count,changed,sending,confirmed,refused),expected,name);
  }
});

test('review batches reject impossible states at every supported count', () => {
  // Index by changed, sending, confirmed and refused bits in that order.
  const empty = [0,-1,-1,-1, -1,-1,-1,-1, 0,-1,-1,-1, -1,-1,-1,-1];
  const live =  [2,-1,-1,-1,  3, 2, 0,-1, 1,-1,-1,-1, -1,-1,-1,-1];
  for (let bits=0; bits<16; bits++) {
    const flags=[3,2,1,0].map(shift=>(bits>>shift)&1);
    for (let count=0; count<=50; count++) assert.equal(batch(count,...flags),(count ? live : empty)[bits]);
    for (const count of [-1,51,max]) assert.equal(batch(count,...flags),-1);
  }
  for (const bad of [-2147483648,-1,2,max]) {
    for (let i=0; i<4; i++) assert.equal(batch(1,...[0,0,0,0].with(i,bad)),-1);
  }
});

// Vroom reviews use a saved file hash and room revision. Pi moves live
// anchors. These Vroom-specific safeguards are outside the Pi comparison.
test('a stale review needs consent or a fresh selection and never retargets an unresolved send', () => {
  assert.equal(anchor(1,1,0),0);
  assert.equal(anchor(0,1,0),1);
  for (const revision of [0,1]) {
    assert.equal(anchor(revision,0,0),2);
    for (const hash of [0,1]) assert.equal(anchor(revision,hash,1),3);
  }
  for (const bad of [-2147483648,-1,2,max]) {
    for (let i=0; i<3; i++) assert.equal(anchor(...[1,1,1].with(i,bad)),-1);
  }
});

test('only a matching receipt or local successor can confirm a batch against the current head', () => {
  for (const original of [1,17,max-1]) {
    const revisions = [0,original,original+1,original+2].filter(revision=>revision<=max);
    for (const head of revisions) for (const local of revisions) for (const receipt of revisions) {
      // Inherited entries and unrelated receipts are represented as zero.
      const committed = receipt<=head && receipt-original===1;
      const occupied = local<=head && local-original===1;
      for (const request of [0,1]) for (const document of [0,1]) {
        const expected = committed || (occupied && request && document) ? 1 : occupied && !request ? 2 : 0;
        const actual = evidence(original,head,local,request,document,receipt);
        if (actual!==expected) assert.equal(actual,expected,JSON.stringify({original,head,local,request,document,receipt}));
      }
    }
  }
  for (const invalid of [-2147483648,-1,0,max]) assert.equal(evidence(invalid,max,1,1,1,1),0);
  for (const bad of [-2147483648,-1,2,max]) {
    assert.equal(evidence(1,2,2,bad,1,2),0);
    assert.equal(evidence(1,2,2,1,bad,2),0);
  }
});

function sandbox() {
  const assets = new URL('../../hashish/internal/canvas/',import.meta.url);
  const src = ['reviews.js','vroom.js'].map(name=>readFileSync(new URL(name,assets),'utf8')).join('\n');
  const records = new Map();
  const sessionStorage = {
    getItem: name=>records.get(name) ?? null,
    setItem: (name,value)=>records.set(name,value),
    removeItem: name=>records.delete(name),
  };
  const product = {user:'test-viewer',capabilities:{agents:[{name:'mapper'}]}};
  const Drafts = runInNewContext(src+'\n;ReviewDrafts',{
    atob,btoa,TextEncoder,TextDecoder,crypto,sessionStorage,product,key:'1'.repeat(64),VroomPanes:globalThis.VroomPanes,
  });
  return {Drafts,records};
}

const room = {product:'dispatch',id:'a7accbea-b029-4701-a1cb-bb1e335c67b4',revision:2};
const path = 'plan/outcome.md', files = [{path}];
const scope = JSON.stringify(['test-viewer',room.product,room.id,'reviews','mapper@test-viewer']);
const draft = () => ({
  hash:'sha256:'+'a'.repeat(64),revision:2,fileRevision:2,requestId:crypto.randomUUID(),sending:true,
  comments:Array.from({length:20},(_,i)=>({start:i,end:i+1,text:'Review arrival time '+i,quote:'A'})),
});

test('an authenticated but invalid batch cannot grant replay or clear another request', async () => {
  const {Drafts,records} = sandbox();
  const original = new Drafts(scope);
  await original.restore(room,files,()=>true);
  const state = draft();
  for (const change of [{requestId:''},{revision:3},{fileRevision:0},{hash:'wrong'},{comments:[]},
      {comments:[{...state.comments[0],start:-1}]},{comments:[{...state.comments[0],text:'secret=example'}]}]) {
    original.set(path,{...state,...change});
    await original.save(path);
    assert.equal(records.size,1);
    const other = new Drafts(scope);
    await other.restore(room,files,()=>true);
    assert.equal(other.size,0,Object.keys(change).join());
    assert.equal(other.slots.get(path).failed,true);
  }
  original.set(path,state);
  await original.save(path);
  const stale = new Drafts(scope);
  await stale.restore(room,files,()=>false);
  assert.equal(stale.size,0);
  const message = {revision:3,action:'message',actor:'mapper@test-viewer',requestId:state.requestId,
    document:{path,revision:2,hash:state.hash,comments:state.comments}};
  for (const change of [{inherited:true},{actor:'other@test-viewer'},{action:'edit_file'},
      {document:{...message.document,comments:state.comments.slice(1)}}]) {
    await original.reconcile({...room,revision:3,entries:[{...message,...change}]});
    assert.equal(original.get(path)?.sending,true);
    assert.equal(records.size,1);
  }
  await original.reconcile({...room,revision:3,entries:[message]});
  assert.equal(records.size,0);
});

test('review storage benchmark round-trips 20 comments with fresh encryption', async () => {
  const {Drafts,records} = sandbox();
  let current = new Drafts(scope);
  await current.restore(room,files,()=>true);
  const save = [], recover = [], unique = new Set();
  for (let i=0; i<110; i++) {
    const state = draft();
    current.set(path,state);
    const start = process.hrtime.bigint();
    await current.save(path);
    const saved = process.hrtime.bigint();
    current = new Drafts(scope);
    await current.restore(room,files,()=>true);
    const end = process.hrtime.bigint();
    assert.equal(records.size,1);
    unique.add(records.values().next().value.slice(0,16));
    assert.deepEqual(JSON.parse(JSON.stringify(current.get(path))),{version:1,...state});
    if (i>=10) {
      save.push(Number(saved-start));
      recover.push(Number(end-saved));
    }
  }
  assert.equal(unique.size,110);
  const stats = ns => {
    const sorted=[...ns].sort((a,b)=>a-b);
    assert.ok(sorted.every(n=>Number.isSafeInteger(n) && n>=0));
    return {ns,p50Ns:sorted[49],p95Ns:sorted[94],p99Ns:sorted[98]};
  };
  console.log('Vroom review storage',JSON.stringify({warmup:10,samples:100,comments:20,
    save:stats(save),recover:stats(recover)}));
});

test('V rejects missing endpoints, deleted quotes and out-of-bounds review shapes',()=>{
  const note=globalThis.VroomPanes.review_note;
  const offsets=[-2147483648,-2,-1,0,1,4095,4096,4097,2147483647];
  for(const start of offsets) for(const end of offsets) {
    for(const quote of [-1,0,1,2000,2001,2002]) for(const deleted of [-1,0,1,2]) {
      const attached=!deleted && start>=0 && start<end && end<=4096 && quote>0 && quote<=2001;
      const removed=deleted===1 && start===-1 && end===-1 && quote===0;
      assert.equal(note(start,end,quote,deleted),removed?2:attached?1:0);
    }
  }
});

test('encrypted deleted notes require an empty quote, no offsets and an exact matching receipt',async()=>{
  const {Drafts,records}=sandbox(),sender=new Drafts(scope);
  await sender.restore(room,files,()=>true);
  const note={deleted:true,quote:'',text:'Confirm the owner'};
  const state={...draft(),comments:[note]};
  for(const change of [{quote:'obsolete'},{start:0},{end:1},{start:-1,end:-1},
      {start:null,end:null},{deleted:1},{deleted:false},{deleted:undefined}]) {
    sender.set(path,{...state,comments:[{...note,...change}]});
    await sender.save(path);
    const restored=new Drafts(scope);
    await restored.restore(room,files,()=>true);
    assert.equal(restored.size,0);
    assert.equal(restored.slots.get(path).failed,true);
  }
  sender.set(path,state);
  await sender.save(path);
  const restored=new Drafts(scope);
  await restored.restore(room,files,()=>true);
  assert.equal(restored.get(path).requestId,state.requestId);
  const reconcile=c=>restored.reconcile({...room,revision:3,entries:[{
    revision:3,action:'message',actor:'mapper@test-viewer',requestId:state.requestId,
    document:{path,revision:2,hash:state.hash,comments:[c]},
  }]});
  await reconcile({text:note.text,quote:''});
  assert.equal(restored.get(path).sending,true);
  assert.equal(records.size,1);
  await reconcile(note);
  assert.equal(records.size,0);
});

test('browser review budgets count the exact pinned XML including notes without quotes',()=>{
  const fixture=json('hashish/internal/roomfs/testdata/pi-documents.json');
  const src=readFileSync(new URL('../../hashish/internal/canvas/vroom.js',import.meta.url),'utf8');
  const {reviewQuote,reviewBytes}=runInNewContext(src+'\n;({reviewQuote,reviewBytes})');
  let xml;
  // Two adversarial fixture addresses cannot be issued by Vroom. Supply
  // all addresses directly, then capture the exact bytes used by the UI.
  const budget=runInNewContext('('+reviewBytes.toString()+')',{
    fileAddress:row=>row.document,
    TextEncoder:class {
      encode(text) { xml=Buffer.from(text); return xml }
    },
  });
  const digest=value=>createHash('sha256').update(value).digest('hex');
  let detached=0;
  for(const row of fixture.batches) {
    const notes=row.comments.map(c=>{
      if ('start' in c) return {...c,quote:reviewQuote(row.content.slice(c.start,c.end))};
      detached++;
      return {...c,deleted:true,quote:''};
    });
    assert.deepEqual(notes.map(c=>digest(c.quote)),row.quotes);
    const bytes=budget(row,row.name,notes);
    assert.equal(bytes,xml.length);
    assert.equal(digest(xml),row.xml);
  }
  assert.equal(detached,32);
});
