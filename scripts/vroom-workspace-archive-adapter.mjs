// Run Pi's archive transaction bodies over test tables at the same pin
// as the original callbacks. Only the database, clock and scheduler are
// supplied here. Read the actual placement, restore and cut checks.
import assert from 'node:assert/strict';
import {compile,part,source} from './vroom-people-conformance.mjs';
import {api as pi,file,invalid,forbidden} from './vroom-workspace-rules.mjs';
const tree=file('tree'),pending=file('pending-makes'),contract=file('contract');
const store=file('store'),objects=file('workspace-object'),kinds=source('test/things/kinds.ts');
const fn=(s,m)=>part(s,m,'\n}')+'\n}';
const method=(s,m)=>part(s,'\t'+m,'\n\t}')+'\n\t}';
const identity=x=>x,keys=new Proxy({},{get:(_,k)=>k}),columns=new Proxy({},{get:(_,k)=>k});
const query=()=>({where(predicate){this.matches=predicate(columns);return this;},
  orderBy(key,direction){assert.equal(direction,'asc');(this.order??=[]).push(key(columns));return this;}});
export const start=1700000000000;
export const reference=compile([
  part(contract,'export const AGENT_KEY_PREFIX','/** The beginning of a thing'),
  fn(file('tables'),'export function pathOf('),fn(file('checks'),'export function notWorkspaceBelow('),
  part(file('archive'),'export class ArchiveWrites'),
  fn(pending,'function workspaceOf('),
  'class Pending { #made; constructor(running){this.#made={running};}',
  method(pending,'makingIn('),method(pending,'madePending('),'}',
  'class TreeWrites { #t=tables;',method(tree,'async cut('),'}',
  fn(tree,'function lineOf('),fn(tree,'export function mustBeLive('),fn(tree,'export function liveRefusal('),
  fn(tree,'export function moveWorkspaceRefusal('),fn(tree,'function holdsRefusal('),
  part(store,'async function archivedOf(', '/** How many of a kind'),
  'function bindTree(store,caller,workspace){return {',
  part(objects,'archiveWorkspace: ({ workspace: below, archived }','moveWorkspace: ({ workspace: below, to }'),'};}',
  'function bindCut(tree,keptWrite,checks){return {',
  part(store,'removeWorkspace: async ({ workspace, parent, caller }','\n\t\t\t},')+'\n}};}',
  'function installSeed(MADE){let hooks;const Seeded={};function thingServer(_,__,value){hooks=value;}',
  part(kinds,'thingServer(host, Seeded, {','thingServer(host, Login, {'),'return hooks;}'
].join('\n'),{
  tables:keys,partyKey:pi.partyKey,sessionOf:identity,asWorkspace:identity,asThing:identity,
  permitted:(caller,make)=>caller===undefined?undefined:make(caller),tickCheck:pi.tickCheck,
  keptInside:async()=>()=>{},NOTHING_KEPT:()=>{},host:{},untilAborted:()=>new Promise(()=>{}),
  readAll:(q,a)=>q(a),invalid,messages:{message:key=>({key})},epochNow:()=>start,epochPlus:(a,b)=>a+b,
  NO_PARENT:'',NOT_ARCHIVED:0,NO_TIME:0,MISSING:{kind:'missing'},CUT:{kind:'cut'},
  query,Workspaces:'workspaces',Places:'places',Roles:'roles',Elevations:'elevations',
  eq:(k,v)=>r=>r[k]===v,gt:(k,v)=>r=>r[k]>v,prefix:(k,v)=>r=>r[k].startsWith(v),
  inArray:(k,values)=>r=>values.includes(r[k]),and:(...preds)=>r=>preds.every(f=>f(r)),not:f=>r=>!f(r),
},'{ArchiveWrites,TreeWrites,Pending,archivedOf,liveRefusal,moveWorkspaceRefusal,bindTree,bindCut,installSeed}');

