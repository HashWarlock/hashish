// Compare Pi's machine terminal reader, authorization, close dispatch,
// final teardown and binary frames. The driver supplies a clock, host and
// machine hooks and a narrow schema adapter. No process is launched
// by the reference. See docs/vroom/PI-LICENSE.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {isDeepStrictEqual} from 'node:util';
import {source,evaluate,save,revision} from './lib-pinned-roam.mjs';
const [repo]=process.argv.slice(2);
const pinned=name=>execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',revision+':'+name],
  {encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}});
const clip=(text,start,end)=>{
  const i=text.indexOf(start),j=end?text.indexOf(end,i+1):text.length;
  assert.ok(i>=0&&j>i,start);
  return text.slice(i,j);
};
const part=name=>source('plugins/terminals/'+name+'.ts');
const frame=evaluate(clip(pinned('packages/env/src/connection.ts'),'function wellFormed(', '/** The connection failed'),
  {Buffer},'frame');
const sortedSplices=evaluate(pinned('packages/chord/src/host/sorted-splices.ts'),
  {sameKey:(_,a,b)=>a.kept===b.kept,sameJson:isDeepStrictEqual},'sortedSplices');
const env=source('plugins/environments/contract.server.ts');
const machineDenial=evaluate(clip(env,'export function machineTick','/** Refuses '),
  {messages:{message:x=>x}},'machineDenial');
