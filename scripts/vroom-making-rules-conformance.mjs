// Run the original making table against the pinned role, tree, access,
// list and archive decisions. Local tables and synchronous reads stand in
// for SQLite, plugin hosting and observables. Each case gets a fresh world.
import assert from 'node:assert/strict';
import {readFileSync,writeFileSync} from 'node:fs';
import {source,compile,part,mode,revision,world,tables} from './vroom-people-conformance.mjs';
import {api as pi,file,forbidden,invalid} from './vroom-workspace-rules.mjs';
import {rules,fixtures,primitives,policy,body,Pi} from './vroom-creation-rules.mjs';
import {archiveStore,start} from './vroom-workspace-archive-adapter.mjs';

const path='test/things/making-rules.test.ts',original=source(path),kinds=source('test/things/kinds.ts');
const tree=file('tree'),roleRows=file('role-rows'),list=file('list-rows');
const method=mark=>part(tree,'\t'+mark,'\n\t}')+'\n\t}';
const identity=x=>x,ids={plugin:identity,workspace:identity};
const Workspace={},ThingsList={},ThingsStore={},Gives={},WorkspaceKinds={};
const messages={message:key=>({key})};
const declarations=compile([
  part(original,'const testNames =','/** The making table\'s own kinds'),
  ...['Fixture','TestRoom','TestCrew'].map(name=>part(kinds,'export const '+name+' =','\n});')+'\n});'),
].join('\n'),Object.fromEntries(Object.entries(primitives).filter(([n])=>!['testNames','label'].includes(n))),
  '{Thread,Poster,Switches,Preset,Fixture,TestRoom,TestCrew}');
const {Switches,Fixture,TestRoom,TestCrew}=declarations;
const items=[...['Board','Login','Guide','Tools','Defaults'].map(n=>fixtures[n]),
  declarations.Thread,declarations.Poster,Switches,declarations.Preset,Fixture];
const spaces=[Pi,fixtures.TestArea,fixtures.TestSession,TestCrew,TestRoom];
const things=new Map(items.map(x=>[x.name,{value:policy.withFacts(x.info)}]));
const catalog=rules.catalogOf(things,new Map(spaces.map(x=>[x.name,{value:x.info}])),policy.OPEN_POLICY);
const lookup={kind:name=>things.get(name),workspaceKind:catalog.workspaceKind,interfaceOf:()=>undefined,
  overrides:name=>things.get(name)?.value.override,placeAtLeast:()=>undefined,lockedSeed:()=>undefined};
const api=compile([
  part(file('contract'),'export const INVITE_KEY_PREFIX','/** The beginning of a thing'),
  body(file('contract'),'export function pluginOfName('),
  part(file('messages'),'export const NEEDS_RUNG =','} as const')+'};',
  body(file('make'),'function mayNotMake('),body(file('make'),'function refusalMessage('),
  ...['function lineOf(','export function mustBeLive(','function fixedStays(','function holdsRefusal(','export function makeRefusal(',
    'export function belowRefusal(','export function makeWorkspaceRefusal(','export function moveRefusal(','export function removeRefusal('].map(s=>body(tree,s)),
  ...['export function usableAt(','export function outsideSubtree(','export function openRefusal(',
    'function staysPrivate(','export async function closeOutside('].map(s=>body(roleRows,s)),
  part(roleRows,'export class RoleWrites','/** Where a role row is written'),
  'class Tree {#t;#roles;constructor(t,roles){this.#t=t;this.#roles=roles;}',
  method('async make(tx:'),method('async makeWorkspace(tx:'),method('async move('),
  method('#putThing('),method('#putWorkspace('),'}',
  part(list,'export function hereOf(', "/**\n * A thing's row: its record's fields"),
].join('\n'),{...pi,invalid,forbidden,Pi,MISSING:{kind:'missing'},CUT:{kind:'cut'},NO_VIEW:'',NO_PARENT:'',NO_KIND:'',NOT_ARCHIVED:0,
  epochNow:()=>start,newFacts:()=>({}),foldName:x=>x.toLowerCase(),keptColumns:()=>({}),keptFromColumns:()=>null,
  notHere:()=>invalid('args','wrong home'),messages,asThing:identity,asWorkspace:identity,sessionOf:identity,
  admin:'admin',editor:'editor',Roles:'roles',AGENT_KEY_PREFIX:pi.partyKey({kind:'agent',session:''}),
  query:()=>({where:predicate=>predicate(new Proxy({},{get:(_,n)=>n}))}),
  and:(...fs)=>r=>fs.every(f=>f(r)),eq:(k,v)=>r=>r[k]===v,prefix:(k,v)=>r=>r[k].startsWith(v),
  letInRow:(_,__,{row:{thing,kind},hidden})=>({thing,kind,hidden})},
  '{Tree,RoleWrites,mayNotMake,makeRefusal,makeWorkspaceRefusal,belowRefusal,moveRefusal,removeRefusal,thingsList,openRefusal}');
