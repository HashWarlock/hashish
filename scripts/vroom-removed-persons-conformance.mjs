// Execute the pinned job, crash gate, contributors and four original tests.
// The synthetic host controls only membership, delivery time and the store.
import assert from 'node:assert/strict';
import {evaluate,source,save} from './lib-pinned-roam.mjs';

const tick=()=>new Promise(resolve=>setImmediate(resolve));
const until=async(ref,ok)=>{
  for(let i=0;i<200;i++){if(ok(ref.value))return ref.value;await tick();}
  throw new Error('Timed out waiting for contributed step');
};
const eventually=async(read,ok)=>until({get value(){return read()}},ok);
const cases=[], results=[];
let setup,cleanup,observed;
const obj=x=>x, blank=()=>({});
const mod=evaluate(source('src/things/jobs.ts')+'\n'+source('src/things/persons-removed.ts'),{
  arr:obj,obj,opt:obj,int:blank,str:blank,bool:blank,PersonId:{},until,
  thingsPlugin:{document:(_,x)=>x,job:(name,x)=>({name:'pi.things.'+name,...x})},
  sleep:async delay=>{observed.delays.push(delay);await tick()},
  reportError:what=>observed.reports.push(what),
},'{servePersonsRemoved,stepsByContributor,PersonsRemovedJob,passCrashGate,sameValues,retrying}');
assert.equal(mod.PersonsRemovedJob.name,'pi.things.sign-out');
assert.equal(mod.PersonsRemovedJob.persist.resume,'rerun');

const steps=()=>({value:new Map()});
const job=(table)=>{
  let definition;
  const api=mod.servePersonsRemoved({job:(record,body)=>{
    assert.equal(record,mod.PersonsRemovedJob);definition=body;return record;
  }},{steps:table,incarnation:()=>'here'});
  return {api,definition};
};
function ctx(){
  const value={attempts:0};
  return {incarnation:'here',abortSignal:new AbortController().signal,state:{value,change:async apply=>apply(value)}};
}
const world=async()=>{
  const table=steps(), {api,definition}=job(table);
  let running=0,issued=0;
  const pending=[];
  const tx={start:(record,args)=>{
    assert.equal(record,mod.PersonsRemovedJob);
    ++running;
    pending.push(definition.run(args,ctx()).then(()=>--running));
  }};
  const store={
    workspaces:{children:{page:async()=>({items:[{workspace:'pi'}]})}},
    createPerson:async()=>`guest-${++issued}`,
    setRole:async()=>{},
    deleteEverythingFrom:async()=>api.removedIn(tx,[`guest-${issued}`]),
  };
  return {
    host:{get:async()=>store},
    runs:name=>{assert.equal(name,'pi.things.sign-out');return running},
    reload:async(plugin,_,facet)=>{
      const entries=[...table.value.values()].filter(x=>x.plugin!==plugin);
      facet({}, {contribute:(_,fn)=>entries.push({plugin,value:async(people,context)=>{
        observed.calls.push([plugin,people.join(',')]);
        return fn(people,context);
      }})});
      table.value=mod.stepsByContributor(entries.sort((a,b)=>a.plugin.localeCompare(b.plugin)));
    },
    close:async()=>{await Promise.all(pending);assert.equal(running,0)},
  };
};
evaluate(source('test/things/persons-removed.test.ts'),{
  assert,world,eventually,context:{},ids:{thing:obj},ThingsStore:{},PersonsRemoved:{},NO_PARENT:'',
  defineFacet:obj,describe:(_,run)=>run(),it:(name,run)=>cases.push({name,run}),
  beforeEach:fn=>setup=fn,afterEach:fn=>cleanup=fn,console:{}
});
assert.equal(cases.length,4);
for(const {name,run} of cases){
  observed={name,calls:[],delays:[],reports:[]};
  await setup();
  await run({mock:{method:()=>({mock:{get calls(){return observed.reports.map(x=>({arguments:[x]}))}}})}});
  await cleanup();
  results.push(observed);
}

// Replay the chained run with a new wrapper around the same function,
// then new code. A rerun after passage must not block a second time.
observed={delays:[],reports:[]};
const registered=value=>mod.stepsByContributor([{plugin:'sample',type:'logout',value}]);
let calls=0;
const step=async()=>{++calls};
const table={value:registered(step)};
const {definition}=job(table);
let next;
definition.finish({kind:'failed',error:{kind:'restart_limit'},args:{persons:['guest']}},
  {start:(record,args)=>{assert.equal(record,mod.PersonsRemovedJob);next=args}});
assert.equal(next.crashedIn,'here');
const context=ctx();
const waiting=definition.run(next,context);
await tick();
const gate=[calls];
table.value=registered(step);
await tick();
gate.push(calls);
table.value=registered(async()=>{++calls});
await waiting;
gate.push(calls);
await definition.run(next,context);
gate.push(calls);
assert.deepEqual(gate,[0,0,1,2]);
let failed=0;
await mod.retrying('synthetic cleanup',async()=>{if(++failed<=9) throw new Error('try again')},ctx());
save('testing/testdata/pi-removed-persons.json',{cases:results,gate,delays:observed.delays});
console.log(results.length,'pinned removed-person tests, crash gate',gate,'retry delays',observed.delays);
