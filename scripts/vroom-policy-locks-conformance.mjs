// Replay the pinned store's lock requests, merge, lookup and test callbacks.
// The board and its role table use Pi's declarations. Only the primitive
// boolean schema, message constructor and clock are local test doubles.
import assert from 'node:assert/strict';
import {readFileSync,writeFileSync} from 'node:fs';
import {source,compile,part,mode,revision} from './vroom-people-conformance.mjs';
import {file,api} from './vroom-workspace-rules.mjs';
import {body,fixtures} from './vroom-creation-rules.mjs';

const path='test/things/policy-locks.test.ts', suite=source(path);
const messages={message:(key,...params)=>({namespace:'pi.things',key,params})};
const sameValue=compile(body(file('world-rows'),'export function sameValue('),{},'sameValue');
const shared={CONFIG_LAYERS:['admin','organization','pi'],messages,sameValue,pointerOf:parts=>'/'+parts.join('/')};
const values=compile(part(file('policy-values'),'export type ValueEntry'),{
  ...shared,checkValue:(type,value)=>type==='boolean' && typeof value==='boolean'?undefined:'bad type'
},'{kindValuesOf,valueEntriesOf}');
const {compilePolicy,sameMessage}=compile(part(file('policy-compile'),'export type RestrictingLayer'),
  {...shared,...values},'{compilePolicy,sameMessage}');
const clock={now:()=>1000};
const requests=compile(part(file('policy-locks'),'export type LockRequest'),
  {Date:clock,sameValue,messages,sameMessage},'{LockRequests,NO_LOCKS,lockChange,NOT_HELD}');
const lockedTable=compile(part(file('locked-table'),'export function lockedTable(','/**\n * Refuses'),{},'lockedTable');
const lookupOf=compile(part(file('lookup'),'const NO_TICKS:', '/** A recorded kind'),{lockedTable},'lookupOf');
const {name,info}=fixtures.Board;
const ticks=Object.entries(info.ticks).map(([name,t])=>({
  name,for:t.for??'all',here:t.here??false,gives:t.gives??[],atLeast:api.reachOf(t.atLeast,name),
}));
const Board={name,info:{...info,table:api.rungTableOf(ticks,name)}};
const cases=[];
const {registered,locking,asked,AT,READ}=compile(part(suite,'const KIND ='),{
  ...requests,compilePolicy,Board,Date:clock,lookupOf,ticksAt:api.ticksAt,assert,bool:()=>'boolean',
  AT:{generation:1,home:'/synthetic',unrestrictable:new Set()},
  describe:(_,fn)=>fn(),it:(title,fn)=>cases.push({title,fn}),
},'{registered,locking,asked,AT,READ}');
assert.equal(cases.length,9);
for(const {title,fn} of cases){
  clock.now=()=>1000;
  await fn({mock:{method:(obj,key,impl)=>{assert.equal(obj,clock);assert.equal(key,'now');clock.now=impl;}}});
  console.log('passed',title);
}
const steps=[];
const req=new requests.LockRequests();
let now=requests.NO_LOCKS;
const sample=(action,next,taken=true)=>{
  const current=next??now, gate=current.gates.get(name), held=current.locked.get(name), entry=gate??held;
  const fields=Object.fromEntries([...(entry?.fields??[])].map(([k,f])=>[k,f.kind==='frozen'?'':JSON.stringify(f.value)]));
  steps.push({action,by:entry?.by??'',state:gate?.kind??(held?'locked':'released'),why:gate?.why?.key??'',
    seed:entry?.seed??'',fields,changed:next!==undefined,taken,...asked(now,current)});
  now=current;
};
for(const layer of ['pi','admin','organization']){
  const kinds=new Map([[name,registered()]]);
  const compiled=compilePolicy([{...locking(true),layer}],AT);
  sample('install',req.install(now,compiled,kinds,false,()=>undefined));
  const serial=req.requests.get(name).serial;
  sample('seed',req.seedMade(now,name,'seed-1'));
  sample('bind',req.bind(now,name,serial,'seed-1',new Map([['on',false]])));
  const read=action=>{const s=req.settle(now,name,serial,READ);sample(action,s.locks,s.taken);};
  read('mismatch');
  read('late');
  sample('retry',req.bind(now,name,serial,'seed-1',new Map([['on',true]])));
  read('match');
  sample('restore',req.install(now,compiled,kinds,true,()=> 'seed-1'));
  sample('remove',req.install(now,compilePolicy([],AT),kinds,false,()=>undefined));
}
const out=new URL('../hashish/testing/testdata/pi-policy-locks.json',import.meta.url);
const text=JSON.stringify({revision,path,cases:cases.map(c=>c.title),steps},null,2)+'\n';
if(mode==='--write')writeFileSync(out,text);
else assert.equal(readFileSync(out,'utf8'),text);
console.log('Policy locks',cases.length,'callbacks',steps.length,'transitions');
