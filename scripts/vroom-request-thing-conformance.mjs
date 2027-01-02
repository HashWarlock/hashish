// Run each pinned Make callback, including its own gates and failure cuts.
// Production decisions come from the pin. Only host plumbing, time, and the
// commit/reopen boundaries are supplied by the synthetic world below.
import assert from 'node:assert/strict';
import {mock} from 'node:test';
import {readFileSync,writeFileSync} from 'node:fs';
import {world,part,compile,source,mode,revision} from './vroom-people-conformance.mjs';
import {forbidden} from './vroom-workspace-rules.mjs';
import {ThingRequest,ThingRequestForm,RequestStore,reference} from './vroom-request-adapter.mjs';
import {maker,fixtureBindings,targetGrid} from './vroom-make-adapter.mjs';
import {admit,allowed,project} from './vroom-session-delivery-adapter.mjs';
const raw=source('test/things/request-thing.test.ts'),start=1735689600000,cases=[];
const Things={},Request={},SessionRequests={},SessionRequestWrites={},Workspace={},context={},id=x=>x;
const key=e=>e.details?.message?.key;
const failure=e=>{
  if(key(e))return e.code+'/'+key(e);
  for(const [test,code] of [
    [/Invalid prefill/,'invalid/makePrefill'],[/no thing kind or interface/,'invalid/makeTarget'],
    [/does not match the requested thing/,'invalid/makeChoice'],[/input of test.request-thing/,'invalid/makeInput'],
    [/fixture making failed/,'makingFailed'],[/fixture Make write failed/,'writeFailed'],
  ])if(test.test(e.message))return code;
  throw e;
};

