// Isolate the pinned request writer, declaration interpreter, role walk
// and inbox projection. The scheduler, column indexes, schema primitives
// and synthetic identities below substitute only for the Pi test host.
import assert from 'node:assert/strict';
import {makeForms} from './vroom-make-adapter.mjs';
import {compile,part} from './vroom-people-conformance.mjs';
import {api as pi,file,forbidden,invalid} from './vroom-workspace-rules.mjs';
import {rules} from './vroom-request-rules-conformance.mjs';

const tables={Requests:'requests',RequestAddressees:'request-addressees',RoleRequestInvocations:'roleInvocations',
  ElevationApprovals:'approvals',RequestConversations:'conversations'};
const id=x=>x;
const messages={message:key=>({key})};
const columns=new Proxy({},{get:(_,key)=>key});
const query=()=>({
  matches:()=>true,compare:()=>0,
  where(test){const pred=test(columns),prev=this.matches;this.matches=r=>prev(r)&&pred(r);return this;},
  orderBy(select,order){const key=select(columns),sign=order==='desc'?-1:1;
    this.compare=(a,b)=>sign*(a[key]<b[key]?-1:a[key]>b[key]?1:0);return this;}
});
const eq=(key,value)=>r=>r[key]===value;
const common={invalid:(_,msg,details)=>Object.assign(invalid(_,msg,details),{reason:'args'}),forbidden,messages};
const leaf=(test)=>value=>test(value)?undefined:'value';
export const schemas={
  obj:fields=>v=>v&&typeof v==='object'&&!Array.isArray(v)&&Object.keys(fields).length===Object.keys(v).length&&
    Object.entries(fields).every(([key,check])=>check(v[key])===undefined)?undefined:'object',
  str:()=>leaf(x=>typeof x==='string'),bool:()=>leaf(x=>typeof x==='boolean'),int:()=>leaf(Number.isSafeInteger),
};
const RUNGS=['viewer','participant','editor','admin'];
const define=compile(part(file('request-type'),'export function defineRequest'),{
  ...common,...schemas,...rules,RUNGS,schemaFingerprint:(_,tag)=>tag,
  checkValue:(schema,v)=>schema(v),isJsonValue:v=>v!==undefined,
},'defineRequest');
export const plugin=prefix=>({request:(short,decl)=>define(prefix+'.'+short,decl)});
export const Question=compile(part(file('request-question'),'export const Question'),{
  ...common,thingsPlugin:plugin('pi.things'),participant:'participant',
  QuestionInput:leaf(x=>typeof x.question==='string'&&[...x.question].length>0&&[...x.question].length<=4000&&
    (!x.choices||Array.isArray(x.choices)&&x.choices.length>=2&&x.choices.length<=10&&x.choices.every(y=>typeof y==='string'&&[...y].length>0&&[...y].length<=400))),
  QuestionAnswer:schemas.obj({text:schemas.str()}),
},'Question');
const ElevationWhy=leaf(v=>typeof v==='string'&&[...v].length>=1&&[...v].length<=500);
const ElevationAnswer=schemas.obj({workspace:schemas.str(),until:leaf(v=>Number.isSafeInteger(v)&&v>=0)});
const ElevationInput=leaf(v=>v&&typeof v==='object'&&!Array.isArray(v)&&
  (!Object.keys(v).length||Object.keys(v).length===1&&Number.isSafeInteger(v.renewal?.lasted)&&v.renewal.lasted>=0&&
  (v.renewal.workspace===undefined||typeof v.renewal.workspace==='string')));
export const AskElevation=compile(part(file('request-builtins'),'export const AskElevation','const Input = obj'),{
  thingsPlugin:plugin('pi.things'),admin:'admin',ElevationAnswer,ElevationInput,
},'AskElevation');
export const AskRole={name:'pi.things.role',workerRaise:true};
const stub=(name,from)=>part(file(name),from,'\n}\n')+'\n}';
export const {ThingRequestForm,ThingRequestAnswer,ThingRequest}=makeForms(plugin);
export const {RequestStore,mayAnswer,requestHeadOf}=compile([
  stub('tree','function lineOf('),stub('tree','export function isLive('),
  part(file('request-elevation'),'export function elevationAskPath'),
  stub('elevations','export function elevationRefusal('),
  part(file('rungs'),'export function reaches(rung:'),
  part(file('contract'),'export function sourceKey','/** The beginning of a thing'),
  part(file('request-contract'),'export function publicRequestOutcome','const RequestViewFields'),
  part(file('request-store'),'export class RequestStore'),
].join('\n'),{...common,...tables,RUNGS,Question,roleAt:pi.roleAt,AskRole,AskElevation,
  ELEVATION_KEY:'admin',ElevationAnswer,ElevationInput,ElevationWhy,shareCheck:pi.shareCheck,
  MISSING:{kind:'missing'},CUT:{kind:'cut'},NO_PARENT:'',liveRefusal:(c,at)=>{if(c.workspaces.get({workspace:at})?.archivedAt!==0)throw invalid('args','inactive session');},
  ThingRequestForm,ThingRequestAnswer,ThingRequest,NO_PERSON:'',NO_TIME:0,NO_WORKSPACE:'',sessionOf:id,
  epochNow:()=>active.now(),epochPlus:(a,b)=>a+b,uuidv7:()=>active.uuid(),
  query,eq,and:(...tests)=>row=>tests.every(test=>test(row)),lt:(k,v)=>row=>row[k]<v,
  inArray:(k,set)=>row=>set.includes(row[k]),gt:(k,v)=>row=>row[k]>v,isNull:k=>row=>row[k]==null,not:f=>row=>!f(row),
  QuestionAnswer:schemas.obj({text:schemas.str()}),checkValue:(schema,v)=>schema(v),reportError:e=>{throw e;},
},'{RequestStore,mayAnswer,requestHeadOf}');

