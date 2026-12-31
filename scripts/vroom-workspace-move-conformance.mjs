// Replay Pi's move guards, loss selection and disclosure functions. The
// test adapter supplies in-memory indices and granted ticks. Directory
// writes, scopes and stored-choice readers are exercised separately in V.
import assert from 'node:assert/strict';
import {readFileSync,writeFileSync} from 'node:fs';
import {source,part,compile,revision,mode} from './vroom-people-conformance.mjs';

const file=name=>source('src/things/'+name+'.ts');
const body=(text,start)=>part(text,start,'\n}\n')+'\n}';
const read=file('move-read'), checks=file('checks'), tree=file('tree'), rungs=file('rungs');
const pi=compile([
  body(read,'export function mayGo('),body(read,'export function takesNothing('),
  body(checks,'export function moveWorkspaceCheck('),body(checks,'function holds('),
  body(tree,'export function moveWorkspaceRefusal('),body(tree,'function holdsRefusal('),
  part(rungs,'export const RUNGS =',';')+';',part(rungs,'export function higherRole'),
  part(file('role-at'),'export const NO_ROLE'),
  part(file('move-report'),'export function moveLosses(')
].join('\n'),{
  invalid:(_code,_reason,details)=>Error(details.message),
  messages:{message:k=>k},notWorkspaceBelow:()=>Error('notWorkspaceBelow'),
  mustBeLive:(c,id)=>c.workspaces.get({workspace:id}),
  hereOf:r=>r.here,shareRow:r=>r.share
},'{mayGo,takesNothing,moveWorkspaceCheck,moveWorkspaceRefusal,moveLosses,reportedLosses}');
let callbacks=0;
compile(part(source('test/things/move-read.test.ts'),'const moved ='),{
  assert,ids:{workspace:x=>x},mayGo:pi.mayGo,describe:(_,f)=>f(),it:(_,f)=>{f();callbacks++;}
},'true');
assert.equal(callbacks,1);
const bools=(n,run)=>Array.from({length:2**n},(_,mask)=>
  run(...Array.from({length:n},(_,i)=>!!(mask&(1<<i)))));
const subject={workspace:'child',parent:'from',to:'to'};
const picker=bools(4,(move,leaf,current,self)=>pi.mayGo(subject,{
  workspace:self?'child':current?'from':'to',move,leaf
}));
const permissions=bools(3,(parent,to,child)=>{
  const caller={kind:'person',person:'viewer'};
  const map={from:parent?'move':'',to:to?'move':'',child:child?'share':''};
  return pi.moveWorkspaceCheck(subject,caller).allowed({answer:(w,target,who)=>{
    assert.equal(w,target);assert.equal(who,caller);
    return {ticks:[map[w]]};
  }});
});
const decisions=bools(5,(edge,same,descendant,declared,container)=>{
  const child={workspace:'child',kind:'area',pathText:'/from/child/',parent:edge?'from':'stale'};
  const to={workspace:'to',kind:'target',pathText:descendant?'/from/child/below/':'/to/'};
  const c={workspaces:{get:({workspace})=>workspace==='child'?child:to}};
  const kinds=k=>k==='area'?(declared?{leaf:false}:undefined):{leaf:!container};
  try{
    pi.moveWorkspaceRefusal(c,kinds,{...subject,to:same?'from':'to'},{kind:same?'there':'move'});
    return same?2:5;
  }catch(error){
    const result={notWorkspaceBelow:1,moveIntoItself:3,notMovedHere:4,leafHoldsNoWorkspaces:6}[error.message];
    assert.ok(result,error.message);return result;
  }
});
const empty=bools(8,(items,unseen,parties,hidden,roles,invites,choices,archivedLeftOut)=>
  pi.takesNothing({things:items?[1]:[],unseenThings:+unseen,parties:parties?[1]:[],
    unseenParties:+hidden,groupUses:{roles:+roles,invites:+invites},choices:choices?[1]:[],archivedLeftOut}));
const partyKey='person/visitor';
function loss({above=true,given=false,replaced=false,retained=false,agent=false,
  grant=false,admin=false,closed=false,stays=false,local=false}){
  const now=new Map(),then=new Map();
  if(given)now.set('x',{kind:'tool',at:above?'from':'child'});
  if(retained)then.set('x',{kind:'tool',at:'to'});
  if(replaced)then.set('y',{kind:'tool',at:'to'});
  const rows=new Map();
  if(grant)rows.set('from',{role:admin?'admin':'editor',extras:[],partyKey});
  if(stays)rows.set('to',{role:'editor',extras:[],partyKey});
  if(local)rows.set('child',{role:'editor',extras:[],partyKey});
  const empty=new Map();
  const c={workspaces:{get:()=>({private:closed})},
    roles:{get:({at})=>rows.get(at),index:()=>({get:at=>rows.has(at)?[rows.get(at)]:[]})},
    elevations:{index:()=>({get:()=>empty})}};
  const rules={accessOf:w=>({things:w==='child'?now:then}),
    newAgentsTicks:()=>agent?['use']:[],elevatedStep:()=>false,
    walkOf:w=>(w==='child'?['child','from','pi']:['to','pi']).map(at=>({at,private:at==='child'&&closed})),
    partiesOfKey:key=>({own:key,groups:[]})};
  return pi.moveLosses({rules,c,kinds:()=>({overrides:()=>replaced})},subject);
}
const items=bools(5,(above,given,replaced,retained,agent)=>
  loss({above,given,replaced,retained,agent}).things.length===1);
const members=bools(5,(grant,admin,closed,stays,local)=>
  loss({grant,admin,closed,stays,local}).parties.length===1);
const disclosure=bools(4,(present,canRead,here,shared)=>{
  const record={thing:'x',kind:'test.board',name:'Plan',extra:'private'};
  const lost={partyKey,name:'Example',owner:false,elevation:{},extrasHere:[]};
  const r={c:{things:{get:()=>present?record:undefined}},
    rules:{answer:()=>canRead?{}:undefined},here:here?{}:undefined,share:shared?lost:undefined};
  const a=pi.reportedLosses(r,'from',{}, {things:['x'],parties:[partyKey]},{roles:0,invites:0});
  if(a.parties.length)assert.deepEqual(a.parties,[{partyKey,name:'Example'}]);
  if(a.things.length)assert.deepEqual(a.things,[{thing:'x',kind:'test.board',name:'Plan'}]);
  return [2*a.things.length+a.unseenThings,2*a.parties.length+a.unseenParties];
});
const cases={picker,permissions,decisions,empty,items,members,disclosure};
const output=JSON.stringify({revision,callbacks,...cases},null,2)+'\n';
const path=new URL('../hashish/internal/roomroles/testdata/pi-workspace-move.json',import.meta.url);
if(mode==='--write')writeFileSync(path,output);
else assert.equal(readFileSync(path,'utf8'),output,'Pinned workspace move outputs changed');
console.log('PASS',callbacks,'Pi callback and',Object.values(cases).flat().length,'move cases');
