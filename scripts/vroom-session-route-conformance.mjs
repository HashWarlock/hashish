// The route and access suites run their own pinned assertions. Pi supplies the
// role walk, tick closure, caller keys and admission. Fixtures below replace
// the store transport, keyed query delivery, clock and worker launch.
import assert from 'node:assert/strict';
import {evaluate,source,save} from './lib-pinned-roam.mjs';
import {part,world} from './vroom-people-conformance.mjs';
import {api,forbidden} from './vroom-workspace-rules.mjs';

const id=x=>x, ids={plugin:id,session:id}, context={}, within=id;
const snippet=(path,fn)=>part(source(path),'export function '+fn,'\n}\n')+'\n}';
const callerKey=evaluate(snippet('src/app.ts','callerKey('),{},'callerKey');
const AgentKind={name:'pi.sessions.agent'},SessionWorkspace={name:'test.session'},Place={name:'test.area'};
const AgentStore={},WorkspaceKindOf={},Gives={},SessionAccess={},WorkerRefusals={},WorkerRuntime={};
const SessionOf={}, Probe={}, constant=value=>({value}), watch=read=>({get value(){return read();}});
const derive=(sources,fn)=>watch(()=>fn(sources.map(x=>x.value)));
const allow=value=>({allowed:true,value}), deny=(message,reason)=>({allowed:false,message,reason});
const scope={callerKey,constant,allow,deny,forbidden,AgentKind,SessionWorkspace,SessionAccess,SessionOf,
  WorkspaceKindOf,Gives,WorkerRuntime,WorkerRefusals,AgentStore,NO_AGENT_THING:'',ticksOf:names=>names.map(name=>({name}))};
const body=part(source('plugins/sessions/session-access.ts'),'export function serveSessionAccess','/**\n * Admits a person');
const {serveSessionAccess,mayAsk,admitRoute,admitBySessionAccess}=evaluate([
  body,snippet('src/server.ts','admitRoute('),
  snippet('src/api/v1/worker/admit-by-session-access.ts','admitBySessionAccess<')
].join('\n'),scope,'{serveSessionAccess,mayAsk,admitRoute,admitBySessionAccess}');
const declaration=part(source('plugins/sessions/contract.ts'),'export const AgentKind =','\n});');
const ticks=evaluate('const agent={'+declaration.slice(declaration.indexOf('\n\tticks:'))+'};',
  {viewer:'viewer',participant:'participant',editor:'editor',messages:{message:id}},'agent.ticks');
assert.deepEqual(Object.keys(ticks),['read','send','stop','configure','archive','spawn']);
const table=api.rungTableOf(Object.entries(ticks).map(([name,t])=>({name,for:t.for,here:false,
  gives:t.gives??[],atLeast:api.reachOf(t.atLeast,name)})),AgentKind.name);
const levels=['none','viewer','participant','editor','admin'];
const grants=levels.flatMap((role,rank)=>['people','agents'].map(audience=>({rank,worker:audience==='agents',
  ticks:api.ticksOfRole(table,{role,extras:[]},audience)})));

// Cross product includes a refused worker with and without an answer,
// a server, and both same-session and cross-session worker identities.
const declared=['send','unused','read','configure'];
const checks=[];
for(const principal of [{kind:'server'},{kind:'worker',session:'s'},{kind:'worker',session:'x'},
    {kind:'person',person:'a',signIn:'1'},{kind:'person',person:'b',signIn:'2'}]){
  for(const {rank,ticks} of grants.filter(g=>!g.worker))for(const refused of [false,true]){
    const session='s',key=callerKey(principal),own=principal.session===session;
    const self={derive,registry:k=>constant(k===WorkerRuntime?{session}:refused?{s:'off'}:{}),
      get(k,p){assert.equal(k,SessionAccess);assert.deepEqual(p,{session,callerKey:key});
        return {answer:constant(rank?{agentThing:'a1',ticks}:null)};}};
    let ask=true;
    try{mayAsk(principal,session,'person:a');}catch(e){assert.equal(e.code,'forbidden');ask=false;}
    const route=admitRoute(principal,{params:{session}},self).value;
    const object=admitBySessionAccess(declared)({},principal,self).value;
    checks.push({kind:{person:1,worker:2,server:3}[principal.kind],key,own,ask,rank,refused,
      decision:route.allowed?1:route.reason?2:0,granted:object.value?.granted??[]});
  }
}