const paths=evaluate(source('src/api/v1/shared/full-paths.ts'),{},'PLACED_PATH_PATTERN');
const terminalPattern=part('contract').match(/TerminalId = str<TerminalId>\(\{ min: 1, max: (\d+), pattern: "([^"]+)"/);
const valid=(key,v)=>{
  if(key.kind==='obj')return !!v&&typeof v==='object'&&!Array.isArray(v)&&
    Object.keys(v).every(k=>Object.hasOwn(key.fields,k))&&Object.keys(key.fields).every(k=>valid(key.fields[k],v[k]));
  if(key.kind==='union')return key.all.some(k=>valid(k,v));
  if(key.kind==='opt')return v===undefined||valid(key.key,v);
  return key(v);
};
const tagOf=evaluate(part('kept-tag'),{
  str:()=>v=>typeof v==='string',int:({min})=>v=>Number.isInteger(v)&&v>=min,
  opt:key=>({kind:'opt',key}),obj:fields=>({kind:'obj',fields}),lit:n=>v=>v===n,union:all=>({kind:'union',all}),
  TerminalId:v=>typeof v==='string'&&v.length<=Number(terminalPattern[1])&&new RegExp(terminalPattern[2]).test(v),
  SessionId:v=>typeof v==='string',FolderPath:v=>typeof v==='string'&&v.length<=4096&&new RegExp(paths).test(v),
  checkValue:(key,v)=>valid(key,v)?undefined:'invalid'
},'tagOf');
const room='11111111-1111-4111-8111-111111111111',archived='22222222-2222-4222-8222-222222222222';
const workspace='33333333-3333-4333-8333-333333333333',machine='device';
const scope='pi.terminals.kept:'+workspace;
const linked=[['one','a',room,1,'Server','/code'],['two','b',room,2,'Shell','/repo'],
  ['three','c',archived,1,'Archive','/old']];
const held=new Map(linked.map(([terminal,kept,session,number,name,folder])=>
  [terminal,{row:{terminal,kept,session,number,name,location:{folder}}}]));
const events=[];
let failure='',listed=[],wait,now=0,readCount=0,lookups=0;
const machineSide={
  async list(s){assert.equal(s,scope);readCount++;now+=7;if(failure)throw Error(failure);return structuredClone(listed)},
  async close(s,id){assert.equal(s,scope);events.push('device:'+id);if(failure)throw Object.assign(Error('refused'),{code:failure})}
};
const host={scope,held:t=>held.get(t),close:async item=>{events.push('host:'+item.row.kept);
  if(failure)throw Error('refused')}};
const reach={workspace,machine,things:{answerOf:async ({workspace:id})=>{lookups++;return id===archived?null:{}}},
  keep:{value:{}},running:{value:host}};
const order={compare:(a,b)=>a.startedAt-b.startedAt||(a.kept<b.kept?-1:a.kept>b.kept?1:0),data:{}};
const {Reader,kill,admitUser}=evaluate(clip(part('machine-terminals'),'const REFRESH_MS'),{
  liveHost:h=>h,MachineTerminalOrder:order,tagOf,sortedSplices,codeOf:e=>e.code,killRefused:()=>Error('refused'),
  reachMachine:async()=>({terminals:machineSide}),callerKey:()=>'',allow:()=>true,deny:()=>false,
  Machine:{name:'machine'},callerOfPrincipal:p=>p,givesTo:()=>{},constant:v=>v,machineDenial,
  setTimeout:(run,ms)=>{wait={run,at:now+ms};return wait},clearTimeout:id=>{if(id===wait)wait=undefined}
},'({Reader,kill,admitUser})');
const admission=[];
for(const kind of ['person','agent','server'])for(const ticks of [[],['read'],['work'],['use']]){
  const allowed=admitUser({workspace,machine},{kind},{derive:(_,fn)=>fn([{[machine]:{implements:'machine',ticks}}])});
  admission.push({person:kind==='person',use:ticks.includes('use'),allowed});
}
assert.equal(admission.filter(v=>v.allowed).length,1);
const entry=(id,terminal,startedAt,name,exitCode=null)=>({id,startedAt,exitCode,tag:{
  owner:{kind:'session',session:terminal==='three'?archived:room},terminal,number:8,name,folder:'/before'}});
const a=entry('a','one',100,'Stale'),b=entry('b','two',100,'Shell'),c=entry('c','three',323,'Old',7);
const x=entry('x','orphan',-1.5,'Lost'),y=entry('y','loose',150.8,'Other');
const bad={...a,id:'malformed',tag:{...a.tag,terminal:'bad id'}};
const unowned={...a,id:'untagged',tag:null};
const windows={...y,id:'win',tag:{...y.tag,folder:'C:\\Users\\Test'}};
const tags=[null,{},a.tag,windows.tag,...['/','.','relative','/ok','/a//b','/x/../y','C:\\','C:/Dev','C:\\Dev\\',
  '\\\\host\\share\\','\\\\host\\share','\\\\host\\share\\proj','\\\\?\\share\\proj'].map(folder=>({...a.tag,folder})),
  {...a.tag,number:0},{...a.tag,name:42},{...a.tag,owner:{kind:'machine',session:room}},
  {...a.tag,extra:3},{...a.tag,terminal:'x'.repeat(65)},bad.tag];
const shapes=tags.map(tag=>({raw:JSON.stringify(tag),valid:!!tagOf(tag)}));
const first=[c,b,unowned,x,a,bad];
const traces=[first,first,[a,c,{...b,exitCode:4},y],[a,b,c],[a,b,c],'unreachable','refused',
  [b,a,c],[b,a,c],[],[x,y,windows],[],[a,b],[c,b,y],[]];
let note;
const reader=new Reader(reach,{advance:event=>{note=event}},{});
const passes=[];
for(const [i,input] of traces.entries()){
  const start=i===0?0:wait.at;
  now=start;note=undefined;lookups=0;
  failure=typeof input==='string'?input:'';
  listed=failure?[]:input;
  const before=readCount;
  const initial=i?undefined:await reader.start();
  if(i){
    const run=wait.run;run();
    for(let j=0;j<100&&!wait;j++)await Promise.resolve();
  }
  assert.equal(readCount,before+1);
  assert.equal(wait.at,now+5000);
  const kind=initial?'replace':!note?'unchanged':note.kind==='failed'?'failed':note.ops[0][0]==='r'?'replace':'patch';
  const values=initial??note?.value??[];
  const rows=values.map(v=>({id:v.kept,session:v.owner.session??'',archived:v.owner.live===false,
    number:v.number,name:v.name,folder:v.folder??'',started:v.startedAt,exit_code:v.exitCode}));
  const changes=kind==='patch'?note.ops.map(o=>[o[2],o[3],o[4].length]):[];
  passes.push({start,due:wait.at,body:JSON.stringify(failure?{code:'EIO',message:failure}:{terminals:listed}),
    failure,lookups,kind,rows,changes});
}
reader.stop();assert.equal(wait,undefined);
const kills=[];
for(const [key,error] of [['a',''],['a','EIO'],['x',''],['x','EIO'],['x','ENOENT'],['absent','ENOENT']]){
  events.length=0;listed=first;failure='';
  const original=machineSide.list;
  machineSide.list=async s=>{const rows=await original(s);failure=error;return rows};
  let ok=true;try{await kill(reach,key,{})}catch{ok=false}
  machineSide.list=original;kills.push({key,error,ok,via:events.at(-1)});
}
const closes=[];
let resources=[];
const final=evaluate(clip(source('test/kept-terminals.ts'),'export async function closeTerminalScope','/** A connection of'),
  {context:{},daemonConnection:f=>f({}),listTerminals:async(_,s)=>resources.filter(x=>x.scope===s),
   closeTerminal:async(_,s,id)=>{closes.push(id);if(id==='refused')throw Error('refused');
     resources=resources.filter(x=>x.scope!==s||x.id!==id)}},'closeTerminalScope');
resources=['first','refused','ended','detached'].map(id=>({id,scope}));
resources.push({id:'foreign',scope:'elsewhere'});
let errors=0;
try{await final(scope,{close:async()=>{closes.push('page');throw Error('page')}},
  {close:async()=>{closes.push('server')}})}catch(e){errors=e.errors.flat(Infinity).length}
assert.equal(errors,2);assert.deepEqual(resources.map(v=>v.id),['refused','foreign']);
const frames=[[1,1,{op:'hello',protocol:1}],[1,2,{op:'ptyList',scope}],[1,3,{op:'ptyClose',scope,id:'a'}],
  [1,4,{op:'ptyAttach',scope,id:'a',from:15}],[4,15,{kind:'output',offset:15},[0,255,97]],
  [2,4294967295,{exitCode:7}],[3,18,{code:'ENOENT',message:'gone'}],[5,4,{}]]
  .map(([kind,id,body,payload=[]])=>({kind,id,text:JSON.stringify(body),payload:Buffer.from(payload).toString('hex'),
    hex:frame(kind,id,body,Buffer.from(payload)).toString('hex')}));
save('internal/roomterminal/testdata/pi-terminal-machines.json',{admission,shapes,passes,kills,closes,errors,frames});
console.log('PASS Pi machine reader',passes.length,'passes,',admission.length,'admissions,',shapes.length,
  'tags,',kills.length,'close decisions,',closes.length,'teardown steps,',frames.length,'frames');
