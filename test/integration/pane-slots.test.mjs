import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {readFileSync} from 'node:fs';
import test from 'node:test';
import '../../hashish/internal/canvas/slots.js';
import {area,runSlotScenarios} from './slot-scenarios.mjs';

const base=new URL('../../hashish/internal/canvas/',import.meta.url);
const slots=globalThis.VroomPageSlots;

test('page slot decisions run in bounded V WebAssembly without imports',()=>{
  const script=readFileSync(new URL('slots.js',base),'utf8');
  const bytes=Buffer.from(script.match(/atob\('([^']+)'\)/)[1],'base64');
  assert.ok(bytes.length<=4608);
  assert.equal(createHash('sha256').update(bytes).digest('hex'),script.match(/SHA-256 (\w+)/)[1]);
  const compiled=new WebAssembly.Module(bytes);
  assert.deepEqual(WebAssembly.Module.imports(compiled),[]);
  const {exports:v}=new WebAssembly.Instance(compiled);
  assert.deepEqual(Object.keys(v).filter(name=>name.startsWith('slot_')).sort(),
    ['slot_adopt','slot_declaration','slot_display','slot_eviction','slot_flush','slot_record','slot_signal','slot_write']);
  const flags=[false,true];
  for (const a of flags) for (const b of flags) for (const c of flags) {
    assert.equal(slots.display(a,b,c),a&&b?(c?2:1):0);
    assert.equal(v.slot_signal(a,b,c),Number(a&&(b||c)));
    for (const n of [-1,0,1,2,3]) {
      assert.equal(v.slot_record(a,n),!a?0:n===0?2:n===2?1:0);
      assert.equal(v.slot_flush(a,b,n,c),a&&b&&c?([3,1,2][n]??0):0);
      assert.equal(v.slot_write(a,b,c,n),!a?-1:!b?1:!c?0:n===0?1:n===2?2:0);
    }
    for (const d of flags) for (const e of flags) {
      assert.equal(v.slot_adopt(a,b,c,d,e),a&&b&&c&&d?e?1:2:0);
      assert.equal(v.slot_eviction(a,b,c,d,e),a&&!b?Number(c)*2+Number(d&&e):-1);
    }
  }
  const positions=[-1,0,1,2,3,2147483647];
  for (const i of positions) for (const newest of positions) for (const floor of positions) for (const same of flags) {
    const valid=i>0 && floor>=0 && floor<=newest && i>=floor;
    const expected=!valid?-1:newest===0?3:i>newest?(same?1:2):(same?0:-1);
    assert.equal(v.slot_declaration(i,newest,floor,same),expected);
  }
});

test('slot behavior matches the pinned Roam records, read values and notifications',async()=>{
  const {revision,cases}=JSON.parse(readFileSync(new URL('testdata/pi-page-slots.json',base)));
  assert.equal(revision,'24110871cb139a4a4cfb77fcec32cc6ceb147708');
  const replay=await runSlotScenarios(slots);
  assert.equal(cases.length,38);
  assert.equal(replay.length,cases.length);
  for (const [i,row] of cases.entries()) assert.deepEqual(replay[i],row,row.label);
});

test('retained slot callbacks, forged declarations and ambiguous owner keys fail closed',()=>{
  const profile=slots.define('example.panel',false,{version:1,parse:v=>typeof v==='boolean'?v:undefined});
  const store=area(), page=slots.open(store);
  assert.throws(()=>slots.define('x:name',0));
  assert.throws(()=>page.identify('a:b'));
  page.identify('viewer');
  assert.throws(()=>page.handle({...profile}));
  const ref=page.handle(profile,'a');
  let count=0;
  ref.subscribe(()=>count++);
  assert.equal(ref.set(true),true);
  page.close();
  assert.equal(ref.read(),false);
  assert.equal(ref.set(false),false);
  ref.remove();
  assert.equal(count,1);
  assert.equal(store.length,1);
  assert.throws(()=>page.handle(profile));
});

test('slot benchmark opens two contributions for each of 16 products, saves, restores and tears down',()=>{
  const sample=[];
  const profiles=['one','two'].map(name=>slots.define(name,true,{version:1,parse:v=>typeof v==='boolean'?v:undefined}));
  let total=0;
  for (let i=0;i<110;i++) {
    const start=performance.now();
    const store=area();
    for (const write of [true,false]) {
      const page=slots.open(store);
      page.identify('viewer');
      for (const profile of profiles) for (let n=0;n<16;n++) {
        const ref=page.handle(profile,'product'+n);
        if (write) total+=Number(ref.set(false));
        else total+=Number(ref.read()===false);
      }
      page.close();
    }
    if (i>=10) sample.push(Math.round(1000*(performance.now()-start)));
  }
  assert.equal(total,110*64);
  sample.sort((a,b)=>a-b);
  console.log('100 page slot cycles of 32 writes and 32 restores in us p50=%d p95=%d p99=%d',sample[49],sample[94],sample[98]);
});