async function run(index){
  const f=await world(),{tx,store,rows,record}=f;
  const registry={kinds:new Map(),faces:new Map(),hooks:new Map()};
  let now=start,tail=Promise.resolve(),checks=[];
  const fixture=maker(f,()=>now,registry);
  const api=reference(f,()=>now,undefined,{start:()=>{}},{},fixture.lookup);
  const {requests,tx:db}=api;
  const ownTables=['things','places','roles'];
  for(const method of ['put','get','update','delete']){
    const original=db[method];
    db[method]=(table,...args)=>(ownTables.includes(table)?tx[method]:original)(table,...args);
  }
  db.check=fn=>checks.push(fn);
  function write(fn){
    const turn=tail.then(async()=>{
      const saved=api.checkpoint(),items=new Map(ownTables.map(name=>[name,rows(name)]));
      checks=[];
      try{
        const result=await fn(db);
        for(const check of checks)check();
        return result;
      }catch(e){
        api.restore(saved);
        for(const [name,snapshot] of items){
          for(const row of rows(name))tx.delete(name,row);
          for(const row of snapshot)tx.put(name,row);
        }
        throw e;
      }
    });
    tail=turn.catch(()=>{});
    return turn;
  }
  const underway=new Map(),effects=new Map();
  const make=fixture.bind(api,write,(item,effect)=>effects.set(item,effect));
  async function step(method,args,fn){
    const at=now;
    const note=(value,refused=false)=>{
      const meta=at===now?args:{...args,commitAt:now};
      return record(method,meta,value,refused);
    };
    try{return note(await fn());}
    catch(e){note(failure(e),true);throw e;}
  }
  store.pi='pi';
  tx.put('workspaces',{workspace:'pi',name:'Root',kind:'pi.things.pi',parent:'',path:['pi'],pathText:'pi/',private:false,archivedAt:0});
  store.makeWorkspace=async args=>{
    const workspace=f.mint(),parent=tx.get('workspaces',{workspace:args.workspace});
    tx.put('workspaces',{workspace,kind:args.kind,name:args.name,parent:args.workspace,
      path:[...parent.path,workspace],pathText:parent.pathText+workspace+'/',private:false,archivedAt:0});
    if(args.kind==='test.session')await f.roleOps.systemRow(tx,{kind:'own-agents',session:workspace});
    return record('makeWorkspace',args,workspace);
  };
  store.placeOf=async thing=>record('placeOf',{thing},tx.get('places',{thing}));
  store.thing=async thing=>{
    const {name,madeBy}=tx.get('things',{thing});
    return record('thing',{thing},{name,madeBy});
  };
  store.rolesAt=async thing=>record('rolesAt',{thing},rows('roles').filter(r=>r.at===thing).map(({party,role})=>({party,role})));
  function observe(table){
    switch(table){
      case 'things':return record('observe',{table},rows(table).map(({thing,kind})=>({thing,kind})));
      case 'requests':{
        const list=record('observe',{table},api.list(table).map(({request,workspace,session,origin,input})=>({request,workspace,session,origin,input})));
        return list.map(r=>({...r,input:JSON.stringify(r.input),origin:JSON.stringify(r.origin)}));
      }
      case 'request-conversations':
        return record('observe',{table},api.list('conversations').map(({request,conversation,toolCall,card,delivery})=>({request,conversation,toolCall,card,delivery})));
      default:assert.fail(table);
    }
  }
  function ctx(principal){
    const person=principal.person;
    return {get:async(ref,params)=>{
      if(ref===Things)return {raise:args=>step('raiseAsServer',args,()=>write(()=>api.raise(args)))};
      if(ref===Workspace){
        assert.ok(api.rights(params.workspace,principal).request);
        return {granted:new Set(['request']),raise:args=>step('raiseAsPerson',{...params,person,args},()=>write(()=>api.raise({...args,...params,by:{kind:'person',person}})))};
      }
      if(ref===Request){
        const {request}=params;
        await step('holdRequest',{principal,request},async()=>{
          if(principal.kind!=='person')throw forbidden('not given');
          await requests.read(db,request,person);return true;
        });
        const can=()=>record('respondRight',{request,person},api.allowed(request,person).respond);
        return {
          get granted(){return new Set(can()?['respond','view']:['view']);},
          read:()=>step('read',{request,person},async()=>project(await requests.read(db,request,person),async()=>false)),
          decline:args=>step('decline',{person,request,args},()=>write(()=>requests.decline(db,request,person,args.why))),
          get answer(){if(!can())return;
            return async args=>{
              const input={person,request,args},token=request+'/'+person;
              const state={input};underway.set(token,state);
              try{
                return await step('answer',input,async()=>{
                  const plan=await requests.answer(db,request,person,args.answer);
                  assert.equal(plan.kind,'make');
                  return make(plan,request,person);
                });
              }finally{
                underway.delete(token);
                if(state.thing)record('effect',{thing:state.thing},effects.get(state.thing));
              }
            };
          },
        };
      }
      assert.ok(ref===SessionRequestWrites||ref===SessionRequests);
      assert.ok(admit(params,principal));
      const {session}=params;
      if(ref===SessionRequests)return {read:args=>step('readWorker',{session,args},()=>requests.readSession(db,session,args.request))};
      return {raise:async args=>{
        const value=await step('raiseWorker',{session,args},()=>write(()=>{
          assert.ok(allowed(api.roles,session,args));
          return api.raiseSession(session,args);
        }));
        // Drain a due deadline on the worker wake before polling the view.
        if(api.list('requests').some(r=>!r.outcome&&r.expiresAt<=now)){
          await write(()=>api.expire());record('expire',{});
        }
        return value;
      }};
    }};
  }
  const host={get:ctx({kind:'server'}).get,root:(fn,_,opts)=>fn(ctx(opts.principal))};
  async function install(facet){
    for(const m of Object.values(registry))m.clear();
    await facet(registry);
    for(const {value:hooks} of registry.hooks.values()){
      const hook=hooks.makingThing;
      if(hook)hooks.makingThing=(input,context)=>{
        const state=[...underway.values()].find(s=>s.input.person===input.by.person);
        assert.ok(state);state.thing=input.thing;
        record('prepare',state.input,input.thing);
        return hook(input,context);
      };
    }
  }
  async function open(_,facets,opts){
    for(const {facet} of facets)await install(facet);
    if(opts)record('reopen',{});
    return {host,rows:observe,path:'fixture',close:async()=>{},stop:async()=>{},
      reload:async(_name,_,facet)=>{await install(facet);record('reload',{});}};
  }
  const callbacks=[],after=[];
  const form={};
  for(const method of ['inputAt','answerAt'])form[method]=(value,version)=>record(method,{value,version},ThingRequestForm[method](value,version));
  compile(part(raw,'const kinds ='),{
    ...fixtureBindings,Things,Request,SessionRequests,SessionRequestWrites,Workspace,context,assert,
    ids:{kind:id},world:open,thingsStore:async()=>store,sessionOf:id,defineFacet:id,
    ThingRequest,ThingRequestForm:form,RequestStore,TreeWrites:fixture.TreeWrites,
    Board:{name:'test.board'},TestSession:{name:'test.session'},TestArea:{name:'test.area'},
    withTicks:(held,...ticks)=>ticks.every(tick=>held.granted.has(tick))?held:undefined,
    refused:(promise,code,why)=>assert.rejects(promise,e=>e.code===code&&(!why||key(e)===why)),
    eventually:async(fn,ok=x=>x)=>{
      for(let n=0;n<5;n++){
        await tail;
        const value=await fn();if(ok(value))return value;
        if(n===0){await write(()=>api.expire());record('expire',{});}
      }
      throw Error('unsettled');
    },
    it:(title,action)=>callbacks.push({title,action}),describe:(_,register)=>register(),
  },'null');
  assert.equal(callbacks.length,14);
  const {title,action}=callbacks[index];
  const line=raw.split('\n').findIndex(x=>x.includes(title))+1;
  assert.ok(line);
  try{
    await action({after:fn=>after.push(fn),mock:{method:(o,k,fn)=>{
      if(o!==Date)return mock.method(o,k,fn);
      assert.equal(k,'now');now=fn();
    }}});
    await tail;
    for(const fn of after)await fn();
  }catch(e){
    console.error('callback',index+1,'line',line,title);
    console.error('last steps',f.steps.slice(-4).map(s=>s.method+' '+s.answer?.slice(0,75)));
    throw e;
  }finally{mock.restoreAll();}
  const minted=[f.minted[0]];
  for(const s of f.steps){
    if(!s.refused&&['createPerson','makeWorkspace','raiseWorker','prepare','answer'].includes(s.method)){
      const result=JSON.parse(s.answer),value=result.result?.thing??result.request??result;
      if(!minted.includes(value))minted.push(value);
    }
    s.minted=minted.length;
  }
  cases.push({title,line,minted,steps:f.steps});
}
for(let i=0;i<14;i++)await run(i);
const target=new URL('../hashish/testing/testdata/request_thing.json',import.meta.url);
const data=JSON.stringify({revision,start,cases},null,2)+'\n';
if(mode==='--write')writeFileSync(target,data);
else assert.equal(readFileSync(target,'utf8'),data);
const steps=cases.flatMap(c=>c.steps);
console.log('Make requests',revision,cases.length,'callbacks',steps.length,'steps',steps.filter(s=>s.refused).length,'refusals');

const grid=targetGrid();
const expected=new URL('../hashish/testing/testdata/make_targets.txt',import.meta.url);
if(mode==='--write')writeFileSync(expected,grid);
else assert.equal(readFileSync(expected,'utf8'),grid);
console.log('Make target transitions',grid.trim().split('\n').length);
