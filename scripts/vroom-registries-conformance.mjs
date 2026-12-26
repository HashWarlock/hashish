// Real Pi registry records, native sources, derives and synchronous observers.
// Only the host lifecycle and clock are supplied by this offline comparison.
import assert from 'node:assert/strict';
import {readFileSync,writeFileSync} from 'node:fs';
import {storeReference} from './vroom-store-reference.mjs';

const [repo,mode]=process.argv.slice(2);
assert.ok(repo && ['--check','--write'].includes(mode) && process.argv.length===4);
const {revision,context,Batch,WritableSource,Derive,defineRegistry,keyedEntries,orderedEntries,
  RegistryRecord,RegistryContribution}=await storeReference(repo,{registries:true});
const errors=[];
const batch=new Batch(e=>errors.push(e.kind),context.telemetry.metrics);
const commit=f=>batch.commit(f,context);
const writable=x=>new WritableSource(x,{context,assertUsable(){}},batch);
const derive=(sources,compute)=>{
  const d=new Derive(sources,compute,batch);
  d.attach(x=>x,()=>errors.push('derive_failed'));
  return d;
};
const record=(name,report)=>new RegistryRecord(name,batch,report,{stop(){}});
const add=(r,plugin,type,version,content)=>{
  const c=new RegistryContribution(r,{plugin,type},version,content);
  commit(()=>r.add(c));
  return c;
};
const token=defineRegistry('app.release',{version:3});
for(const version of [0,-1,1.5,2**53])assert.throws(()=>defineRegistry(token.name,{version}));
assert.throws(()=>defineRegistry('Bad.Name',{version:1}));
const reports=[],calls=[];
const registry=record(token.name,e=>reports.push(e));
const late=writable({routes:{'/x':'two'},items:[{name:'second',order:1}]});
const lateEntry=add(registry,'@b/two','b.store',3,{kind:'native',source:late});
const facet={routes:{'/x':'one','/y':'one'},items:[{name:'late',order:1},{name:'first',order:0}]};
const early=add(registry,'@a/one',undefined,3,{kind:'plain',value:facet});
const legacy=writable({old:'old'});
add(registry,'@a/one','a.store',2,{kind:'native',source:legacy});
add(registry,'@c/three',undefined,4,{kind:'plain',value:{}});
add(registry,'@d/four',undefined,1,{kind:'plain',value:{}});
let composes=0,upgrades=0,projections=0;
const provider={
  compose:(table,{report})=>{
    composes++;
    return {table,keyed:[...keyedEntries(table,x=>x.routes,report)],
      ordered:orderedEntries(table,x=>x.items,x=>x.order)};
  },
  accepts:{2:{contribution:x=>{upgrades++;return {routes:{'/old':x.old}}},
    value:current=>{projections++;return current.table.map(e=>e.plugin).join(',')}}},
};
registry.serve(3,provider);
registry.composeServed();
const source=registry.value(3),old=registry.value(2),releaseOld=old.read();
const observe=source.observe({advance:c=>calls.push(c.value.table.map(e=>e.plugin)),end:e=>errors.push(e.kind)},context);
function snapshot(){
  const value=source.value,projected=old.value;
  assert.equal(old.value,projected);
  return {value,projected,composes,upgrades,projections,reports:reports.splice(0),calls:calls.splice(0)};
}
const snapshots=[snapshot()];
commit(()=>{legacy.set({old:'new'});late.set({routes:{'/x':'new'},items:[{name:'check',order:0}]})});
snapshots.push(snapshot());
commit(()=>registry.remove(early));
snapshots.push(snapshot());
commit(()=>registry.remove(early));
snapshots.push(snapshot());
const replacement=add(registry,'@a/one',undefined,3,{kind:'plain',value:facet});
snapshots.push(snapshot());
observe.detach();
commit(()=>registry.remove(lateEntry));
snapshots.push(snapshot());
commit(()=>registry.remove(replacement));
snapshots.push(snapshot());
releaseOld();
registry.close();

// Compose failures retain a usable fallback only while the inputs remain.
const failureReports=[],outcomes=[];
const failing=record('app.failure',e=>failureReports.push(e.kind));
const unstable=writable(1);
const part=add(failing,'@a/one',undefined,1,{kind:'native',source:unstable});
const second=writable(2);
add(failing,'@b/two',undefined,1,{kind:'native',source:second});
failing.serve(1,{compose:table=>{
  if(table.some(e=>e.value<0))throw Error('failed');
  return table.reduce((n,e)=>n+e.value,0);
}});
failing.composeServed();
function sample(){
  const start=failing.start();
  outcomes.push([start.kind,start.kind==='value'?start.value:start.last?.value??null]);
}
sample();second.set(-1);sample();second.set(-2);sample();
commit(()=>failing.remove(part));sample();
second.set(3);sample();second.set(-1);sample();
failing.unserve();sample();failing.close();

// A diamond of derives, two simultaneous inputs, failure, recovery and unsubscribe.
const left=writable(2),right=writable(3);
const sum=derive([left,right],([a,b])=>a+b);
const product=derive([left,right],([a,b])=>a*b);
let computes=0;
const status=derive([sum,product],([total,cost])=>{
  computes++;
  if(total<0)throw Error('negative');
  return [total,cost];
});
const initial=status.value;
const events=[];
const listener={advance:c=>events.push(c.kind==='value'?[c.kind,c.value]:[c.kind]),end:()=>errors.push('ended')};
status.subscribe(listener);
for(const [a,b] of [[4,5],[4,5],[5,4],[-10,2],[-11,2],[5,4]]) commit(()=>{left.set(a);right.set(b)});
status.unsubscribe(listener);
commit(()=>{left.set(7);right.set(8)});
const beforeRead=computes,final=status.value;
const result={revision,token,snapshots,outcomes,failureReports,
  reactive:{initial,events,beforeRead,final,computes,errors}};
const path=new URL('../hashish/internal/chord/testdata/pi-registries.json',import.meta.url);
const text=JSON.stringify(result,null,2)+'\n';
if(mode==='--write')writeFileSync(path,text);
else assert.equal(readFileSync(path,'utf8'),text);
console.log('Pi registry contributions, projections, withdrawals and reactive batches match');
