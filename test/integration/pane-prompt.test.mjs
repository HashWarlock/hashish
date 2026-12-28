import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {readFileSync} from 'node:fs';
import test from 'node:test';

const asset=new URL('../../hashish/internal/canvas/prompt.js',import.meta.url);
const source=readFileSync(asset,'utf8');
const fixture=JSON.parse(readFileSync(new URL('./pi-prompt.json',import.meta.url)));
const pin=JSON.parse(readFileSync(new URL('../../docs/vroom/upstream.json',import.meta.url)));
await import(asset);
const {splice,key,ready,revert}=globalThis.VroomPrompt;
const text=parts=>parts.map(p=>typeof p==='string'?p:'@'+p.label).join('');

test('V prompt exposes only bounded numeric WebAssembly callbacks',()=>{
  const bytes=Buffer.from(source.match(/atob\('([^']+)'\)/)[1],'base64');
  assert.ok(bytes.length<=8192);
  assert.equal(createHash('sha256').update(bytes).digest('hex'),source.match(/SHA-256 (\w+)/)[1]);
  const imports=WebAssembly.Module.imports(new WebAssembly.Module(bytes));
  assert.deepEqual(imports.map(x=>x.module+'.'+x.name).sort(),['prompt.emit','prompt.unit']);
  assert.ok(imports.every(x=>x.kind==='function'));
  assert.ok(Object.isFrozen(globalThis.VroomPrompt));
  assert.equal(fixture.revision,pin.revision);
});

test('Pi mention replacement, literal reversion and ordered send text agree with the V browser engine',()=>{
  assert.equal(fixture.edits.length,6);
  for(const {value,at,chip,result,text:expected,deletion} of fixture.edits) {
    const {parts,caret}=splice(value,at.start,at.end,[chip]);
    assert.deepEqual(parts,result);
    assert.ok(parts.includes(chip));
    assert.equal(caret,at.start+1);
    assert.equal(text(parts),expected);
    assert.equal(!!revert(true,caret,caret,at.start),deletion==='revert');
    assert.equal(revert(true,at.start,caret,at.start),false);
    assert.equal(revert(false,caret,caret,at.start),false);
    const literal=splice(parts,at.start,caret,['@'+chip.label]);
    assert.equal(text(literal.parts),expected);
    assert.ok(!literal.parts.includes(chip));
  }
});

test('Pi default Send, Queue, touch, modifier, IME and popup routing agree in the intended form',()=>{
  assert.equal(fixture.enter.length,18);
  for(const {touch,input,action} of fixture.enter) {
    const blocked=['ime','229','handled','popup'].includes(input);
    const route=key(true,blocked,['ctrl','meta'].includes(input),input==='shift',false,touch,
      input==='queue',input==='queue');
    assert.equal(route===3 ? (input==='queue'?'followUp':'steer') : route===1?'held':'editor',action);
    if (blocked) assert.equal(route,0);
    if ((input==='plain' && touch) || input==='shift') assert.equal(route,2);
  }
  assert.equal(key(true,false,false,false,false,false,true,false),1);
  assert.equal(key(true,false,false,false,true,false,false,false),1);
});

test('pending upload cannot send a filename and only a reviewed landing may submit',()=>{
  const {pending,held,landed,text:expected}=fixture.upload;
  assert.equal(pending.kind,'pending');
  const index=held.findIndex(p=>p.kind==='upload');
  assert.equal(held[index].label,pending.name);
  const position=held.slice(0,index).reduce((n,p)=>n+(typeof p==='string'?p.length:1),0);
  assert.equal(ready(true,false,false,1,true),false);
  const result=splice(held,position,position+1,[landed[index]]);
  assert.deepEqual(result.parts,landed);
  assert.equal(text(result.parts),expected);
  assert.equal(ready(false,false,false,2,false),false);
  assert.equal(ready(false,false,false,2,true),true);
  assert.equal(ready(false,false,false,2**32,true),false);
  assert.equal(ready(false,false,false,1.1,true),false);
  for(let i=-1;i<6;i++) for(let mask=0;mask<16;mask++) {
    assert.equal(!!ready(mask&1,mask&2,mask&4,i,mask&8),!(mask&7)&&i>=0&&i<=4&&(!i||!!(mask&8)));
  }
});

test('all scalar boundaries across two chips retain identity, order and the correct caret',()=>{
  const a={label:'first'},b={label:'second'},c={label:'new'};
  const units=['a','🖊',a,'字','\n',b,'t','e','x','t'];
  const size=list=>list.reduce((n,p)=>n+(typeof p==='string'?p.length:1),0);
  const merge=list=>list.reduce((out,p)=>{
    if(typeof p==='string' && typeof out.at(-1)==='string') out[out.length-1]+=p;
    else out.push(p);
    return out;
  },[]);
  let checks=0;
  for(let lo=0;lo<=units.length;lo++) for(let hi=lo;hi<=units.length;hi++){
    for(const add of [[],['x'],[c],['ok',c,'🖊']]){
      const prefix=units.slice(0,lo),first=size(prefix),last=size(units.slice(0,hi));
      const result=splice(merge(units),first,last,add);
      const expected=merge([...prefix,...add,...units.slice(hi)]);
      assert.equal(result.caret,first+size(add));
      assert.equal(result.parts.length,expected.length);
      expected.forEach((p,i)=>assert.equal(result.parts[i],p));
      checks++;
    }
  }
  assert.equal(checks,264);
});

test('malformed ranges, broken surrogate pairs, duplicate chips and overflow fail closed',()=>{
  const file={label:'plan/goal.md'};
  for (const pair of [[-1,0],[1,0],[1,2],[0,1],[1,1],[2,3],[2**32,0],[0.2,1],[NaN,2]]) {
    assert.equal(splice(['🚚'],...pair),null);
  }
  for(const value of [['\ud800'],['\udc00'],[file,file],[{}, {}, {}, {}, {}],['x'.repeat(4097)],[undefined]]) {
    assert.equal(splice([],0,0,value),null);
  }
  assert.equal(splice(['x'.repeat(4096)],0,0,['!']),null);
  assert.deepEqual(splice([file],0,1,['\ufffc']),{parts:['\ufffc'],caret:1});
  assert.deepEqual(splice(['🚚'],0,2,[file]),{parts:[file],caret:1});
});

test('measure a full 4096-unit prompt edit across two of four file references',()=>{
  const [a,b,c,d]=[{}, {}, {}, {}];
  const parts=[a,'x'.repeat(2046),b,c,'y'.repeat(2046),d];
  const times=[];
  for(let i=-20;i<200;i++){
    const start=process.hrtime.bigint();
    const result=splice(parts,2047,2049,['🖊']);
    const us=Number(process.hrtime.bigint()-start)/1000;
    assert.equal(result.caret,2049);
    assert.equal(result.parts[0],a);
    assert.equal(result.parts.at(-1),d);
    assert.equal(result.parts[1].length,4094);
    if(i>=0) times.push(us);
  }
  times.sort((a,b)=>a-b);
  const quantile=p=>Number(times[Math.ceil(times.length*p)-1].toFixed(2));
  console.log('Vroom prompt benchmark',JSON.stringify({samples:times.length,unit:'us',
    p50:quantile(.50),p95:quantile(.95),p99:quantile(.99)}));
});
