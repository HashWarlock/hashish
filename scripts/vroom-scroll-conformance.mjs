// Node 24. Replay the pinned transcript scroll handlers without a browser.
// Only the "end" and "place" owners are compared. Gesture recognition,
// rendering, row anchoring, glides, reveals and restoration are out of scope.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';

const [repo, mode] = process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length !== 4)
  throw Error('Usage: node scripts/vroom-scroll-conformance.mjs <pi-repository> --check|--write');
const { revision } = JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[0-9a-f]{40}$/);
function blob(name) {
  return execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',
    revision+':apps/roam/plugins/transcript/list/'+name],{encoding:'utf8'});
}
const list=blob('plain-list.tsx');
function excerpt(marker,end=';') {
  const start=list.indexOf(marker),last=list.indexOf(end,start);
  assert.ok(start>=0 && last>start,'Missing pinned source for '+marker);
  return list.slice(start,last+end.length);
}

// Use the original edge geometry, ownership changes, pin, write, reader
// callbacks and onScroll. Synthetic refs replace React, the viewport is
// plain data, and "gesture" supplies the active state at the scroll event.
const source=[
  blob('edges.ts'),
  excerpt('const AT_END ='),
  excerpt('const END: Owner ='),
  excerpt('const PLACE: Owner ='),
  'export function replay(input) {',
  'const element={scrollHeight:input.height,clientHeight:input.client,scrollTop:input.top,',
  '  dataset:input.reversed ? {reversed:""} : {}};',
  'const edges={startTop:startTop(element),endTop:endTop(element),fromEnd:fromEnd(element)};',
  'const gesture={active:input.gesture,scrolled(){},rested(){}};',
  'const s={gesture,lastTop:input.last,owner:input.follow?END:PLACE,fallback:input.reversed,',
  '  programmatic:input.programmatic,pinnedFrom:input.pinnedFrom};',
  'const state={current:s},scroller={current:element},latest={current:{}};',
  'const useCallback=fn=>fn,check=()=>{},readKept=()=>{},setAway=()=>{},setStaying=()=>{};',
  'const listenToReader=(_element,_gesture,callbacks)=>callbacks;',
  excerpt('const gestured = useCallback('),
  excerpt('const write = useCallback(','\n\t}, []);'),
  excerpt('const pin = useCallback(','\n\t}, [gestured, write]);'),
  excerpt('const own = useCallback(','\n\t}, []);'),
  excerpt('const readerTakes = useCallback(','\n\t}, [own]);'),
  excerpt('const atEnd = () => fromEnd(element)','\n\t\t\t});'),
  excerpt('const onScroll = () => {','\n\t};'),
  'const events={scroll:onScroll,up:unlisten.up,lifted:unlisten.lifted};',
  'events[input.event]();',
  'return {...edges,owner:s.owner.kind,position:element.scrollTop};',
  '}',
].join('\n');
const js=stripTypeScriptTypes(source,{mode:'strip'});
const pi=await import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));

const cases=[];
function sample(name,change={}) {
  const input={name,event:'scroll',follow:true,height:1000,client:400,top:600,last:600,
    reversed:false,gesture:false,...change};
  const {owner,position,...edges}=pi.replay(input);
  assert.ok(['end','place'].includes(owner));
  const wrote=position!==input.top;
  if (wrote) {
    assert.equal(position,edges.endTop);
    assert.equal(owner,'end');
  }
  cases.push({...input,...edges,expected:wrote?'pin':owner==='end'?'follow':'hold'});
}

