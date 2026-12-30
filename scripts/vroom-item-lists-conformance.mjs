// Original Pi callbacks and decision functions, with local in-memory
// tables, subscriptions and element hosts. V replays the signed requests
// against Chord and reports its own rebuild and patch counts.
import {execFileSync} from 'node:child_process';
import {mock} from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync,writeFileSync} from 'node:fs';
import {source,compile,part,mode,revision,world,tables} from './vroom-people-conformance.mjs';
import {api as pi,file,forbidden,invalid} from './vroom-workspace-rules.mjs';
import {rules,fixtures,primitives,policy,body,Pi} from './vroom-creation-rules.mjs';
import {start} from './vroom-workspace-archive-adapter.mjs';

const path='test/things/list-objects.test.ts',original=source(path),kinds=source('test/things/kinds.ts');
const tree=file('tree'),roleRows=file('role-rows'),list=file('list-rows'),fold=file('fold'),located=file('located');
const method=mark=>part(tree,'\t'+mark,'\n\t}')+'\n\t}';
const identity=x=>x,ids={plugin:identity,person:identity,workspace:identity,thing:identity,kind:identity};
const ThingsList={},ManagedThingsList={},ThingsStore={},WorkspaceKinds={};
const messages={message:key=>({key})};
const {Kit,Sealed,Fixture,TestRoom,TestCrew}=compile([
  part(kinds,'export const Kit =','/** A kind whose tick gives another'),
  ...['Fixture','TestRoom','TestCrew'].map(name=>part(kinds,'export const '+name+' =','\n});')+'\n});'),
].join('\n'),primitives,'{Kit,Sealed,Fixture,TestRoom,TestCrew}');
const items=[fixtures.Board,fixtures.Tools,Kit,Sealed,Fixture];
const spaces=[Pi,fixtures.TestArea,fixtures.TestSession,TestCrew,TestRoom];
const things=new Map(items.map(x=>[x.name,{value:policy.withFacts(x.info)}]));
const catalog=rules.catalogOf(things,new Map(spaces.map(x=>[x.name,{value:x.info}])),policy.OPEN_POLICY);
const lookup={kind:name=>things.get(name),workspaceKind:catalog.workspaceKind,interfaceOf:()=>undefined,
  overrides:name=>things.get(name)?.value.override,placeAtLeast:()=>undefined,lockedSeed:()=>undefined};
const rungTables=new Map();
for(const item of items){
  const ticks=Object.entries(item.info.ticks).map(([name,t])=>({
    name,for:t.for??'all',here:t.here??false,gives:t.gives??[],atLeast:pi.reachOf(t.atLeast,name),
  }));
  rungTables.set(item.name,pi.rungTableOf(ticks,item.name));
}
lookup.tableOf=name=>rungTables.get(name);
lookup.versionOf=name=>lookup.kind(name).value.version;
const access=part(file('access-rules'),'\tanswer(workspace: WorkspaceId, thing: ThingOrWorkspaceId, caller: Caller): Answer | undefined {');
const readMethod=mark=>part(access,'\t'+mark,'\n\t}')+'\n\t}';
const api=compile([
  body(fold,'export function foldName('),part(fold,'const FOLDED =','/**\n * Orders two of a person'),body(fold,'function keyOf('),
  body(file('rules'),'export function ticksThrough('),body(file('rules'),'export function thingAnswerOf('),
  'class Reads {#s;constructor(opts){this.#s=opts;Object.assign(this,opts);}',
  ...['answer(workspace:', 'thingAnswer(', 'listedThingAnswer(', '#answerOf(', '#ticksOn('].map(readMethod),'}',
  body(located,'export function locatedOf('),body(located,'function unnamed('),body(located,'function letInAtHome('),
  body(located,'function pathOf('),'const DENIED={kind:"denied"};',
  body(file('locate'),'export function locatedThing('),body(file('world'),'function targetOf('),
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
  part(list,'export function hereOf(', "/**\n * The parties with a role at"),
].join('\n'),{...pi,invalid,forbidden,Pi,MISSING:{kind:'missing'},CUT:{kind:'cut'},NO_VIEW:'',NO_PARENT:'',NO_KIND:'',NOT_ARCHIVED:0,
  epochNow:()=>start,newFacts:()=>({}),NOT_KEPT:'',keptColumns:()=>({}),keptFromColumns:()=>null,
  notHere:()=>invalid('args','wrong home'),messages,asThing:identity,asWorkspace:identity,sessionOf:identity,
  admin:'admin',editor:'editor',Roles:'roles',AGENT_KEY_PREFIX:pi.partyKey({kind:'agent',session:''}),
  query:()=>({where:predicate=>predicate(new Proxy({},{get:(_,n)=>n}))}),
  and:(...fs)=>r=>fs.every(f=>f(r)),eq:(k,v)=>r=>r[k]===v,prefix:(k,v)=>r=>r[k].startsWith(v),
  opensWithOf:pi.opensWithOf},
  '{Tree,RoleWrites,Reads,mayNotMake,makeRefusal,makeWorkspaceRefusal,belowRefusal,moveRefusal,removeRefusal,thingsList,'+
  'managedList,locatedOf,locatedThing,compareNames,targetOf}');
