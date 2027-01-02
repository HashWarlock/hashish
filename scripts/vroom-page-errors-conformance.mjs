// Run the original page error store and facet, including the ten upstream
// callbacks. Time, the directory and transport are deterministic test doubles.
// The V server replays the latter over a real loopback Chord connection.
import assert from 'node:assert/strict';
import {evaluate,source,save} from './lib-pinned-roam.mjs';

let now=1000000, revision=0, steps=[], cases=[], setup, teardown, store;
const ids={person:x=>x,session:x=>x};
const callerKey=p=>p.kind+'/'+p.person;
const api={
  assert,ids,callerKey,describe:(_name,run)=>run(),it:(name,run)=>cases.push({name,run}),
  beforeEach:fn=>{setup=fn},before:fn=>{setup=fn},after:fn=>{teardown=fn},
};
class FollowedValue {
  constructor(value){this.value=value}
  set(value){this.value=value;revision++}
}
const shared=source('src/api/v1/shared/page-errors.ts');
const pages=Number(shared.match(/const PAGE_ERROR_PAGES = (\d+)/)[1]);
assert.equal(pages,100);
const original=evaluate(source('src/page-errors-store.ts'),{
  FollowedValue,epochNow:()=>now,PAGE_ERROR_PAGES:pages
},'{PageErrorsStore,KEPT_PER_PLUGIN,REPORTS_PER_MINUTE}');
class Traced extends original.PageErrorsStore {
  logs=[];
  constructor(options){
    super({...options,log:line=>{this.logs.push(line);options.log(line)}});
    store=this;
  }
  report({by,name,owner,key},report){
    super.report({by,name,owner,key},report);
    steps.push({person:by.person,name,owner,now,report,revision});
  }
  published(change){
    super.published(change);
    steps.push({change,revision});
  }
}
const snapshot=name=>({name,steps:[...steps],view:store.followed.value,logs:[...store.logs]});
evaluate(source('test/page-errors-store.test.ts'),{...api,...original,PageErrorsStore:Traced});
const traces=[];
for(const {name,run} of cases){
  now=1000000;revision=0;steps=[];
  setup();
  await run({mock:{timers:{enable:options=>{now=options.now},tick:ms=>{now+=ms}}}});
  traces.push(snapshot(name));
}
assert.equal(traces.length,7);

const PageErrors={}, OwnerAccess={};
const {pageErrorsFacet}=evaluate(source('src/page-errors-server.ts'),{
  PageErrors,OwnerAccess,callerKey,callerOfPrincipal:p=>({kind:p.kind,person:p.person}),
  defineFacet:fn=>fn,constant:x=>x,allow:data=>({data}),deny:()=>({denied:true})
},'{pageErrorsFacet}');
now=1000000;revision=0;steps=[];cases=[];
const owners=new Set(['anna']);
const pageErrors=[];
const serverStore=new Traced({position:()=>undefined,nameOf:()=>undefined,log:line=>pageErrors.push(line)});
const facet=pageErrorsFacet(serverStore)({serve:(protocol,serve,{admit})=>{
  assert.equal(protocol,PageErrors);
  return {serve,admit};
}});
const server={
  pageErrors,errors:[],close:()=>{},
  host:{registry:()=>({value:{plugins:{pageErrors:()=>serverStore.followed}}})},
  client:who=>({root:run=>run({get:protocol=>{
    assert.equal(protocol,PageErrors);
    const grant=facet.admit({},who,{
      get:(key,args)=>{
        assert.equal(key,OwnerAccess);
        assert.equal(args.callerKey,callerKey(who));
        return {owner:owners.has(who.person)};
      },derive:(values,fn)=>fn(values)
    });
    if(grant.denied)return {report:async report=>{
      steps.push({worker:who.session,report,revision});
      throw Object.assign(new Error('denied'),{code:'forbidden'});
    }};
    return facet.serve({},who,grant.data);
  }})})
};
const person=(_server,{name})=>({kind:'person',person:name.toLowerCase(),name});
evaluate(source('test/page-errors-server.test.ts'),{
  ...api,context:{},PageErrors,ServerRuntime:{},person,owner:()=>person(server,{name:'Anna'}),
  isChordError:(e,code)=>e.code===code,recording:()=>({values:[]}),onlyBuiltIns:()=>[],
  testServer:()=>server,thingsStore:()=>({setOwner:({person,owner})=>{
    assert.equal(owner,true); owners.add(person); steps.push({promote:person,revision});
  }})
});
await setup();
for(const {run} of cases)await run();
await teardown();
assert.equal(cases.length,3);
save('testing/testdata/pi-page-errors.json',{traces,server:{...snapshot('pi.page-errors'),cases:cases.map(x=>x.name)}});
console.log('Page errors match 7 store cases and 3 facet cases at the pinned Pi revision.');
