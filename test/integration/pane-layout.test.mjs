// Exercise the shipped WebAssembly through the same data adapter the
// browser loads. No DOM, local storage or network is needed.
import {strict as assert} from 'node:assert';
import {readFileSync} from 'node:fs';
import {createHash} from 'node:crypto';
import {runInNewContext} from 'node:vm';
import test from 'node:test';

const canvas=name=>readFileSync(new URL('../../hashish/internal/canvas/'+name,import.meta.url),'utf8');
const src=canvas('tiling.js');
const bytes=Buffer.from(src.match(/atob\('([^']+)'\)/)[1],'base64');
const wasm=new WebAssembly.Module(bytes);
const {paneChange,keepTiles,tilePanes,paneTree}=runInNewContext(src+canvas('dashboard.js')+
  '\n;({paneChange,keepTiles,tilePanes,paneTree})',{atob,window:{}});
const plain=value=>JSON.parse(JSON.stringify(value));
const panes=rows=>plain(rows.map(t=>t.pane));
const grid=(n,variant=0)=>Array.from({length:n},(_,i)=>({id:'tile:'+i,
  size:variant===0?(i<2?'wide':'small'):['small','wide','large'][(i*variant+n)%3]}));

test('V browser module uses only numeric scratch cells with no external I/O',()=>{
  assert.equal(createHash('sha256').update(bytes).digest('hex'),src.match(/SHA-256 (\w+)/)[1]);
  assert.deepEqual(WebAssembly.Module.imports(wasm).map(x=>x.module+'.'+x.name).sort(),['canvas.get','canvas.set']);
  assert.ok(bytes.length<=65536);
});

test('V arranges a centered chat split, swaps panes and relocates existing tiles',()=>{
  const rows=tilePanes(grid(6));
  assert.deepEqual(panes(rows),['y50ax50a','y50ax50b','y50bx50ax50a','y50bx50ax50b','y50bx50bx50a','y50bx50bx50b']);
  const swapped=paneChange(rows,'move',{selected:0,target:5});
  assert.deepEqual(panes(swapped),panes(rows));
  assert.equal(swapped[0].id,'tile:5');
  assert.equal(swapped[5].id,'tile:0');
  const down=paneChange(rows,'split',{selected:0,target:1,argument:2});
  assert.deepEqual(panes(down).slice(0,2),['y50ay50a','y50ay50b']);
  assert.equal(down.length,6);
  const resized=paneChange(rows,'shift',{selected:4,target:1,argument:10});
  assert.deepEqual(panes(resized).slice(4),['y50bx50bx40a','y50bx50bx40b']);
  const atLimit=paneChange(rows,'ratio',{path:'y50b',argument:99});
  assert.equal(atLimit[4].pane,'y50bx90bx50a');
  assert.equal(paneChange(atLimit,'shift',{selected:4,target:4,argument:5})[4].pane,'y55bx90bx50a');
  assert.deepEqual(panes(paneChange(atLimit,'balance')),panes(rows));
  assert.deepEqual(plain(paneChange(rows,'grid')),grid(6));
  assert.deepEqual(plain(paneChange(grid(4),'move',{selected:3,target:1})).map(t=>t.id),
    ['tile:0','tile:3','tile:1','tile:2']);
});

test('tree validation rejects forged pane paths and bounded commands leave input unchanged',()=>{
  const bad=[['x50a'],['x50a','x50a'],['x55a','y55b'],['x50a','x45b'],['x90a','x90bx50a'],
    ['','x50b'],['x55a','x55ax55b'],['x95a','x95b'],['x00a','x00b'],['x14a','x14b'],
    ['x50a','x50c'],['X50a','X50b'],['y50a',undefined],['y50a',7],['x50a'.repeat(13)]];
  for (const paths of bad) {
    assert.throws(()=>paneTree(paths.map((pane,id)=>({id,pane}))),/Invalid pane layout/);
  }
  assert.throws(()=>paneTree([{id:'a',pane:'x50a'},{id:'a',pane:'x50b'}]));
  assert.throws(()=>paneTree(grid(49)));
  const extra={id:'extra',size:'small'};
  const full=tilePanes(grid(48));
  assert.equal(paneChange(full,'split',{selected:1,target:48,argument:1,extra}),-2);
  let nested=tilePanes(grid(1));
  for (let i=1;i<=12;i++) nested=paneChange(nested,'split',{selected:0,target:i,argument:1,extra:{...extra,id:String(i)}});
  assert.equal(nested[0].pane.length,48);
  const before=JSON.stringify(nested);
  assert.equal(paneChange(nested,'split',{selected:0,target:13,argument:2,extra}),-3);
  assert.equal(paneChange(nested,'shift',{selected:0,target:4,argument:5}),-4);
  assert.equal(JSON.stringify(nested),before);
  const minimum=paneChange(nested,'ratio',{path:'',argument:10});
  assert.equal(paneChange(minimum,'shift',{selected:12,target:1,argument:5}),-5);
  assert.deepEqual(panes(keepTiles(nested,t=>t.id==='5')),['']);
  assert.deepEqual(plain(keepTiles(nested,()=>false)),[]);
});

test('grid and pruned layouts agree with the previous renderer across all 48 tile counts',()=>{
  // SHA-256 of the ordered paths from dashboard.js at a2f798d. No duplicate
  // implementation is shipped. Each surviving tree must still be complete.
  const hash=createHash('sha256');
  for (let n=1;n<=48;n++) for (let variant=0;variant<4;variant++) {
    const rows=tilePanes(grid(n,variant));
    for (const result of [rows,keepTiles(rows,t=>Number(t.id.slice(5))%3!==variant%3)]) {
      paneTree(result);
      hash.update(JSON.stringify(panes(result))+'\n');
    }
  }
  assert.equal(hash.digest('hex'),'2d060b7dbb0ea23aaf6ab7dd0867564be52eeeaa850081554a1f5d189a999f9a');
});

test('read positions ignore stale tabs, previews, future entries and earlier answers',()=>{
  const {watch_answer:watch,merge_answer:merge}=runInNewContext(src+'\n;globalThis.VroomPanes',{atob});
  assert.equal(watch(9,0,8,0),1);
  assert.equal(watch(9,0,8,8),0);
  assert.equal(watch(9,8,8,0),0);
  assert.equal(watch(9,0,10,2),0);
  assert.equal(merge(8,2,1,8,8,0,1),0);
  assert.equal(merge(8,2,1,8,3,1,1),-1);
  assert.equal(merge(8,2,1,7,7,0,0),-1);
  assert.equal(merge(8,2,1,8,9,0,0),-1);
  for (const state of [2,3]) assert.equal(merge(8,2,state,8,8,0,0),state);
});

test('completion notices keep the context advisory separate from the provider stop reason',()=>{
  const {completion_notice:notice}=runInNewContext(src+'\n;globalThis.VroomPanes',{atob});
  assert.equal(notice(false,false,false),0);
  assert.equal(notice(false,true,false),1);
  assert.equal(notice(true,false,false),2);
  assert.equal(notice(true,true,false),3);
  assert.equal(notice(true,false,true),4);
  assert.equal(notice(true,true,true),5);
  for (const empty of [false,true]) for (const overflow of [false,true]) {
    assert.equal(notice(false,overflow,empty,true),Number(overflow));
    assert.equal(notice(true,overflow,empty,true),6+Number(overflow)+2*Number(empty));
  }
});

test('V separates immediate prompts, scheduled starts, holds, expiry and accepted releases',()=>{
  const {generation_timing:timing}=runInNewContext(src+'\n;globalThis.VroomPanes',{atob});
  const now = 1800000000000, future = now + 1;
  assert.equal(timing(0,now,0),1);
  assert.equal(timing(0,now,future),0);
  assert.equal(timing(1,now,0),0);
  assert.equal(timing(1,now,future),2);
  assert.equal(timing(1,future,future),3);
  assert.equal(timing(2,now,0),4);
  assert.equal(timing(2,now,future),4);
  assert.equal(timing(2,future,future),5);
  assert.equal(timing(3,now,0),6);
  assert.equal(timing(3,future+1,future),6);
  for (const invalid of [-1,now+0.5,8640000000000001,NaN,Infinity]) {
    for (const mode of [0,1,2,3]) assert.equal(timing(mode,now,invalid),0);
  }
  for (const invalid of [-1,0,now+0.5,NaN,Infinity]) assert.equal(timing(2,invalid,0),0);
  assert.equal(timing(4,now,future),0);
});

test('deferred generation keeps exact poll deadlines and gives retry backoff precedence',()=>{
  const {generation_deadline:at,generation_due:due,poll_number:number}=
    runInNewContext(src+'\n;globalThis.VroomPanes',{atob});
  const fixture=JSON.parse(readFileSync(
    new URL('../../hashish/internal/durable/testdata/pi-deferred.json',import.meta.url),'utf8'));
  for (const {pollAt,earlyFetches,dueFetches} of fixture.cases) {
    const deadline=at(false,0,pollAt);
    assert.equal(deadline,pollAt);
    assert.equal(due(pollAt-1,deadline),earlyFetches);
    assert.equal(due(pollAt,deadline),dueFetches);
  }
  for (const {until,pollAt} of fixture.interruptions) {
    if (until) assert.equal(at(true,until,pollAt),until);
  }
  for (const invalid of [-1,0,1.5,Number.MAX_SAFE_INTEGER+1,NaN,Infinity]) {
    assert.equal(at(false,500,invalid),0);
    assert.equal(at(true,invalid,500),0);
  }
  assert.equal(due(500,0),0);
  assert.equal(number(0,1,false),1);
  assert.equal(number(1,1,true),1);
  assert.equal(number(1,1,false),0);
  assert.equal(number(255,256,false),256);
  for (const [count,limit] of [[-1,1],[0,0],[1,257],[3,2]]) {
    assert.equal(number(count,limit,true),0);
    assert.equal(number(count,limit,false),0);
  }
});