const cases=[];
const lines=original.split('\n').flatMap((line,i)=>line.trimStart().startsWith('it(')?Array(line.includes('${fixed')?2:1).fill(i+1):[]);
assert.equal(lines.length,25);
async function run(index){
  const f=await world(),{tx,store,rows,record}=f;
  const fixed={},owner={kind:'person',person:f.minted[0]};
  const prep=compile(['const registered=new Map();function workspaceServer(_,kind,hooks){registered.set(kind.name,hooks.making);}',
    part(kinds,'workspaceServer(host, TestRoom, {','workspaceServer(host, TestStudio, {')].join('\n'),
    {TestRoom,TestCrew,Fixture,FIXED:fixed,host:{}},'registered');
  fixed.making=[];fixed.requires=[];
  const put=tx.put;
  tx.put=(table,row)=>{
    put(table,['places','workspaces'].includes(table)?{archivedAt:0,...row}:row);
    // The generic People fixture defaults all role stamps to zero.
    if(table==='roles'&&row.archivedAt)tx.get(table,row).archivedAt=row.archivedAt;
  };
  const writes=new api.RoleWrites(tables);
  const writer=new api.Tree(tables,writes);
  const archive=archiveStore(f);
  const switches=new Map();
  const at=workspace=>tx.get('workspaces',{workspace});
  const home=thing=>tx.get('places',{thing})?.workspace;
  const pathOf=id=>at(id).pathText.split('/').filter(Boolean);
  tx.put('workspaces',{workspace:'pi',kind:Pi.name,parent:'',pathText:'pi/',private:false,showsThings:true});
  const c=Object.fromEntries(['things','places','workspaces','persons','groups','roles','elevations'].map(table=>
    [table,{get:k=>{const row=tx.get(table,k);return row?.archivedAt?undefined:row;},
      index:name=>({get:(id,kind)=>new Set(rows(table).filter(r=>!r.archivedAt && (name==='byParty'?r.partyKey===id:
        name==='ofKind'?r.workspace===id&&r.kind===kind:r.at===id)))})}]));
  const grants={row:(at,partyKey)=>c.roles.get({at,partyKey}),elevated:()=>false};
  const walk=id=>pathOf(id).reverse().map(key=>({at:key,private:at(key).private}));
  const who=p=>({own:pi.partyKey(p),groups:[],audience:p.kind==='agent'?'agents':'people'});
  const roleAt=(p,id)=>pi.roleAt(p,walk(id),grants);
  const accessOf=id=>{
    let above={things:new Map()};
    for(const key of pathOf(id)){
      above=pi.accessHere(above,{workspace:key,showsThings:at(key).showsThings,
        things:new Map(rows('places').filter(x=>x.workspace===key).map(x=>[x.thing,x.kind])),
        switches:switches.get(key)??new Map()},lookup);
    }
    return above;
  };
  const asks={reads:c,who,roleAt,accessOf,available:(at,id)=>accessOf(at).things.get(id),depths:()=>new Map(),
    listedThingAnswer:(id,thing,given,_,person)=>{
      const base=pi.roleAt(person,pi.homeWalkOf(thing,walk(given.at)),grants);
      const side=pi.thingSideOf(base,[grants.row(thing,person.own)].filter(Boolean));
      const rank=pi.thingRole(side,given.at===id?{kind:'home'}:{kind:'below',through:roleAt(person,id)}).role;
      const ticks=Object.values(lookup.kind(given.kind).value.ticks);
      return ticks.some(t=>(!t.for||t.for==='all'||t.for===person.audience)
        && ['none','viewer','participant','editor','admin'].indexOf(rank)>=['none','viewer','participant','editor','admin'].indexOf(t.atLeast))?{}:undefined;
    }};
  const rights=new pi.Own(asks);
  asks.ownAnswer=(...args)=>rights.ownAnswer(...args);
  const listRead={rules:asks,c,kinds:()=>lookup};
  const action=async(name,args,fn)=>{
    try{return record(name,args,(await fn())??null);}
    catch(error){
      if(!error.code||!error.details?.message?.key){console.error(name,error);throw error;}
      record(name,args,error.code+'/'+error.details.message.key,true);throw error;
    }
  };
  const local=(workspace,kind)=>c.places.index('ofKind').get(workspace,kind).size>0;
  const create=async(space,args,signed)=>{
    const {workspace,kind,input,by}=args;
    const holder=at(workspace).kind;
    const descriptor=catalog.workspaceKind(kind);
    if(signed){
      const p=who(by),rank=roleAt(p,workspace).role;
      const choices=rules.makesOf(catalog,holder,rank,p.audience,k=>local(workspace,k));
      record('offered',{workspace,by,kind},rules.mayMake(choices,{name:kind}));
    }
    const component=space&&prep.has(kind)?(await prep.get(kind)({workspace,input})).things:[];
    const request={...args};
    if(component.length)request.parts=component.map(({kind,name,fixed})=>({kind:kind.name,name,fixed}));
    return action((signed?'signed':'make')+(space?'Workspace':signed?'Thing':''),request,async()=>{
      if(signed){
        const p=who(by),rank=roleAt(p,workspace).role;
        const refusal=rules.makeRefusalOf(catalog.kind(kind),rank,p.audience,catalog.workspaceKind(holder)?.leaf===false,local(workspace,kind));
        if(refusal)throw api.mayNotMake(args,refusal);
      }
      if(space){
        api.makeWorkspaceRefusal(c,catalog.workspaceKind,args);
        for(const part of component)api.belowRefusal(part.kind.info,descriptor,workspace);
      }else api.makeRefusal(c,catalog.workspaceKind,args,lookup.kind(kind).value);
      const made={...args,thing:f.mint(),private:input.private===true||input.shared===false};
      if(space)await writer.makeWorkspace(tx,made,descriptor);
      else await writer.make(tx,made);
      for(const part of component)await writer.make(tx,{...part,thing:f.mint(),workspace:made.thing,by,kind:part.kind.name});
      return made.thing;
    });
  };
  const grant=store.setRole;
  store.setRole=async args=>{
    const {workspace,thing,party}=args;
    try{pi.roleRowRefusal(c,thing?{kind:'thing',thing}:{kind:'workspace',workspace},party);}
    catch(e){
      if(!e.details?.message?.key)throw e;
      record('setRole',args,e.code+'/'+e.details.message.key,true);throw e;
    }
    return grant(args);
  };
  store.unsetRole=async args=>action('unsetRole',args,()=>writes.remove(tx,args.thing??args.workspace,args.party));
  store.make=args=>create(false,args,false);
  store.makeWorkspace=args=>create(true,args,false);
  store.makeWorkspaceGroup=async args=>action('makeWorkspaceGroup',args,()=>f.personOps.makeGroup(tx,
    {name:args.name,managedBy:{kind:'workspace',workspace:args.workspace}}));
  store.setPrivate=async args=>action('setPrivate',args,()=>{
    if(!args.private)api.openRefusal(c,args.workspace);
    tx.update('workspaces',args,{private:args.private});
  });
  store.setArchived=async args=>action('setArchived',args,()=>archive.setArchived(args));
  store.move=async args=>action('move',args,async()=>{
    api.moveRefusal(c,lookup,args);
    await writer.move(tx,args);
  });
  store.remove=async args=>action('remove',args,()=>{
    const {thing,caller}=args;
    api.removeRefusal(c,args,caller);
    for(const row of rows('roles'))if(row.at===thing)tx.delete('roles',row);
    for(const map of switches.values())map.delete(thing);
    tx.delete('places',{thing});tx.delete('things',{thing});
  });
  store.setDefaults=async args=>action('setDefaults',args,()=>{tx.update('workspaces',args,{showsThings:args.showsThings});});
  const setSwitch=(args,caller)=>action(caller?'hideThing':'setSwitch',caller?{...args,caller}:args,()=>{
    pi.switchRefusal(asks,args,policy.OPEN_POLICY);
    if(!switches.has(args.workspace))switches.set(args.workspace,new Map());
    switches.get(args.workspace).set(args.item.thing,args.shown);
  });
  store.setSwitch=args=>setSwitch(args);
  const page=(name,select)=>({page:async(args,n)=>({items:record(name,args,select(args).slice(0,n))})});
  store.workspaces={
    children:page('children',args=>rows('workspaces').filter(x=>x.parent===args.parent&&!x.archivedAt).map(x=>({workspace:x.workspace}))),
    one:page('private',args=>[{private:at(args.workspace).private}]),
  };
  store.places={
    here:page('places',args=>rows('places').filter(x=>x.workspace===args.workspace).map(x=>({thing:x.thing}))),
    one:page('home',args=>[{workspace:home(args.thing)}]),
  };
  store.roles={at:page('grants',args=>rows('roles').filter(x=>x.at===args.at).map(({party,role,source})=>({party,role,source})))};
  const seed={workspace:'pi',kind:Switches.name,name:Switches.info.seed.name,by:{kind:'plugin',plugin:'test.maker'},thing:f.mint(),fixed:true};
  await writer.make(tx,seed);
  record('seed',{},seed.thing);
  const get=caller=>async(key,args)=>{
    if(key===ThingsStore)return store;
    const {workspace}=args;
    if(key===Gives){
      const visible=roleAt(who(args.callerKey),workspace).role!=='none';
      record('present',{workspace,party:args.callerKey},visible);
      return {answers:{value:visible?{[workspace]:true}:{}},release:async()=>{}};
    }
    if(key===ThingsList){
      const value=api.thingsList(listRead,workspace,caller,args);
      record('list',{...args,caller},value.rows);
      return {list:{value,watch:async()=>({start:()=>{}})}};
    }
    assert.equal(key,Workspace);
    const p=who(caller);
    return {makes:{value:rules.makesOf(catalog,at(workspace).kind,roleAt(p,workspace).role,p.audience,k=>local(workspace,k))},
      state:{value:{}},makeThing:args=>create(false,{...args,by:caller,workspace},true),
      makeWorkspace:async args=>({workspace:await create(true,{...args,by:caller,workspace},true)}),
      hideThing:args=>setSwitch({workspace,item:{kind:'thing',thing:args.thing},shown:args.shown},caller)};
  };
  const host={get:get(owner),registry:async()=>({value:prep}),
    root:(fn,_,{principal})=>fn({get:get(pi.actorOfPrincipal(principal))})};
  const w={host,close:()=>{},stop:()=>{},path:{}};
  const callbacks=[],teardown=[];
  let setup,finish;
  compile(part(original,'const testNames ='),{...fixtures,TestRoom,TestCrew,plugin:primitives.plugin,
    context:{},ids,ThingsStore,WorkspaceKinds,Gives,Workspace,ThingsList,NO_PARENT:'',NO_KIND:'',
    within:identity,sessionOf:identity,callerKeyOf:identity,mayMake:rules.mayMake,defineFacet:identity,
    FIXED:fixed,FIXED_FACET:{},resetFixed:()=>{fixed.things=undefined;},partyKey:pi.partyKey,
    assert,describe:(_,fn)=>fn(),it:(title,fn)=>callbacks.push({title,fn}),beforeEach:fn=>setup=fn,afterEach:fn=>finish=fn,
    until:async(obs,check)=>{assert.ok(check(obs.value));return obs.value;},
    worldWithEngine:async()=>({w}),world:async(_,__,opts)=>{
      assert.equal(opts.at,w.path);await f.reload();return w;
    }},'null');
  assert.equal(callbacks.length,lines.length);
  const {title,fn}=callbacks[index],line=lines[index];
  try{await setup();await fn({after:fn=>teardown.push(fn)});}
  catch(e){console.error('Callback',line,title);throw e;}
  finally{await finish();for(const close of teardown)await close();}
  cases.push({file:path,line,title,minted:f.minted,steps:f.steps});
}
for(let i=0;i<lines.length;i++)await run(i);
const out=new URL('../hashish/testing/testdata/making_rules.json',import.meta.url);
const expected=JSON.stringify({revision,cases},null,2)+'\n';
if(mode==='--write')writeFileSync(out,expected);
else assert.equal(readFileSync(out,'utf8'),expected,'Making rules replay changed');
const steps=cases.flatMap(c=>c.steps);
console.log('Making rules',cases.length,'callbacks',steps.length,'steps',steps.filter(s=>s.refused).length,'refusals',
  steps.filter(s=>s.method==='offered').length,'offer checks',steps.filter(s=>s.method==='list').length,'lists');

