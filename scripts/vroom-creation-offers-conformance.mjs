// Replay every original assertion. Keep raw declaration inputs distinct
// from the computed offers, per-kind decisions and policy differences.
import assert from 'node:assert/strict';
import {readFileSync,writeFileSync} from 'node:fs';
import {source,compile,part,mode,revision} from './vroom-people-conformance.mjs';
import {rules,fixtures,primitives,policy,Pi,roles} from './vroom-creation-rules.mjs';

const raw=source('test/things/makes.test.ts');
const catalogs=[],indices=new WeakMap(),cases=[],tests=[];
const audience=['','all','people','agents'];
const reasons=['','policyInvalid','policyNoMake','policyNotListed','policyLocked','mayNotMake','makePeopleOnly',
  'makeAgentsNoUse','leafHoldsNoWorkspaces','appliesOnlyBelow','makeNeedsRung','oneHere'];
const limits=(name,now)=>({gate:now.gates.get(name)?.by??'',locked:now.locked.get(name)?.by??''});
function catalogOf(things,spaces,now){
  const c=rules.catalogOf(things,spaces,now);
  const raw=[];
  for(const [items,workspace] of [[things,false],[spaces,true]]){
    for(const {value:k} of items.values()){
      raw.push({name:k.name,audience:audience.indexOf(k.make?.for??''),people:k.make?roles.indexOf(k.make.atLeast.people):0,
        agents:k.make?roles.indexOf(k.make.atLeast.agents):0,agent_tick:workspace||Object.values(k.for).some(x=>x!=='people'),
        workspace,leaf:!!k.leaf,session:k.agent===true,below:!!k.appliesOnlyBelow,single:!!k.override});
    }
  }
  indices.set(c,catalogs.length);
  for(const kind of c.kinds)indices.set(kind,catalogs.length);
  catalogs.push({kinds:raw,policies:raw.map(k=>({name:k.name,...limits(k.name,now)})).filter(x=>x.gate||x.locked),
    result:c.kinds.map(k=>[k.name,k.policy?.key??'',k.policy?.by??''].join('/')),overrides:c.overrides});
  return c;
}
let steps;
const {testNames,label,...symbols}=primitives;
const step=(op,data,value)=>{steps.push({op,...data,expected:JSON.stringify(value)});return value;};
compile(part(raw,'const testNames ='),{
  ...symbols,...fixtures,...policy,Pi,assert,catalogOf,it:(title,fn)=>tests.push({title,fn}),describe:(_,f)=>f(),
  makesOf:(catalog,here,role,party,live)=>{
    const occupied=catalog.kinds.filter(k=>live(k.name)).map(k=>k.name);
    return step('offers',{index:indices.get(catalog),name:here,rank:roles.indexOf(role),worker:party==='agents',left:occupied},
      rules.makesOf(catalog,here,role,party,live));
  },
  mayMakeKind:(k,role,party,children)=>step('permission',{index:indices.get(k),name:k.name,rank:roles.indexOf(role),worker:party==='agents',children},
    rules.mayMakeKind(k,role,party,children)),
  mayMake:(left,k)=>step('in',{name:k.name,left},rules.mayMake(left,k)),
  sameCatalog:(a,b)=>step('catalog',{index:indices.get(a),other:indices.get(b)},rules.sameCatalog(a,b)),
  sameMakes:(left,right)=>step('names',{left,right},rules.sameMakes(left,right)),
},'null');
assert.equal(tests.length,10);
for(const {title,fn} of tests){
  steps=[];
  const line=raw.split('\n').findIndex(s=>s.includes('it("'+title+'"'))+1;
  assert.ok(line);
  await fn();
  assert.ok(steps.length);
  cases.push({title,line,steps});
}
// Compare the first refusal, including every combination of overlapping
// restrictions. The bit order is shared with the V decision replay.
let grid='';
for(let p=0;p<5;p++)for(let who=0;who<4;who++)for(let r=0;r<5;r++)
for(let need=1;need<=4;need++)for(let bits=0;bits<128;bits++){
  const set=i=>Boolean(bits & 1<<i);
  const k={kind:set(2)?'workspace':'thing',agents:set(1),appliesOnlyBelow:set(3),override:set(5),
    policy:p?{key:reasons[p],by:'admin'}:undefined,
    make:who?{for:audience[who],atLeast:{agents:roles[need],people:roles[need]}}:undefined};
  const refusal=rules.makeRefusalOf(k,roles[r],set(0)?'agents':'people',set(4),set(6));
  if(refusal?.key==='makeNeedsRung')assert.equal(refusal.rung,roles[need]);
  const n=reasons.indexOf(refusal?.key??'');
  assert.ok(n>=0);
  grid+=n.toString(16);
  if(bits===127)grid+='\n';
}
const layers=[];
for(let mask=0;mask<32;mask++){
  const set=i=>Boolean(mask & 1<<i);
  const record=by=>new Map([['test.board',{by}]]);
  const compiled={of:()=>({invalid:set(0)?{by:'pi'}:undefined,make:{rule:set(1)?'none':set(2)?'listed':'all',by:'organization'}})};
  const p=rules.policyRefusalOf({compiled,gates:set(3)?record('admin'):new Map(),locked:set(4)?record('pi'):new Map()},{kind:'test.board'});
  layers.push([p?.key??'',p?.by??''].join('/'));
}
const diff=[];
const base=catalogOf(new Map([[fixtures.Board.name,{value:policy.withFacts(fixtures.Board.info)}]]),new Map(),policy.OPEN_POLICY);
const variants=[base];
for(const by of ['admin','organization','pi']){
  const item=catalogOf(new Map([[fixtures.Board.name,{value:policy.withFacts(fixtures.Board.info)}]]),new Map(),
    policy.now([],{locked:new Map([[fixtures.Board.name,{by}]])}));
  variants.push(item);
  for(const saved of variants)diff.push({left:indices.get(saved),right:indices.get(item),names:[...rules.policyChangesOf(saved,item)]});
}
const out='../hashish/internal/roomroles/testdata/';
for(const [file,data] of [['creation_offers.json',JSON.stringify({revision,catalogs,cases,layers,diff},null,2)+'\n'],['creation_grid.txt',grid]]){
  const path=new URL(out+file,import.meta.url);
  if(mode==='--write')writeFileSync(path,data);
  else assert.ok(readFileSync(path,'utf8')===data,'Creation decision fixture changed: '+file);
}
console.log('Creation offers',revision,cases.length,'callbacks',cases.flatMap(c=>c.steps).length,'steps',catalogs.length,'catalogs');
console.log('Refusals',grid.replaceAll('\n','').length,'combinations,',layers.length,'policy combinations,',diff.length,'policy changes');