const cases=[];
const lines=[161,198,207,241,282,300,326,342,355,374,404,425,444,819,838,852,1339,1531,1577,1603,1746,1788];
const callbacks=[
  part(original,'const BY:',"describe(\"a workspace's people"),
  part(original,"describe(\"a computed list's upkeep\"",'\t// Astra 12, step 2 round 1:')+'});',
  part(original,"describe(\"a computed source's routes\"",'\t// Astra, round 6, item 10:')+'});',
  part(original,"describe(\"a hidden thing's row\"", 'describe("Share on a thing whose ticks'),
  part(original,"describe(\"Share's answers from the World\"",'\tit("says who Private would stop')+'});',
].join('\n');
async function run(index){
  const f=await world(),{tx,store,rows,record}=f;
  const fixed={};
  const prep=compile(['const registered=new Map();function workspaceServer(_,kind,hooks){registered.set(kind.name,hooks.making);}',
    part(kinds,'workspaceServer(host, TestRoom, {','workspaceServer(host, TestStudio, {')].join('\n'),
    {TestRoom,TestCrew,Fixture,FIXED:fixed,host:{}},'registered');
  fixed.making=[];fixed.requires=[];
  const put=tx.put;
  tx.put=(table,row)=>{
    put(table,table==='things'?{...row,fixed:row.fixed??false,keptBy:row.keptBy??"",view:row.view??""}:['places','workspaces'].includes(table)?{archivedAt:0,...row}:row);
    // The generic People fixture defaults all role stamps to zero.
    if(table==='roles'&&row.archivedAt)tx.get(table,row).archivedAt=row.archivedAt;
  };
  const writes=new api.RoleWrites(tables);
  const writer=new api.Tree(tables,writes);
  const switches=new Map();
  const at=workspace=>tx.get('workspaces',{workspace});
  const home=thing=>tx.get('places',{thing})?.workspace;
  const pathOf=id=>at(id).pathText.split('/').filter(Boolean);
  tx.put('workspaces',{workspace:'pi',kind:Pi.name,parent:'',name:'pi',pathText:'pi/',private:false,showsThings:true});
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
  const roleOn=(p,id,thing,given=accessOf(id).things.get(thing))=>{
    const base=pi.roleAt(p,pi.homeWalkOf(thing,walk(given.at)),grants);
    const side=pi.thingSideOf(base,[grants.row(thing,p.own)].filter(Boolean));
    return pi.thingRole(side,given.at===id?{kind:'home'}:{kind:'below',through:roleAt(p,id)});
  };
  const asks=new api.Reads({reads:c,who,roleAt,roleOn,accessOf,available:(at,id)=>accessOf(at).things.get(id),
    depths:id=>new Map(walk(id).map(({at},i)=>[at,i])),kinds:()=>lookup,blocked:()=>undefined,
    placeAtLeast:lookup.placeAtLeast,presentAt:(id,p)=>roleAt(p,id).role!=='none'});
  const enforce=check=>{if(!check.allowed(asks))throw check.refusal();};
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
  const create=async(space,args)=>{
    const {workspace,kind,input,by}=args;
    const descriptor=catalog.workspaceKind(kind);
    const component=space&&prep.has(kind)?(await prep.get(kind)({workspace,input})).things:[];
    const request={...args};
    if(component.length)request.parts=component.map(({kind,name,fixed})=>({kind:kind.name,name,fixed}));
    return action(space?'makeWorkspace':'make',request,async()=>{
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
    if(args.caller)enforce(pi.shareCheck(args,args.caller));
    pi.roleRowRefusal(c,args.thing?{kind:'thing',thing:args.thing}:{kind:'workspace',workspace:args.workspace},args.party);
    return grant(args);
  };
  store.unsetRole=async args=>action('unsetRole',args,()=>writes.remove(tx,args.thing??args.workspace,args.party));
  store.make=args=>create(false,args);
  store.makeWorkspace=args=>create(true,args);
  store.move=async args=>action('move',args,async()=>{
    if(args.caller)enforce(pi.moveCheck(args,args.caller));
    api.moveRefusal(c,lookup,args);
    await writer.move(tx,args);
  });
  store.remove=async args=>action('remove',args,()=>{
    const {thing,caller}=args;
    if(caller)enforce(pi.tickCheck(args.workspace,'move',caller));
    api.removeRefusal(c,args,caller);
    for(const row of rows('roles'))if(row.at===thing)tx.delete('roles',row);
    for(const map of switches.values())map.delete(thing);
    tx.delete('places',{thing});tx.delete('things',{thing});
  });
  store.setSwitch=args=>action('setSwitch',args,()=>{
    pi.switchRefusal(asks,args,policy.OPEN_POLICY);
    if(!switches.has(args.workspace))switches.set(args.workspace,new Map());
    switches.get(args.workspace).set(args.item.thing,args.shown);
  });
  store.rename=async args=>action('rename',args,()=>tx.update('things',args,{name:args.name}));
  store.workspaces={children:{page:async()=>({items:[{workspace:'pi'}]})}};
  const held=new Map();
  let count=0,full=0,patch=0;
  const worldOrder=ThingRowOrder.compare;
  const project=({thing,name,kind,from,view,level,hidden,letIn,available,fixed,shares,ticks,places})=>
    ({thing,name,kind,from:from??'',view:view??'',level,hidden,letIn,available,fixed:!!fixed,shares,ticks,places});
  const location=answer=>answer.kind==='denied'?{placement:'denied',path:[],rows:[],page:[]}:
    {placement:answer.placement,path:answer.path.map(({workspace,kind,name,present})=>({workspace,kind,name,present})),
      rows:[project(answer.row)],page:[answer.row.thing]};
  const locate=(r,source)=>{
    const found=api.locatedOf(r,source);
    record('locate',source,location(found.value));
    return found;
  };
  const engine={c,listReads:()=>listRead,attachValue:async(source,sink)=>{
    const id=++count;
    const value=api.locatedOf(listRead,source).value;
    const target=api.targetOf(source);
    held.set(id,{source,sink,target,value});
    record('watchLocation',{id,...source},location(value));
    return {detach(){held.delete(id);record('release',{id});}};
  }};
  const listing=(rows,route)=>({rows:rows.map(project),page:[...rows].sort(pageOrder).map(x=>x.thing),route});
  const open=(List,params,caller,close)=>{
    const {workspace,kind,from}=params;
    const at=workspace||'pi',management=List===ManagedThingsList;
    assert.ok(management||List===ThingsList);
    const id=++count,args={id,workspace,kind,from,management,caller};
    if(!asks.presentAt(at,who(caller))){
      record('watchItems',args,'denied',true);throw Error('not present');
    }
    const make=()=> (management?api.managedList:api.thingsList)(listRead,at,caller,params);
    const built=make();
    const list={watch:async()=>({start(){}}),value:{rows:built.rows.sort(worldOrder)}};
    held.set(id,{at,list,built,make});
    full++;
    record('watchItems',args,listing(list.value.rows,'full'));
    close.push(()=>{held.delete(id);record('release',{id});});
    return {list};
  };
  // The stand-in host delivers a commit synchronously. Recompute with
  // Pi's rowOf on rename and with its complete reader on scope changes.
  for(const method of ['make','setRole','unsetRole','move','remove','rename','setSwitch']){
    const write=store[method];
    store[method]=async args=>{
      const result=await write(args);
      for(const [id,h] of held){
        if(h.source){
          const hit=h.target.keys.includes(args.thing);
          if(hit){
            h.value=api.locatedOf(listRead,h.source).value;
            patch++;h.sink.advance();
          }
          record('readLocation',{id},{...location(h.value),route:hit?'patch':'cached'});
          continue;
        }
        let route='cached';
        if(method==='rename'&&pathOf(h.at).includes(home(args.thing))){
          const row=h.built.rowOf(args.thing);
          const rows=h.list.value.rows.filter(x=>x.thing!==args.thing);
          if(row)rows.push(row);
          h.list.value={rows:rows.sort(worldOrder)};
          patch++;route='patch';
        }else if(method!=='rename'&&(pathOf(h.at).includes(args.workspace)||pathOf(h.at).includes(args.from))){
          h.built=h.make();h.list.value={rows:h.built.rows.sort(worldOrder)};
          full++;route='full';
        }
        record('readItems',{id},listing(h.list.value.rows,route));
      }
      return result;
    };
  }
  const host={get:async()=>store,registry:async()=>({value:prep}),
    root:async(fn,_,{principal})=>{
      const close=[];
      try{return await fn({get:async(list,params)=>open(list,params,pi.actorOfPrincipal(principal),close)});}
      finally{for(const release of close)release();}
    }};
  const w={host,count:key=>key==='world-lists'?full:patch,close:async()=>assert.equal(held.size,0)};
  let setup,finish;
  const tests=[];
  const pageOrder=compile(callbacks,{...fixtures,Kit,Sealed,TestRoom,TestCrew,WorkspaceKinds,ThingsStore,
    ThingsList,ManagedThingsList,ThingRowOrder,NO_PARENT:'',NO_KIND:'',PI_WORKSPACE:'',NOT_ASKED:{thing:'',person:'',group:'',under:''},
    context:{},ids,within:identity,FIXED_FACET:{},thingsPlugin:{id:identity},compareNames:api.compareNames,
    sourceKey:identity,partyKey:pi.partyKey,locatedOf:locate,locatedThing:api.locatedThing,
    assert,describe:(_,fn)=>fn(),it:(title,fn)=>tests.push({title,fn}),beforeEach:fn=>setup=fn,afterEach:fn=>finish=fn,
    until:async(obs,check)=>{assert.ok(check(obs.value));return obs.value;},
    worldWithEngine:async()=>({w,engine})},'pageOrder');
  assert.equal(tests.length,lines.length);
  const {title,fn}=tests[index],line=lines[index];
  assert.ok(original.split('\n')[line-1].includes(JSON.stringify(title)));
  try{await setup();await fn({mock});}
  catch(e){console.error('Callback',line,title);throw e;}
  finally{mock.restoreAll();await finish();}
  cases.push({file:path,line,title,minted:f.minted,steps:f.steps});
}
const chordOrder=execFileSync('git',['--no-replace-objects','-C',process.argv[2],'cat-file','blob',
  revision+':packages/chord/src/contracts/ordered.ts'],{encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}});
const ThingRowOrder=compile([
  body(chordOrder,'export function compareRows('),body(chordOrder,'function compareValues('),
  'function ordered(_,options){return {compare:(a,b)=>compareRows({direction:"asc",...options},a,b)}}',
  part(file('lists'),'export const ThingRowOrder =','export const ManagedRowOrder ='),
].join('\n'),{ThingListRow:{}},'ThingRowOrder');
for(let i=0;i<lines.length;i++)await run(i);

// Run the original component and its four assertions. Only JSX element
// creation, the DOM, hooks and the authorized names table are stand-ins.
async function fromLabels(){
  const root='plugins/things/',path=root+'test/from-label.stand-ins.test.tsx';
  const component=source(root+'from-label.tsx'),labels=source(root+'page-messages.ts');
  const places=source(root+'test/things-stand-ins.tsx');
  const idsOf=compile(['PI','TEAM','PLACE'].map(n=>part(places,'export const '+n+' =',';')+';').join('\n'),
    {ids},'{PI,TEAM,PLACE}');
  const locales=compile('const dictionary={'+part(labels,'setHere:','// An override thing')+'};',{},'dictionary');
  let element,allowed;
  const jsx=part(component,'export function FromLabel(')
    .replace(/<FromLine above(=\{false\})?>\{(.+?)\}<\/FromLine>/g,
      (_,here,words)=>'FromLine({above:'+(!here)+',children:'+words+'})')
    .replace(/<Text className=\{styles.from\} data-things-from=\{(.+?)\} render=\{<span \/>\}>\s*\{children\}\s*<\/Text>/,
      '({marker:$1,textContent:children})');
  const render=compile(jsx,{
    page:{},useMessages:()=>({t:(key,...args)=>typeof locales[key]==='string'?locales[key]:locales[key](...args)}),
    useCallback:identity,useNames:()=>({place:(kind,name)=>kind===Pi.name?'Global':name}),
    useTargetNames:({workspaces})=>({workspaces:new Map(workspaces.filter(k=>allowed.has(k)).map(k=>[k,allowed.get(k)]))}),
  },'FromLabel');
  const tests=[],results=[];
  let finish;
  compile(part(source(path),'const elsewhere ='),{...idsOf,ids,assert,context:{},waitFor:fn=>fn(),
    document:{querySelector:selector=>selector==='[data-things-from="'+element.marker+'"]'?element:null},
    afterEach:fn=>finish=fn,describe:(_,fn)=>fn(),it:(title,fn)=>tests.push({title,fn}),
    thingsProbe:async(name,params,{tree})=>{
      assert.equal(name,'from');
      const from=params.from??null;
      allowed=new Map([tree,...tree.children.filter(x=>!x.private&&x.ticks!=='none')].map(x=>[x.workspace,x]));
      element=render({from});
      results.push({from:from??'',marker:element.marker,text:element.textContent});
      return {errors:[],close:async()=>{}};
    }},'null');
  assert.equal(tests.length,4);
  for(const {fn} of tests)try{await fn();}finally{await finish();}
  return results;
}
const labels=await fromLabels();
const out=new URL('../hashish/testing/testdata/item_lists.json',import.meta.url);
const expected=JSON.stringify({revision,cases,labels},null,2)+'\n';
if(mode==='--write')writeFileSync(out,expected);
else assert.equal(readFileSync(out,'utf8'),expected,'Item list trace changed');
const steps=cases.flatMap(c=>c.steps);
console.log('Item lists',cases.length,'callbacks',steps.length,'steps',steps.filter(s=>s.refused).length,
  'refusals',labels.length,'FromLabel assertions');