const makesOf=evaluate([
  part(source('src/things/rungs.ts'),'export const RUNGS =',';')+';',
  snippet('src/things/rungs.ts','reaches('),
  part(source('src/things/rungs.ts'),'function rankOf(','\n}\n')+'\n}',
  snippet('src/things/declaration.ts','covers('),
  snippet('src/things/makes.ts','makeRefusalOf('),
  snippet('src/things/makes.ts','makesOf(')
].join('\n'),{NO_MAKES:[]},'makesOf');
const cases=[],tests=[],by={kind:'plugin',plugin:'test.maker'};
let cleanup, current;
const until=async (ref,ok)=>{const value=ref.value;assert.ok(ok(value));return value;};
const suite={assert,ids,context,within,until,Probe,AgentStore,SessionWorkspace,SessionAccess,sessionOf:id,
  isChordError:e=>e.code==='forbidden',thingsStore:async()=>current.store,topology:async()=>current.topology,
  describe:(_,fn)=>fn(),it:(title,fn)=>tests.push({title,fn}),afterEach:fn=>{cleanup=fn;}};
evaluate(source('plugins/sessions/test/route.test.ts'),suite);
assert.equal(tests.length,3);
const workspaceSuite=source('test/sessions-server.ts');
const Workspace={},One={name:'test.defaults'},Board={name:'test.board'},ONE_FACET={};
const {holding,workspaceMethods}=evaluate(part(workspaceSuite,'export function onWorkspace<','/** The ticks and members'),
  {Workspace},'{holding:onWorkspace,workspaceMethods}');
const accessTests=part(source('plugins/sessions/test/session-access.test.ts'),'function asking<');
const runAccess=evaluate('let s;\n'+accessTests,{...suite,callerKey,Place,BY:by,holding,Workspace,
  One,Board,ONE_FACET,collected:api.collected,workspaceMethods:ref=>ref.list(),
  sessionsServer:async(_,facets)=>{assert.deepEqual(facets,[ONE_FACET]);current.one=true;return current;}
},'value=>{s=value;}');
assert.equal(tests.length,9);

