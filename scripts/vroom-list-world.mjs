// Shared in-memory host for pinned Pi list callbacks. Pi supplies the
// role walks, item and share projections, writes and folded page ordering.
import {source,compile,part,world,tables} from './vroom-people-conformance.mjs';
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
  ...['answer(workspace:', 'thingAnswer(', 'listedThingAnswer(', '#answerOf(', '#ticksOn(', 'shareRole(', 'grantedRole(', 'inheritedRole(', 'whenPrivateRole(', 'agentsHere(', '#shareRole(', 'partiesOfKey(',
    'manages(', 'groupAccess(', '#partyPresentAt(', '#walk('].map(readMethod),
  part(file('access-rules'),'\t#partyRowsAt(','\n\t}')+'\n\t}','}',
  body(located,'export function locatedOf('),body(located,'function unnamed('),body(located,'function letInAtHome('),
  body(located,'function pathOf('),'const DENIED={kind:"denied"};',
  body(file('locate'),'export function locatedThing('),body(file('world'),'function targetOf('),
  part(file('contract'),'export const INVITE_KEY_PREFIX','/** The beginning of a thing'),
  body(file('contract'),'export function pluginOfName('),body(file('contract'),'export function partyOf('),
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
  part(list,'export function hereOf(', "/**\n * A keyed value's source"),
  part(file('labels'),'export function labelOf('),part(file('previews'),'export function inviteAgents('),
  part(file('invite-links'),'export function inviteLinks(', '/** Which All invite links list'),
  part(file('all-people'),'function* rolesOf('),part(file('role-persons'),'export function rolePersons('),
  body(tree,'export function isLive('),body(file('people'),'export function linkOpen('),
  body(file('cleanup'),'export function givenByAnother('),
  part(file('elevations'),'export class ElevationWrites'),
  body(file('entries'),'export function groupsOf('),
  part(file('access-rules'),'const NOT_ELEVATED:', ';')+';',
  part(file('role-at'),'export const NO_ROLE:', ';')+';',
].join('\n'),{...pi,invalid,forbidden,Pi,MISSING:{kind:'missing'},CUT:{kind:'cut'},NO_VIEW:'',NO_TARGET:'',NO_PARENT:'',NO_KIND:'',NOT_ARCHIVED:0,
  epochNow:()=>start,newFacts:()=>({}),NOT_KEPT:'',keptColumns:()=>({}),keptFromColumns:()=>null,
  notHere:()=>invalid('args','wrong home'),messages,asThing:identity,asWorkspace:identity,sessionOf:identity,
  admin:'admin',editor:'editor',Roles:'roles',AGENT_KEY_PREFIX:pi.partyKey({kind:'agent',session:''}),
  query:()=>({where:predicate=>predicate(new Proxy({},{get:(_,n)=>n}))}),
  and:(...fs)=>r=>fs.every(f=>f(r)),eq:(k,v)=>r=>r[k]===v,prefix:(k,v)=>r=>r[k].startsWith(v),
  opensWithOf:pi.opensWithOf},
  '{Tree,RoleWrites,Reads,mayNotMake,makeRefusal,makeWorkspaceRefusal,belowRefusal,moveRefusal,removeRefusal,thingsList,'+
  'managedList,locatedOf,locatedThing,compareNames,foldName,targetOf,shareList,shareRow,hereOf,partyInherited,privateLeaving,ElevationWrites,personRoles,rolePersons,inviteLinks,linkPeople,inviteAgents}');

export {api,original,path,Kit,Sealed,TestRoom,TestCrew,WorkspaceKinds,ThingsStore,ThingsList,ManagedThingsList,ids,identity};
export async function listWorld(){
  const f=await world(),{tx,store,rows,record}=f;
  const fixed={};
  const prep=compile(['const registered=new Map();function workspaceServer(_,kind,hooks){registered.set(kind.name,hooks.making);}',
    part(kinds,'workspaceServer(host, TestRoom, {','workspaceServer(host, TestStudio, {')].join('\n'),
    {TestRoom,TestCrew,Fixture,FIXED:fixed,host:{}},'registered');
  fixed.making=[];fixed.requires=[];
  const put=tx.put;
  tx.put=(table,row)=>{
    put(table,table==='things'?{...row,fixed:row.fixed??false,keptBy:row.keptBy??"",view:row.view??""}:['places','workspaces','elevations'].includes(table)?{archivedAt:0,...row}:row);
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
  const c=Object.fromEntries(['things','places','workspaces','persons','groups','roles','elevations','invites'].map(table=>
    [table,{get:k=>{const row=tx.get(table,k);return row?.archivedAt?undefined:row;},
      index:name=>({get:(id,kind)=>new Set(rows(table).filter(r=>!r.archivedAt && (name==='byParty'?r.partyKey===id:
        name==='bySource'?r.sourceKey===id:name==='byMaker'?r.madeByKey===id:
        name==='ofKind'?r.workspace===id&&r.kind===kind:table==='invites'?r.workspace===id:r.at===id)))})}]));
  c.persons.rows=()=>rows('persons');
  c.groupMembers={index:name=>({get:key=>rows('groupMembers').filter(r=>r[name==='byPerson'?'person':name==='bySource'?'sourceKey':'group']===key)})};
  const grants={row:(at,partyKey)=>c.roles.get({at,partyKey}),elevated:(at,partyKey)=>!!c.elevations.get({at,partyKey})};
  const walk=id=>pathOf(id).reverse().map(key=>({at:key,private:at(key).private}));
  const who=p=>{
    const entries=asks.partiesOfKey(pi.partyKey(p));
    entries.owner=!!p.person&&tx.get('persons',p)?.owner===1;
    return {...entries,entries,audience:p.kind==='agent'?'agents':'people'};
  };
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
    return asks.shareRole(p,id,{thing,given});
  };
  const asks=new api.Reads({reads:c,walkOf:walk,elevatedStep:grants.elevated,context:{telemetry:{}},who,roleAt,roleOn,accessOf,available:(at,id)=>accessOf(at).things.get(id),
    depths:id=>new Map(walk(id).map(({at},i)=>[at,i])),kinds:()=>lookup,blocked:()=>undefined,
    placeAtLeast:lookup.placeAtLeast,presentAt:(id,p)=>roleAt(p,id).role!=='none'});
  const enforce=check=>{if(!check.allowed(asks))throw check.refusal();};
  const rights=new pi.Own(asks);
  asks.ownAnswer=(...args)=>rights.ownAnswer(...args);
  const listRead={rules:asks,c,kinds:()=>lookup,pi:()=>'pi',now:()=>start};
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
  return {f,tx,store,rows,record,c,listRead,asks,at,who,roleAt,pathOf,home,prep};
}