export function archiveStore(f) {
  const {tx,rows}=f;
  let clock;
  const all=table=>table==='switches'?[]:rows(table);
  const db={...tx,
    get:(table,query)=>table==='archiveClock'?clock:tx.get(table,query),
    put:(table,r)=>table==='archiveClock'?(clock=r):tx.put(table,r),
    rows:(table,q)=>all(table).filter(q.matches).sort((a,b)=>{
      for(const key of q.order??[])if(a[key]!==b[key])return a[key]<b[key]?-1:1;
      return 0;
    }),
    updateWhere:(table,filter,changes)=>{
      for(const row of all(table).filter(filter(columns)))tx.update(table,row,changes);
    }};
  const live=at=>tx.get('workspaces',{workspace:at})?.archivedAt===0;
  const cache={workspaces:{
    get:({workspace})=>live(workspace)?tx.get('workspaces',{workspace}):undefined,
    index:name=>{assert.equal(name,'under');return {get:path=>rows('workspaces').filter(x=>!x.archivedAt&&x.pathText.startsWith(path))};}
  },places:{index:name=>{assert.equal(name,'here');return {get:at=>rows('places').filter(x=>!x.archivedAt&&x.workspace===at)};}}};
  const grants={row:(at,partyKey)=>{const row=tx.get('roles',{at,partyKey});return row?.archivedAt?undefined:row;},elevated:()=>false};
  const who=p=>({own:pi.partyKey(p),groups:[],audience:p.kind==='agent'?'agents':'people'});
  const walk=at=>cache.workspaces.get({workspace:at}).path.map(x=>({at:x,private:false})).reverse();
  const asks={reads:cache,who,roleAt:(p,at)=>pi.roleAt(p,walk(at),grants)};
  const rights=new pi.Own(asks);
  asks.answer=(at,_,p)=>live(at)?rights.ownAnswer(at,at,who(p)):undefined;
  const allow=permission=>{if(permission&&!permission.allowed(asks))throw permission.refusal();};
  const checks={put:(_,{permission,structure})=>{allow(permission);structure(asks);}};
  const tree=new reference.TreeWrites(),runs={value:[]},pending=new reference.Pending(runs);
  const archive=new reference.ArchiveWrites(keys,cache,(w,t)=>pending.makingIn(w,t));
  const changes=()=>({cut:[],archivedUnder:new Set(),archivedRemoved:new Set()});
  const engine={
    ...reference.bindCut(tree,fn=>fn(db,changes()),checks),
    async setArchived({caller,archived,...args}){
      const permission=caller?pi.tickCheck(args.parent,'move',caller):undefined;
      const check=c=>checks.put(db,c);
      const result=archived?await archive.archive(db,args,permission,check,()=>{}):
        await archive.restore(db,args,permission,check,changes(),start);
      return result.after;
    },
    archivedOf:ids=>reference.archivedOf({workspaces:{ofIds:({workspaces})=>rows('workspaces').filter(r=>workspaces.includes(r.workspace))}},ids,{}),
    pending:()=>pending.madePending({derive:([running],fn)=>fn([running.value])}),
    attach:({workspace,thing})=>{runs.value.push({args:{workspace,thing,made:{of:'thing'}},state:{attempts:0},phase:'running'});},
    complete:thing=>{runs.value=runs.value.filter(x=>x.args.thing!==thing);},
    live,cache,
    admission:(workspace,principal)=>{
      const caller=pi.actorOfPrincipal(principal);
      const mine=asks.answer(workspace,workspace,caller);
      return pi.admitWorkspace({workspace},principal,{get:()=>({answers:{[workspace]:mine},onPath:false}),derive:(values,fn)=>fn(values)});
    },
    bind:(caller,workspace)=>reference.bindTree(engine,caller,workspace),
    checkLive:workspace=>reference.liveRefusal(cache,workspace),
    place:(principal,at,id)=>{
      const placement=tx.get('places',{thing:id});
      if(!placement||placement.archivedAt||placement.workspace!==at||!live(at))return false;
      const side=pi.roleAt(who(pi.actorOfPrincipal(principal)),pi.homeWalkOf(id,walk(at)),grants);
      return side.role!=='none';
    },
  };
  return engine;
}