async function setup(){
  const f=await world(),{tx,store,record}=f, workers=new Map(), agents=new Map(), servers=new Map();
  const root='pi',row=workspace=>tx.get('workspaces',{workspace});
  tx.put('workspaces',{workspace:root,parent:'',path:[root],private:false});
  store.pi=root;
  store.makeWorkspace=async args=>{
    const workspace=f.mint(),path=[...row(args.workspace).path,workspace];
    tx.put('workspaces',{workspace,path,parent:args.workspace,name:args.name,kind:args.kind,private:args.input.shared===false});
    record('makeWorkspace',args,workspace);
    if(args.kind===SessionWorkspace.name){
      const agent=f.mint();
      agents.set(workspace,agent);
      record('agent',{session:workspace},agent);
    }
    return workspace;
  };
  store.setArchived=async args=>{
    row(args.workspace).archived=args.archived;
    record('setArchived',args);
  };
  const grants={row:(at,partyKey)=>tx.get('roles',{at,partyKey}),elevated:()=>false};
  const who=person=>({own:api.partyKey({kind:'person',person}),audience:'people',
    groups:f.allMemberships().filter(x=>x.person===person).map(x=>'group/'+x.group)});
  const walk=at=>row(at).path.map(at=>({at,private:row(at).private})).reverse();
  const access=new api.Own({reads:{workspaces:{get:({workspace})=>row(workspace)}},
    roleAt:(p,at)=>api.roleAt(p,walk(at),grants)});
  function answers(session,key){
    if(!agents.has(session))return {};
    const agent=agents.get(session);
    const actor=who(key.slice('person:'.length));
    const role=api.roleAt(actor,api.homeWalkOf(agent,walk(session)),grants);
    const side=api.thingSideOf(role,[grants.row(agent,actor.own)].filter(Boolean));
    const result=api.thingRole(side,{kind:'home'});
    const ticks=api.ticksOfRole(table,result,'people');
    return ticks.length?{[agent]:{kind:AgentKind.name,depth:0,ticks}}:{};
  }
  serveSessionAccess({serve:(name,fn)=>servers.set(name,fn)});
  const sessions=new Map();
  let queries=0;
  const self={derive,registry:()=>constant({}),liveQuery:(_,p)=>{
    queries++;
    return watch(()=>({rows:[{agentThing:agents.get(p.session)}]}));
  },
    get(k,p){
      if(k===WorkspaceKindOf)return {kind:watch(()=>row(p.workspace)?.archived?'':row(p.workspace)?.kind)};
      if(k===AgentStore)return {desired:{ofSession:{}}};
      if(k===Gives)return {answers:watch(()=>answers(p.workspace,p.callerKey))};
      if(k===SessionOf){
        if(!sessions.has(p.session))sessions.set(p.session,servers.get(k)(p,self));
        return sessions.get(p.session);
      }
      assert.equal(k,SessionAccess);
      return servers.get(k)(p,{kind:'server'},self);
    }};
  const server={root:fn=>fn({get:async()=>({agents:{ofSession:{page:async({session})=>({items:[{agentThing:agents.get(session)}]})}}})})};
  const topology={server,workers,close:()=>{},client:async principal=>({get:async(type,params)=>{
    assert.equal(type,Probe);
    const route=admitRoute(principal,{params},self);
    const args={session:params.session,principal};
    const yes=route.value.allowed;
    if(yes)workers.set(params.session,{});
    record('probe',args,yes,!yes);
    if(!yes)throw forbidden('denied');
    return {state:watch(()=>{
      const kind=route.value.allowed?'live':'failed';
      record('state',args,kind);
      return {kind};
    })};
  }})};
  // Bind the method names from Pi's workspace tick declaration. The board
  // accepts repeated makes. Test One uses the V fixture's single-slot kind.
  const boards=new Map();
  function workspaceRef(principal,workspace){
    const person=principal.person,base={person,workspace};
    const granted=access.ownAnswer(workspace,workspace,who(person)).ticks;
    const names=new Set(granted.flatMap(t=>api.methods[t]?.gives??[]));
    const ref={state:constant({kind:'live'}),list:()=>record('methods',base,workspaceMethods(ref))};
    for(const name of names)ref[name]=async args=>{
      const input={...base,op:name,input:args};
      if(name==='moveThing'&&!granted.includes('share')){
        record('edit',input,null,true);
        throw forbidden('no Move');
      }
      if(name==='setName')row(workspace).name=args.name;
      else if(name==='renameThing')boards.get(args.thing).name=args.name;
      else if(name==='removeThing')assert.ok(boards.delete(args.thing));
      else throw Error('unexpected action '+name);
      record('edit',input);
    };
    const kind=current.one?One:Board;
    const catalog={workspaceKind:()=>({leaf:true}),kinds:[{...kind,kind:'thing',override:current.one,
      make:{for:'all',atLeast:{people:'editor',agents:'editor'}}}]};
    const available=()=>makesOf(catalog,SessionWorkspace.name,api.roleAt(who(person),walk(workspace),grants).role,
      'people',name=>[...boards.values()].some(b=>b.workspace===workspace&&b.kind===name));
    if(available().length)ref.makeThing=async args=>{
      assert.ok(available().includes(args.kind));
      const thing=f.mint();
      boards.set(thing,{...args,workspace});
      record('edit',{...base,op:'makeThing',input:args},thing);
      if(!available().length){
        delete ref.makeThing;
        record('methods',base,workspaceMethods(ref));
      }
      return {thing};
    };
    return ref;
  }
  const host={root:async(fn,_,{principal})=>fn({get:async(k,params)=>{
    if(k===Workspace)return workspaceRef(principal,params.workspace);
    assert.equal(k,SessionAccess);
    const args={principal,...params};
    let ref;
    try{ref=servers.get(k)(params,principal,self).answer;}
    catch(e){assert.equal(e.code,'forbidden');record('ask',args,null,true);throw e;}
    record('ask',args,ref.value);
    return {answer:watch(()=>record('answer',args,ref.value))};
  }})};
  store.setPrivate=async args=>{
    row(args.workspace).private=args.private;
    record('setPrivate',args);
  };
  const n={pi:root,host,things:store,world:{
    count:name=>{assert.equal(name,'chord.query.runs');return record('queries',{},queries);},
    rows:table=>{assert.equal(table,'workspaces');return f.rows(table);}
  },granted:async(principal,session,agent)=>{
    const args={session,callerKey:callerKey(principal)};
    const result=answers(session,args.callerKey)[agent];
    if(!result){record('granted',args,null,true);throw forbidden('no access');}
    return record('granted',args,[...new Set(result.ticks.flatMap(t=>[t,...(ticks[t].gives??[])]))].sort());
  },person:async(name,workspace=root)=>{
    const person=await store.createPerson({name,madeBy:by});
    await store.setRole({workspace,party:{kind:'person',person},role:'editor',source:by,by});
    return {kind:'person',person,name};
  },role:async(workspace,thing,party,role)=>{
    const args={workspace,party,...(workspace===thing?{}:{thing})};
    if(role)return store.setRole({...args,role,source:by,by});
    tx.delete('roles',{at:thing,partyKey:api.partyKey(party)});
    record('unsetRole',args);
  }};
  return {...f,topology,n,agentOf:session=>agents.get(session),
    session:(name,input={})=>store.makeWorkspace({workspace:root,name,kind:SessionWorkspace.name,input,by})};
}

for(const {title,fn} of tests){
  current=await setup();
  runAccess(current);
  try{await fn();}finally{await cleanup();}
  cases.push({title,one:current.one??false,minted:current.minted,steps:current.steps});
}
save('testing/testdata/pi-session-route.json',{declared,checks,grants,cases});
console.log('Matched %d session callbacks, %d recorded actions, %d route combinations and %d role projections.',
  cases.length,cases.reduce((n,c)=>n+c.steps.length,0),checks.length,grants.length);
