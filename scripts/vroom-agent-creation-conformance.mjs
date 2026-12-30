// Run the original held, agent and Places callbacks. The harness and
// typed tool functions use Pi's role, creation and tree writers over the
// same in-memory tables as the other pinned People comparisons.
import assert from 'node:assert/strict';
import {readFileSync,writeFileSync} from 'node:fs';
import {source,compile,part,mode,revision,world,tables} from './vroom-people-conformance.mjs';
import {api as pi,file,forbidden} from './vroom-workspace-rules.mjs';
import {rules,fixtures,primitives,catalog,body,Pi} from './vroom-creation-rules.mjs';

const Workspace={name:'pi.things.workspace'},ThingKindsView={},ThingsList={},Things={};
const no=x=>x,ids={workspace:no,person:no,plugin:no},ctx={};
const isChordError=(e,code)=>!!e.code&&(!code||e.code===code);
const messages={namespace:'pi.things',message:key=>({namespace:'pi.things',key})};
const agent=source('plugins/harness/agent-make.ts');
const read=source('plugins/harness/get-thing.ts');
const api=compile([
  part(source('src/api/v1/shared/agent-names.ts'),'export function agentKind('),
  part(source('plugins/harness/role-fix.ts'),'export const ROLE_FIX'),
  body(read,'export async function unlessNotGiven'),body(read,'function isNotGiven'),
  part(agent,'export const MAKER_NOTE'),
  part(file('held-make'),'export async function makeThrough'),
  body(file('make'),'function privateRefusal('),
  body(source('src/api/v1/testing/places/worker.ts'),'function make(here:'),
].join('\n'),{...primitives,...fixtures,Workspace,ThingKindsView,ThingsList,isChordError,forbidden,messages,
  withTicks:(place,tick)=>tick==='share'&&place.admin?place:undefined,mayMake:rules.mayMake,
  idOf:(Kind,x)=>{assert.equal(Kind.name,x.kind);return x.thing;},WorkspaceId:{},defineTool:no,answered:no,
  chord:(run,context)=>run(context),
},'{makeAsAgents,makeWorkspaceAsAgents,makeThrough,inEffectAt,agentKind,MAKER_NOTE,privateRefusal,make}');
const method=marker=>part(file('tree'),'\t'+marker,'\n\t}')+'\n\t}';
const Tree=compile([
  part(file('contract'),'export function sourceKey','/** The beginning of a thing'),
  body(file('contract'),'export function pluginOfName('),
  'class Tree {#t;#roles; constructor(t,roles){this.#t=t;this.#roles=roles;}',
  method('async make(tx:'),method('async makeWorkspace(tx:'),method('#putThing('),method('#putWorkspace('),'}',
].join('\n'),{NO_PARENT:'',epochNow:()=>1700000000000,foldName:x=>x.toLowerCase(),keptColumns:()=>({}),newFacts:()=>({})},'Tree');
const paths=['test/things/held-make.test.ts','plugins/harness/test/agent-make.test.ts','test/things/make-workspace-tool.test.ts'];
const cases=[];
async function run(suite,index){
  const raw=source(paths[suite]), tests=[],before=[],after=[];
  const f=await world(),{tx,store,rows,record}=f;
  const tree=new Tree(tables,f.roleOps);
  const here=id=>tx.get('workspaces',{workspace:id});
  const owner={kind:'person',person:f.minted[0]};
  const setup={kind:'plugin',plugin:'test.maker'};
  let cat=catalog(true,suite===2);
  const root='pi',switches=new Map();
  tx.put('workspaces',{workspace:root,kind:Pi.name,parent:'',name:'Pi',pathText:'pi/',private:false,showsThings:true});
  const path=at=>{
    const steps=[];
    for(let w=here(at);w;w=here(w.parent))steps.push({at:w.workspace,private:w.private});
    return steps;
  };
  const asks={
    who:party=>({own:pi.partyKey(party),groups:[]}),
    roleAt:(p,at)=>pi.roleAt(p,path(at),{row:(at,partyKey)=>tx.get('roles',{at,partyKey}),elevated:()=>false}),
  };
  const role=(by,at)=>asks.roleAt(asks.who(by),at).role;
  const local=(at,name)=>rows('places').some(p=>p.workspace===at&&p.kind===name);
  const offers=(by,at)=>rules.makesOf(cat,here(at).kind,role(by,at),by.kind==='person'?'people':'agents',k=>local(at,k));
  const create=async(workspace,args,wire)=>{
    const {kind,input,by}=args;
    const made={...args,private:input.private===true||input.shared===false};
    if(wire){
      if(!offers(by,args.workspace).includes(kind))throw forbidden('refused',{message:messages.message('mayNotMake')});
      api.privateRefusal(asks,made);
    }
    made.thing=f.mint();
    if(workspace)await tree.makeWorkspace(tx,made,cat.workspaceKind(kind));
    else await tree.make(tx,made);
    return made.thing;
  };
  store.makeWorkspace=async args=>record('makeWorkspace',args,await create(true,args,false));
  store.make=async args=>record('make',args,await create(false,args,false));
  store.pi=root;
  store.unsetRole=async args=>{
    await f.roleOps.remove(tx,args.workspace,args.party);record('unsetRole',args);
  };
  store.rolesAt=async at=>{
    const items=rows('roles').filter(r=>r.at===at);
    record('agentRows',{at},items.filter(r=>r.party.kind==='agent').map(r=>[r.party.session,r.role]));
    return items;
  };
  store.roles={at:{page:async({at})=>({items:await store.rolesAt(at)})}};
  store.workspace=async workspace=>{
    const w=here(workspace);
    record('workspace',{workspace},[w.parent,w.name,w.private]);
    return w;
  };
  store.workspaces={children:{page:async()=>({items:[here(root)]})},
    one:{page:async({workspace})=>({items:[await store.workspace(workspace)]})}};
  store.setDefaults=async args=>{
    tx.update('workspaces',args,{showsThings:args.showsThings});record('setDefaults',args);
  };
  store.setSwitch=async args=>{
    switches.set(args.workspace+'/'+args.item.thing,args.shown);record('setSwitch',args);
  };
  const visible=(workspace,kind)=>{
    let result=[];
    for(const {at} of path(workspace).reverse()){
      for(const row of result)row.hidden=!(switches.get(at+'/'+row.thing)??(here(at).showsThings&&!row.hidden));
      for(const p of rows('places'))if(p.workspace===at&&p.kind===kind)result.push({thing:p.thing,hidden:false});
    }
    return result;
  };
  const held=(by,at)=>{
    if(!here(at)||role(by,at)==='none')throw forbidden('inaccessible',{message:messages.message('notGiven')});
    const open=offers(by,at);
    const ref={by,admin:role(by,at)==='admin',info:{value:here(at)},makes:{value:open}};
    if(open.length){
      ref.makeThing=async args=>({thing:await create(false,{...args,workspace:at,by},true)});
      ref.makeWorkspace=async args=>({workspace:await create(true,{...args,workspace:at,by},true)});
    }
    return ref;
  };
  const contextFor=by=>({get:async(type,query)=>{
    const {workspace,kind,thing}=query;
    if(type===Workspace)return held(by,workspace);
    if(type===ThingKindsView){
      const map=items=>({value:Object.fromEntries(items.map(k=>[k.name,{...k,...k.workspace}]))});
      return {policies:{value:{}},kinds:map(cat.kinds.filter(k=>k.kind==='thing')),workspaceKinds:map(cat.kinds.filter(k=>k.kind==='workspace'))};
    }
    if(type===ThingsList)return {list:{watch:async()=>({value:{rows:visible(workspace,kind)},stop:async()=>{}})}};
    const accessible=!!here(workspace)&&role(by,workspace)!=='none'&&visible(workspace,type.name).some(x=>x.thing===thing&&!x.hidden);
    if(type===fixtures.Board.contract)record('canOpen',{session:by.session,workspace,thing},accessible);
    if(!accessible)throw forbidden('inaccessible',{message:messages.message('notGiven')});
    return {name:{value:tx.get('things',{thing}).name}};
  }});
  const host={
    root:(fn,_,opts)=>fn(contextFor(opts.principal.kind==='worker'?{kind:'agent',session:opts.principal.session}:{kind:'person',person:opts.principal.person})),
    get:async()=>store,
  };
  const w={host,rows,close:async()=>{},reload:async(_,__,opts)=>{
    assert.equal(opts.session,false);cat=catalog(false);record('reload',{session:false});
  }};

  const observe=async(method,args,action,format=no)=>{
    try{
      const result=await action();
      record(method,args,format(result));
      return result;
    }catch(e){
      if(e.code!=='forbidden')throw e;
      record(method,args,method==='makeThrough'?e.code:e.message,true);
      throw e;
    }
  };
  const agentCall=method=>(held,workspace,k,fields,context)=>observe(method,
    {session:held.by.session,workspace:workspace??'',kind:k.name,...fields},()=>api[method](held,workspace,k,fields,context));
  const heldCall=(ref,k,fields,context)=>observe('makeThrough',
    {person:ref.by.person,workspace:ref.info.value.workspace,kind:k.name,...fields},
    ()=>api.makeThrough(ref,k,fields,context),x=>x.thing);
  const effective=(held,workspace,k,context)=>observe('inEffectAt',
    {session:held.by.session,workspace:workspace??'',kind:k.name},()=>api.inEffectAt(held,workspace,k,context),x=>x?.name.value??null);
  const h={};
  if(suite===2){
    h.workspace=await store.makeWorkspace({kind:fixtures.TestSession.name,workspace:root,name:'Session',input:{},by:setup});
  }
  const script=async code=>{
    // Only the test's literal tool envelope is accepted. Execute the
    // original tool function directly, without evaluating a model script.
    const matches=/^return await tools\.pi__test_places__place__make\(\{ workspace: "([0-9a-f-]+)", name: "([A-Za-z]+)"(, private: true)? \}\);$/.exec(code);
    assert.ok(matches,code);
    const args={workspace:matches[1],name:matches[2],...(matches[3]?{private:true}:{})};
    const by={kind:'agent',session:h.workspace};
    const tool=api.make(held(by,h.workspace));
    try{return await observe('place',{session:h.workspace,...args},()=>tool.execute(args,{},contextFor(by)));}
    catch(e){if(e.code==='forbidden')return {error:'Error: '+e.message};throw e;}
  };
  const env={assert,ids,ctx,context:ctx,Workspace,ThingsStore:{},world:async()=>w,thingsStore:async()=>store,
    NO_PARENT:'',within:no,until:async(_,ok)=>assert.ok(ok()),isChordError,sessionOf:no,SPACES_PLUGIN:'spaces',spacesFacetOf:no,...fixtures,
    beforeEach:fn=>before.push(fn),afterEach:fn=>after.push(fn),it:(title,fn)=>tests.push({title,fn}),describe:(_,fn)=>fn(),
    eventually:async(read,ready)=>{const answer=await read();assert.ok(ready(answer));return answer;},
    makeThrough:heldCall,inEffectAt:effective,agentKind:api.agentKind,MAKER_NOTE:api.MAKER_NOTE,
    makeAsAgents:agentCall('makeAsAgents'),makeWorkspaceAsAgents:agentCall('makeWorkspaceAsAgents')};
  if(suite===2){
    const t={host:{root:fn=>fn({get:async()=>store})}};
    compile(part(raw,'describe("a workspace kind'),{...env,store,t,h,Things,pi:root,by:owner,script,
      makeWorkspace:async(_,k,args)=>({workspace:await store.makeWorkspace({...args,kind:k.name})})},'null');
  }else compile(part(raw,'const BY:'),env,'null');
  assert.equal(tests.length,[1,8,2][suite]);
  const {title,fn}=tests[index];
  const line=raw.split('\n').findIndex(s=>s.includes('it("'+title+'"'))+1;
  assert.ok(line);
  try{
    for(const start of before)await start();
    await fn();
    for(const stop of after)await stop();
  }catch(e){
    console.error(paths[suite],line,title);
    throw e;
  }
  cases.push({file:paths[suite],line,title,minted:f.minted,steps:f.steps});
}
for(const [suite,count] of [1,8,2].entries())for(let i=0;i<count;i++)await run(suite,i);
const out=new URL('../hashish/testing/testdata/agent_creation.json',import.meta.url);
const data=JSON.stringify({revision,note:api.MAKER_NOTE,cases},null,2)+'\n';
if(mode==='--write')writeFileSync(out,data);
else assert.ok(readFileSync(out,'utf8')===data,'Agent creation fixture changed');
for(const file of paths){
  const hits=cases.filter(c=>c.file===file),steps=hits.flatMap(c=>c.steps);
  console.log(file,hits.length,'callbacks',steps.length,'steps',steps.filter(s=>s.refused).length,'refusals');
}