// Exercise the pinned preparation loop independently of the table. A
// malformed second part must be detected before the first item hook.
// The registry, input checker and pending journal are local test doubles.
async function checkParts(){
  let id=0;
  const {prepareThings}=compile([
    part(file('make'),'function thingAnswerOf(','function keptFromClaim('),
    body(file('make'),'function checkInput('),body(file('contract'),'export function pluginOfName('),
  ].join('\n'),{invalid,messages,NO_VIEW:'',belowRefusal:api.belowRefusal,uuidv7:()=>String(++id),
    checkValue:(check,v)=>check(v),makeBlock:()=>undefined},'{prepareThings}');
  const calls=[],hooks=new Map(),kinds=new Map();
  const store={hooks:()=>hooks,kinds:()=>kinds,policy:()=>policy.OPEN_POLICY,
    pending:{begin:async m=>calls.push('begin '+m.kind)}};
  for(const name of ['demo.first','demo.second','demo.below']){
    kinds.set(name,{value:{name,appliesOnlyBelow:name==='demo.below',input:v=>Object.keys(v).length?'unexpected key':undefined}});
    hooks.set(name,{value:{makingThing:async()=>{calls.push('prepare '+name);}}});
  }
  const item=(name,input={},fixed=false)=>({kind:{name},name,input,fixed});
  const run=tail=>prepareThings(store,'room',{leaf:true},[item('demo.first',{},true),tail],
    {by:{kind:'plugin',plugin:'demo'},caller:'server'},[],{});
  for(const tail of [item('demo.absent'),item('demo.first'),item('demo.second',{extra:1}),item('demo.below')]){
    await assert.rejects(run(tail),e=>e.code==='invalid' && (tail.kind.name!=='demo.below'||e.details.message.key==='appliesOnlyBelow'));
    assert.deepEqual(calls,[]);
  }
  const pair=await run(item('demo.second'));
  assert.deepEqual(pair.map(x=>[x.made.kind,x.made.fixed]),[['demo.first',true],['demo.second',false]]);
  assert.deepEqual(calls,['begin demo.first','prepare demo.first','begin demo.second','prepare demo.second']);
  console.log('Workspace parts 4 invalid pairs before item hooks, 1 valid pair prepared in order');
}
await checkParts();