// See test/transcript-view.test.ts:1112–1238, 1357–1377. A small move
// upwards and a move towards a growing end have different consequences.
sample('at rest');
sample('empty viewport',{height:400,top:0,last:0});
sample('reader rises less than one pixel',{gesture:true,top:599.125});
sample('reader rises exactly one pixel',{gesture:true,top:599});
sample('reader rises within four pixels',{gesture:true,top:598});
sample('slow reader keeps moving away',{gesture:true,follow:false,top:597.75,last:598});
sample('already held within one pixel',{gesture:true,follow:false,top:599.5});
sample('browser clamp below two pixels',{top:598.125});
sample('browser moves two pixels',{top:598});
sample('jump to the first pixel',{gesture:true,top:0});
sample('focus moved up without a gesture',{top:120});
sample('momentum toward a growing end',{gesture:true,height:1030,top:603});
sample('growth without scroll movement',{height:1030});
sample('reader reaches end',{follow:false,gesture:true,last:385});
sample('reader within four pixels',{follow:false,gesture:true,last:590,top:596});
sample('reader just outside four pixels',{follow:false,gesture:true,last:590,top:595.875});
sample('passive scroll stays held',{follow:false,last:590,top:600});
sample('own write at zero',{gesture:true,top:0,programmatic:0});
sample('own write within one pixel',{gesture:true,top:540,programmatic:541});
sample('late wheel beyond write tolerance',{gesture:true,top:539.875,programmatic:541});
sample('own write cannot resume following',{follow:false,gesture:true,last:400,programmatic:600});

// Bounce at either end, including a height change that undoes the last pin.
sample('past the end',{gesture:true,top:605});
sample('bounce returns inside tolerance',{gesture:true,last:608,top:596,follow:false});
sample('bounce settles above a growing end',{last:607,top:580});
sample('bounce returns to prior pin',{last:607,top:580,pinnedFrom:580});
sample('prior pin at zero',{top:0,pinnedFrom:0});
sample('prior pin plus one pixel',{top:581,pinnedFrom:580});
sample('prior pin minus one pixel',{top:579,pinnedFrom:580});
sample('outside pin tolerance',{top:581.125,pinnedFrom:580});
sample('reader overrides prior pin',{gesture:true,top:580,pinnedFrom:580});
sample('own write at prior pin',{top:580,pinnedFrom:580,programmatic:580});
sample('reversed end',{reversed:true,last:0,top:0});
sample('reversed upward step',{reversed:true,last:0,top:-1,gesture:true});
sample('reversed downward tolerance',{reversed:true,last:-15,top:-4,gesture:true,follow:false});
sample('reversed own negative coordinate',{reversed:true,last:0,top:-2,gesture:true,programmatic:-1});
sample('reversed end bounce',{reversed:true,last:12,top:-16,pinnedFrom:-16});
sample('reversed start bounce',{reversed:true,last:-611,top:-600,gesture:true,follow:false});

// Up intent is observed before the scroll. Lifting can resume following
// when the position has settled at or inside the ordinary end tolerance.
sample('up before movement',{event:'up',gesture:true});
sample('up without overflow',{event:'up',height:400,top:0,last:0,gesture:true});
sample('up with four pixels of overflow',{event:'up',height:404,top:4,last:4,gesture:true});
sample('up with five pixels of overflow',{event:'up',height:405,top:5,last:5,gesture:true});
sample('up already held',{event:'up',follow:false,gesture:true});
sample('reversed up intent',{event:'up',reversed:true,top:0,last:0,gesture:true});
sample('lift at the end',{event:'lifted',follow:false});
sample('lift four pixels short',{event:'lifted',follow:false,top:596});
sample('lift beyond tolerance',{event:'lifted',follow:false,top:595.875});
sample('lift during growth',{event:'lifted',height:1040});
sample('reversed lift near end',{event:'lifted',follow:false,reversed:true,last:-4,top:-4});

assert.equal(new Set(cases.map(t=>t.name)).size,cases.length);
const counts=Object.fromEntries(['hold','follow','pin'].map(key=>[key,cases.filter(t=>t.expected===key).length]));
assert.ok(Object.values(counts).every(n=>n>0));
const path=new URL('../hashish/internal/durable/testdata/pi-scroll.json',import.meta.url);
// One complete transition per line for side-by-side comparisons.
const content='{\n  "revision": "'+revision+'",\n  "cases": [\n'+
  cases.map(row=>'    '+JSON.stringify(row)).join(',\n')+'\n  ]\n}\n';
if (mode==='--write') writeFileSync(path,content);
else assert.equal(readFileSync(path,'utf8'),content,'Roam transcript scroll transitions changed');
console.log('Roam transcript scroll:',cases.length,'transitions',counts,mode);
