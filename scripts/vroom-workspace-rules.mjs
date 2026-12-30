// Test-only adapter for Pi's role tables, access and write checks. Read
// exactly the same Git object as the callbacks, never the working tree.
import {runInNewContext} from 'node:vm';
import {setFlagsFromString} from 'node:v8';
import {compile,part,source} from './vroom-people-conformance.mjs';
export const file=n=>source('src/things/'+n+'.ts');
const stub=(text,start)=>part(text,start,'\n}\n')+'\n}';
const take=(text,...markers)=>markers.map(m=>stub(text,m));
const access=file('access-rules'),tree=file('tree'),rules=file('rules'),rungs=file('rungs');
const checks=file('checks'),rows=file('role-rows'),workspace=file('workspace'),object=file('workspace-object');
const contract=file('contract'),picker=file('picker'),labels=file('list-rows'),kinds=source('test/things/kinds.ts');
const no=x=>x,messages={message:key=>({key})};
export const invalid=(_,msg,details)=>Object.assign(Error(msg),{code:'invalid',details});
export const forbidden=(msg,details={message:{key:'notGiven'}})=>Object.assign(Error(msg),{code:'forbidden',details});
const method=(name)=>part(access,'\t'+name,'\n\t}')+'\n\t}';
const code=[
  part(file('archive'),'const ARCHIVED: ArchivedAfter','const LIVE: ArchivedAfter')+
    part(file('archive'),'const LIVE: ArchivedAfter',';')+';',
  part(contract,'export const AGENT_KEY_PREFIX','/** The beginning of a thing'),
  part(contract,'export function managedByKey','/** The manager whose key'),
  part(rungs,'export const RUNGS =',';')+';',part(rungs,'const ADMIN_PARTY:', '/** A rung per party'),
  part(rungs,'export function reachOf'),stub(file('interface'),'export function reachesOf('),
  stub(file('declaration'),'export function covers('),part(file('rung-table'),'const NONE:'),
  'const {roleAt,NO_ROLE}=(()=>{',part(file('role-at'),'export const NO_ROLE'),'return {roleAt,NO_ROLE}})();',part(file('thing-rung'),'export function homeWalkOf'),
  part(rules,'export const GONE:', 'export function ticksThrough('),
  'const methods={'+part(workspace,'present: { label: messages.message("tickPresent")','\n\t},\n});')+'};',
  "const WORKSPACE_KIND='pi.things.workspace';",
  'const levels='+part(workspace,'...reachesOf(WORKSPACE_KIND, {','\n\t},\n\troles:').slice(3).trimEnd().slice(0,-1)+';',
  'const table=rungTableOf(Object.entries(methods).map(([name,{gives}])=>({name,gives,here:false,for:name==="request"?"people":"all",atLeast:levels[name]??ADMIN_REACH})),WORKSPACE_KIND);',
  'const WORKSPACE_ITEM={value:{name:WORKSPACE_KIND,contract:{version:1},table}};',
  part(workspace,'const INTERNAL_TICKS:','/** What a workspace kind declares'),
  'class Own {constructor(asks){this.asks=asks;} ownRole(at,_,who){const found=this.asks.roleAt(who,at);return found.role==="none"?undefined:found;}',
  '#line(workspace){return this.asks.reads.workspaces.get({workspace});} presentAt(at,who){return this.asks.roleAt(who,at).role!=="none";} #makes(){return [];}',
  method('ownAnswer(workspace:'),'}',
  ...take(access,'export function placeShortfall('),
  ...take(picker,'export function offers(','export function managesGroup('),
  ...take(checks,'export function offerCheck(','export function moveCheck(','export function placeCheck(',
    'export function tickCheck(','export function shareCheck(','function sharesThing(','function holds('),
  ...take(tree,'function lineOf(','function oneHere(','export function mustBeLive(','export function livesHereRefusal(',
    'export function livesAt(','export function comesDownTo(','export function switchRefusal(',
    'export function removeRefusal(','function notHere('),
  ...take(rows,'export function roleRowRefusal(','export function usableAt(','export function outsideSubtree('),
  'const bareAt=((sharesThing)=>{',stub(labels,'function bareAt('),
  'return bareAt;})((r,here,id)=>!!r.rules.available(here.workspace,id) && r.rules.roleOn(here.who,here.workspace,id).role==="admin" && here.own.ticks.includes("share"));',
  stub(labels,'function placesHere('),
  ...take(object,'function presentInfo(','function inertInfo(','function admitWorkspace('),
  ...take(file('callers'),'export function sourceOfPrincipal(','export function actorOfPrincipal('),
  ...take(file('tables'),'export function opensWithOf(','export function opensColumnsOf('),
  ...take(file('line-infos'),'function infoOf('),
  stub(source('test/until.ts'),'export async function collected('),
  'const creation=new Map();function workspaceServer(_,kind,hooks){creation.set(kind.name,hooks.making);}',
  part(kinds,'workspaceServer(host, TestLeaf, {', 'thingServer(host, Seeded, {'),
  part(kinds,'export const Defaults =','\n});')+'\n});',
  part(kinds,'export const Guard =','\n});')+'\n});',
].join('\n');
const area={name:'test.area'},sessionKind={name:'test.session'};
export const api=compile(code,{
  setFlagsFromString,runInNewContext,setImmediate,host:{},TestLeaf:{name:'test.leaf'},LEAF:{made:[],gone:[]},TestArea:area,TestSession:sessionKind,session:true,
  MADE:{making:[]},ids:{view:no},label:no,testNames:{thing:(name,info)=>({name:'test.'+name,...info})},
  invalid,forbidden,messages,THINGS_PLUGIN:'pi.things',NO_PARENT:'',NO_KIND:'',NO_VIEW:'',NOT_ARCHIVED:0,NOT_KEPT:'',
  admin:'admin',editor:'editor',participant:'participant',viewer:'viewer',asThing:no,asWorkspace:no,sessionOf:no,
  NEEDS_RUNG:{admin:'needsAdmin'},thingItemKey:no,MANUAL:{kind:'manual'},keptFromColumns:()=>null,
  shows:()=>true,MISSING:{kind:"missing"},CUT:{kind:"cut"},NO_TIME:0,NO_TICKS:[],
  DENIED:null,callerKey:no,heldIdOf:no,Gives:'Gives',OnPath:'OnPath',allow:no,
},'{ARCHIVED,LIVE,methods,Own,reachOf,rungTableOf,ticksAt,ticksOfRole,partyKey,managedByKey,roleAt,thingRole,thingSideOf,homeWalkOf,accessHere,partyRungsOf,placeShortfall,'+
   'shareCheck,moveCheck,placeCheck,offerCheck,tickCheck,switchRefusal,livesAt,livesHereRefusal,comesDownTo,removeRefusal,'+
   'roleRowRefusal,sourceOfPrincipal,actorOfPrincipal,creation,Guard,Defaults,oneHere,opensColumnsOf,opensWithOf,presentInfo,inertInfo,infoOf,bareAt,placesHere,admitWorkspace,collected}');