let active;
export function reference(f,now,observeRows=(_,rows)=>rows,deliveries={},grants={},makeKinds={}) {
  const forms=new Map([[Question.name,{value:Question}]]);
  const data=new Map(['forms',...Object.values(tables)].map(name=>[name,new Map()]));
  const list=table=>[...data.get(table).values()];
  const key=(t,x)=>t===tables.RoleRequestInvocations?[x.session,x.workspace,x.role,x.invocation].join('/'):
    t===tables.ElevationApprovals?x.session:t==='forms'?x.type:t===tables.RequestConversations?x.request+'/'+x.conversation:t===tables.RequestAddressees?x.request+'/'+x.person:x.request;
  const tx={
    get:(t,q)=>data.get(t).get(key(t,q)),
    put:(t,r)=>data.get(t).set(key(t,r),r),
    rows:(t,q)=>observeRows(t,list(t).filter(q.matches).sort(q.compare)),
    delete:(t,r)=>data.get(t).delete(key(t,r)),
    deleteWhere(t,q){for(const r of list(t).filter(q(columns)))tx.delete(t,r);},
    update(t,q,change){const r=tx.get(t,q);assert.ok(r);tx.put(t,{...r,...change});},
    updateWhere(t,q,change){for(const r of list(t).filter(q(columns)))tx.update(t,r,change);},
    check:fn=>fn(),
  };
  const line=workspace=>f.tx.get('workspaces',{workspace});
  const walkOf=at=>line(at)?.archivedAt===0?line(at).path.map(x=>({at:x,private:line(x).private})).reverse():[];
  const row=(at,partyKey)=>f.tx.get('roles',{at,partyKey});
  const elevated=(at,partyKey)=>{const e=f.tx.get('elevations',{at,partyKey});return !!e&&(!e.until||e.until>now());};
  const who=p=>({parties:{own:pi.partyKey(p),groups:[]},audience:'people'});
  const roleAt=(who,at)=>pi.roleAt(who.parties,walkOf(at),{row,elevated});
  const indexed=(t,k)=>({get:q=>f.tx.get(t,q),index:()=>({get:x=>f.rows(t).filter(r=>r[k]===x)})});
  const c={persons:indexed('persons','owner'),roles:indexed('roles','at'),elevations:indexed('elevations','at'),
    groupMembers:indexed('groupMembers','group'),workspaces:indexed('workspaces','parent')};
  const reads={c,rules:{who,walkOf,roleAt,elevatedStep:elevated,presentAt:(at,p)=>roleAt(p,at).role!=='none'}};
  Object.assign(reads.rules,{reads:c,catalog:()=>({workspaceKind:kind=>({agent:kind==='test.session'})}),
    answer:(at,_,party)=>({ticks:roleAt(who(party),at).role==='admin'?['share']:[]})});
  let raising=false,change=0;
  active={now,uuid:()=>raising?f.mint():'change-'+(++change)};
  const requests=new RequestStore({table:id},'forms',()=>reads,()=>forms,deliveries,grants,makeKinds);
  async function raise(args){
    raising=true;
    try{return await requests.raise(tx,args);}finally{raising=false;}
  }
  async function raiseSession(session,args){
    raising=true;
    try{return await requests.raiseSession(tx,session,args);}finally{raising=false;}
  }
  const rights=(workspace,principal)=>{
    if(principal.kind==='server')return {present:true,request:false,share:true};
    const party=pi.actorOfPrincipal(principal),p=who(party).parties;
    p.audience=party.kind==='agent'?'agents':'people';
    const own=new pi.Own({reads:c,roleAt:(p,at)=>roleAt({parties:p},at)});
    const mine=own.ownAnswer(workspace,workspace,p);
    const admission=pi.admitWorkspace({workspace},principal,{get:()=>({answers:{[workspace]:mine},onPath:false}),derive:(vs,fn)=>fn(vs)});
    return {present:!!admission,request:admission?.granted.includes('request')??false,share:admission?.granted.includes('share')??false};
  };
  const allowed=(request,person)=>{
    const r=tx.get('requests',{request}),m=tx.get('request-addressees',{request,person});
    return {respond:!!m?.eligible&&requests.mayRespond(requestHeadOf(r),person),withdraw:!!r&&r.by.kind==='person'&&r.by.person===person};
  };
  const outcome=request=>{const r=tx.get('requests',{request});return r?(r.outcome??{kind:'open'}):{kind:'gone'};};
  async function expire(){
    for(const row of list('requests'))if(!row.outcome&&row.expiresAt<=now())await requests.applyDeadline(tx,{request:row.request,at:row.expiresAt},{});
  }
  function remove(ids){
    for(const t of ['requests','request-addressees'])for(const row of list(t)){
      const r=tx.get('requests',row);
      if(!r||ids.includes(r.workspace))tx.delete(t,row);
    }
  }
  return {requests,tx,forms,list,allowed,raise,raiseSession,rights,outcome,expire,remove,roles:reads.rules,
    checkpoint:()=>structuredClone(data),
    restore:copy=>{for(const [name,rows] of copy)data.set(name,rows);}};
}
