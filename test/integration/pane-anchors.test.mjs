import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {readFileSync} from 'node:fs';
import test from 'node:test';
import {runInNewContext} from 'node:vm';

await import('../../hashish/internal/canvas/tiling.js');
const shift=globalThis.VroomPanes.review_shift;
const json=path=>JSON.parse(readFileSync(new URL('../../'+path,import.meta.url),'utf8'));
const fixture=json('hashish/internal/roomfs/testdata/pi-anchors.json');
assert.equal(fixture.revision,json('docs/vroom/upstream.json').revision);
const tombstone=1<<25;
const left=value=>(value>>>13)&4095;
const right=value=>value&8191;

test('V matches pinned Roam anchors for every interval through eight UTF-16 units',()=>{
  assert.equal(fixture.sweeps.length,16);
  let total=0;
  for (const [index,row] of fixture.sweeps.entries()) {
    const {units,gone}=row;
    assert.equal((units-1)*2+gone,index);
    const hash=createHash('sha256'),word=Buffer.alloc(4);
    let count=0,deleted=0,marked=0;
    for (let start=0;start<units;start++) for (let end=start+1;end<=units;end++) {
      for (let from=0;from<=units;from++) for (let to=from;to<=units;to++) {
        for (const inserted of [0,1,3]) {
          const value=shift(start,end,from,to,inserted,units,gone);
          assert.ok(value>=0 && value<2*tombstone);
          if (!value) deleted++;
          else {
            assert.ok(left(value)<right(value) && right(value)<=units-(to-from)+inserted);
            if (value&tombstone) marked++;
          }
          word.writeUInt32LE(value);
          hash.update(word);
          count++;
        }
      }
    }
    assert.deepEqual({units,gone,count,deleted,marked,sha256:hash.digest('hex')},row);
    total+=count;
  }
  assert.equal(total,22572);
});

test('ordered edits retain the deleted right ID and a removed anchor cannot reappear',()=>{
  assert.equal(fixture.walks.length,10);
  for (const walk of fixture.walks) {
    let {units,start,end}=walk;
    let gone=0,deleted=false;
    for (const {from,to,inserted,expected} of walk.steps) {
      // Deleted is terminal. The next step in Pi still tracks the original
      // IDs, so its answer checks that a reinsert cannot revive a selection.
      const value=deleted ? 0 : shift(start,end,from,to,inserted,units,gone);
      assert.equal(value,expected,walk.name);
      units+=inserted-(to-from);
      deleted=value===0;
      if (!deleted) {
        start=left(value);
        end=right(value);
        gone=value>>>25;
        assert.ok(start<end && end<=units);
      }
    }
  }
});

test('whole writes and exact edits with identical final bytes can name different characters',()=>{
  const project=(row,start,end)=>{
    let value=start*8192+end,units=row.before.length;
    for (const step of row.steps) {
      if (!value) break;
      value=shift(left(value),right(value),step.start,step.end,step.inserted,units,value>>>25);
      assert.ok(value>=0);
      units+=step.inserted-(step.end-step.start);
    }
    return value ? row.after.slice(left(value),right(value)) : null;
  };
  const unchanged=fixture.whole.find(row=>row.before==='abc' && row.after==='abc');
  const rewrite=fixture.replace.find(row=>row.before==='abc' && row.after==='abc');
  assert.equal(project(unchanged,1,2),'b');
  assert.equal(project(rewrite,1,2),null);
  const restored=fixture.replace.find(row=>row.before==='abcde' && row.after==='abcde');
  assert.equal(project(restored,1,4),null);
  const unicode=fixture.replace.find(row=>row.before==='a😀b');
  assert.equal(project(unicode,1,3),null);
  assert.equal(project(unicode,0,4),'🙂!');
});

test('invalid ranges, biased flags and sizes are refused before packing offsets',()=>{
  const valid=[1,4,2,3,1,5,0];
  const invalid=[[-1,4,5],[0,1,6],[-1,4],[-1,1,6],[-1,4093,4097],[-1,0,3,4097],[-1,2]];
  for (const [index,values] of invalid.entries()) {
    for (const value of [...values,-2147483648,2147483647])
      assert.equal(shift(...valid.with(index,value)),-1,'argument '+index+' = '+value);
  }
  assert.equal(shift(0,1,0,1,4096,1,0),0);
  assert.equal(shift(0,1,0,0,4095,1,1),tombstone+4095*8192+4096);
  assert.equal(shift(0,1,0,0,4096,1,1),-1);
});

// Replay the same production adapter used for a preview. It receives a
// previously checked body. Hashing, browser storage and rendering are out
// of scope. Time a full batch with one hundred ordered exact replacements.
test('project a full batch of notes through a hundred replacements',()=>{
  const assets=new URL('../../hashish/internal/canvas/',import.meta.url);
  const src=['reviews.js','vroom.js'].map(n=>readFileSync(new URL(n,assets),'utf8')).join('\n');
  const {reviewPassages,reviewBytes}=runInNewContext(src+'\n;({reviewPassages,reviewBytes})',{
    VroomPanes:globalThis.VroomPanes,key:'1'.repeat(64),TextEncoder,
  });
  const path='plan/goal.md', id='a7accbea-b029-4701-a1cb-bb1e335c67b4';
  const digest=text=>'sha256:'+createHash('sha256').update(text).digest('hex');
  const source='X'+'A'.repeat(4000);
  const content='YY'+source.slice(1);
  const file={content,digest:digest(content),verified:true,path};
  const state={revision:2,fileRevision:2,hash:digest(source),
    comments:Array.from({length:50},(_,i)=>({start:i+1,end:i+2,quote:'A',text:String(i)}))};
  const steps=Array.from({length:100},(_,i)=>i===0?[0,1,2]:[0,2,2]);
  const entry={revision:3,path,action:'edit_file',hash:state.hash,editDigest:file.digest,
    anchorChange:{before:2,fromHash:state.hash,toHash:file.digest,units:source.length,afterUnits:content.length,steps}};
  const room={id,product:'dispatch',revision:3,entries:[entry]};
  assert.ok(reviewBytes(room,path,state.comments)<=4096);
  const ns=[];
  for(let i=0;i<110;i++) {
    const start=process.hrtime.bigint();
    const result=reviewPassages(room,file,3,state);
    const elapsed=Number(process.hrtime.bigint()-start);
    assert.equal(result.length,50);
    assert.ok(result.every((item,j)=>item.start===j+2 && item.end===j+3 && item.quote==='A' && item.text===String(j)));
    if(i>=10) ns.push(elapsed);
  }
  const sorted=[...ns].sort((a,b)=>a-b);
  console.log('Vroom passage tracking',JSON.stringify({comments:50,steps:100,warmup:10,samples:100,
    ns,p50Ns:sorted[49],p95Ns:sorted[94],p99Ns:sorted[98]}));
});
