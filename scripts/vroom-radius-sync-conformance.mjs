// Run Pi's field checks, account lock and keepOne implementation. Local
// doubles supply transaction drafts, identities, signed-in state and rows.
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {readFileSync,writeFileSync} from 'node:fs';
import {source,compile,part,mode,revision} from './vroom-people-conformance.mjs';
import {file,forbidden} from './vroom-workspace-rules.mjs';
import {body,policy} from './vroom-creation-rules.mjs';

const messages={message:(key,by)=>({key,by})};
class ChordError extends Error { constructor(arg){super(arg.message);Object.assign(this,arg);} }
const isChordError=(error,code)=>error?.code===code;
const core=compile([
  body(file('world-rows'),'export function sameValue('),
  ...['lockRefusal','checkLocks','policyNow','isLockRefusal','isKeptRefusal','protects','keptRefusal']
    .map(name=>body(file('policy'),'export function '+name+'(')),
].join('\n'),{isChordError,forbidden,messages,ChordError,refusalKey:e=>e.details.message.key},
'{lockRefusal,checkLocks,keptRefusal,policyNow,isLockRefusal,isKeptRefusal}');
const cases=[], path='test/things/policy.test.ts';
compile(part(source(path),'describe("locked fields",','describe("protects",'),{
  ...core,...policy,NOTE:{kind:'pi.test.note'},assert,isChordError,BACKGROUND_CONTEXT:{},
  withAbortSignal:abortSignal=>({abortSignal}),describe:(_,fn)=>fn(),it:(title,fn)=>cases.push({title,fn}),
},'{}');
assert.equal(cases.length,4);
for(const {title,fn} of cases){await fn();console.log('passed',title);}
const radius=name=>source('plugins/radius/'+name+'.ts');
const radiusPlugin={name:'pi.radius',id:s=>'pi.radius.'+s};
const kind=radiusPlugin.id('account'),RadiusAccount={name:kind};
const RadiusModels={name:radiusPlugin.id('models')},McpServerKind={name:'pi.mcp.server'};
const account={thing:{value:'seed'}},snapshot={value:policy.now([])};
const access={},open={value:true},kinds={value:new Map()};
const effect=compile(body(file('policy-serve'),'export function effectsOpen('),
  {PolicySnapshots:snapshot,ThingKinds:kinds},'effectsOpen');
const policySnapshot=()=>snapshot;
const accountLock=compile(body(radius('account-lock'),'export function accountLock('),
  {policySnapshot,RadiusAccount,OneThing:account,...core},'accountLock');
const contributions=[];
const contribute=(_,id,fn)=>{
  if(id.endsWith('-kept'))fn({contribute:(r,value)=>contributions.push(value)});
};
const definitions={radiusPlugin,RadiusAccount,RadiusModels,McpServerKind,contribute,LockedKeeps:{},
  McpSync:{},ProviderSync:{}};
const mcp=compile(part(radius('mcp-sync'),'const SOURCE ='),definitions,'{serveMcpSync,MCP_KEY,mcpUrl}');
const provider=compile(part(radius('provider-sync'),'export const MODELS_KEY ='),definitions,'{serveProviderSync,MODELS_KEY}');
const host={serve(){}};
mcp.serveMcpSync(host);
provider.serveProviderSync(host);
assert.equal(contributions.length,2);
const kept=compile(part(radius('kept-thing'),'export const FIRST_KEPT ='),{
  ...core,policySnapshot,RadiusAccount,accountLock,RadiusAccess:access,ThingKinds:kinds,
  effectsOpen:()=>open,Things:'things',reportError:(msg,e)=>{assert.equal(e.message,'archived');},
},'{keepOne,FIRST_KEPT}');
kinds.value.set(kind,{});
const fields=['tools','models'];
const steps=[];
for (const [i,field] of fields.entries()){
  const item=contributions.find(c=>c.lock.field===field);
  const id='derived-'+field, doc={value:kept.FIRST_KEPT()},events=new Map();
  let exists=false,archived=false,tries=0;
  const tx=async fn=>{
    const draft=structuredClone(doc.value);
    const checks=[];
    await fn({draft:async()=>draft,check:c=>checks.push(c)});
    for(const c of checks)c();
    doc.value=draft;
  };
  const things={
    nameOf:async({thing})=>{assert.equal(thing,id);return exists?'ours':null;},
    remove:async({thing})=>{
      assert.equal(thing,id);
      if(archived)throw new Error('archived');
      const denied=core.keptRefusal(snapshot.value,thing,'thing');
      if(denied)throw denied;
      exists=false;
    }
  };
  const self={registry:x=>x,get:x=>x==='things'?things:account,tx,
    derive:(items,fn)=>({get value(){return fn(items.map(x=>x.value));}}),
    on:(signal,cb)=>events.set(signal,cb)};
  const follow=()=>events.get(access)({}, {});
  const sync=kept.keepOne(self,doc,field,item.kind,field,async()=>{tries++;exists=true;return id;});
  const lock=(state,value)=>{
    const ls=new Map([[field,value===undefined?{kind:'frozen'}:{kind:'value',value}]]);
    const entry={...policy.lockOf('seed',ls),kind:state};
    snapshot.value=policy.now([],{keeps:new Map([[id,item.lock]])});
    if(state==='locked')snapshot.value.locked.set(kind,entry);
    if(['applying','heldClosed'].includes(state))snapshot.value.gates.set(kind,entry);
    open.value=effect(self,kind).value;
  };
  access.value=undefined;
  lock('none');
  for(const action of ['start','connect','disconnect','reconnect','off','on','manual','reconnect',
      'on','archive','off','restore','off','gate','off','open','closed','locked','off','cut',
      'archive','lockedOff','restore','follow','clear','on','disconnect']){
    let error='';
    try{
      if(action==='on'||action==='off')await sync.setOn(action==='on',{});
      else {
        if(action==='connect'||action==='reconnect')access.value={gateway:'https://radius.example///'};
        if(action==='disconnect')access.value=undefined;
        if(action==='gate')lock('applying');
        if(action==='open'||action==='clear')lock('none');
        if(action==='closed')lock('heldClosed');
        if(action==='locked'||action==='lockedOff'){
          const on=action==='locked';
          lock('applying',on);
          await sync.writeSwitch(on,{});
          await follow();
          lock('locked',on);
        }
        if(action==='archive'||action==='restore')archived=action==='archive';
        if(action==='manual'||action==='cut')exists=false;
        await follow();
      }
    }catch(e){error=e.details?.message?.key??e.message;}
    steps.push({field,action,on:sync.on.value,placed:doc.value.place.kind==='made',exists,open:open.value,
      usable:!!(sync.on.value&&open.value&&access.value),error});
  }
  assert.equal(tries,6);
}
// Drive six original MCP callbacks through the plugin's own service
// factory, sign-in source, keeper and key derivation. The host, account
// and MCP store are isolated substitutes. They never make network calls.
const thingIdFor=compile(part(file('keyed-make'),'export function derivedId(')+'\n'+
  body(file('things-object'),'export function thingIdFor<'),{createHash},'thingIdFor');
const mcpTests=radius('test/mcp-sync.test'), extra=[];
const pi='01940e2a-0000-7000-8000-000000000001';
const until=async(ref,done)=>{assert.ok(done(ref.value));};
let client, rows, origin, listeners;
const servers=async()=>[...rows.values()].map(({thing,name})=>({thing,name}));
const serversUntil=async done=>{const list=await servers();assert.ok(done(list));return list;};
const signIn=async()=>{access.value={gateway:'https://radius.example///'};await listeners.get(access)({},{});};
const signOut=async()=>{access.value=undefined;await listeners.get(access)({},{});};
const registry=async name=>name===access?access:{value:contributions};
const w={pi,signIn,managing:fn=>fn({tools:client.on,signOut},{}),
  t:{host:{root:fn=>fn({}),registry}}};
compile([
  part(mcpTests,'it("is made at sign-in','it("is the plugin\'s alone:'),
  part(mcpTests,'describe("device policy\'s locked keeps"','describe("the tools switch under'),
].join('\n'),{
  ...definitions,context:{},w,RadiusAccess:access,servers,serversUntil,assert,thingIdFor,
  MCP_KEY:mcp.MCP_KEY,MODELS_KEY:provider.MODELS_KEY,until,within:()=>({}),
  sourceKey:by=>by.kind+'/'+by.plugin,thingsStore:()=>({thing:id=>rows.get(id)}),
  setTools:on=>client.setOn({on},{}),settle:()=>client.setOn({on:client.on.value},{}),
  serverAsOwner:async id=>{const row=rows.get(id);assert.equal(origin.url(),row.transport.url);return row;},
  removeByHand:async id=>{assert.ok(rows.delete(id));await client.gone({thing:id},{});},
  describe:(_,fn)=>fn(),it:(title,fn)=>extra.push({title,fn}),
},'{}');
assert.equal(extra.length,6);
for(const {title,fn} of extra){
  access.value=undefined;
  rows=new Map();
  listeners=new Map();
  snapshot.value=policy.now([]);
  open.value=true;
  const doc={value:kept.FIRST_KEPT()};
  const things={pi:async()=>pi,remove:async({thing})=>{assert.ok(rows.delete(thing));},
    nameOf:async({thing})=>rows.get(thing)?.name??null};
  const self={
    registry:x=>x,get:x=>x==='things'?things:x===account?account:client,document:()=>doc,
    derive:(items,fn)=>({get value(){return fn(items.map(x=>x.value));}}),
    on:(key,fn)=>listeners.set(key,fn),tx:async fn=>{
      const draft=structuredClone(doc.value),checks=[];
      await fn({draft:async()=>draft,check:c=>checks.push(c)});
      for(const c of checks)c();
      doc.value=draft;
    },
  };
  const serve=compile(part(radius('mcp-sync'),'const SOURCE ='),{
    ...definitions,...kept,RadiusAccess:access,Things:'things',Served:{},McpSignInSources:{},messages,
    effectsOpen:()=>open,contribute:(_,id,fn)=>{
      if(id.endsWith('-source'))fn({...self,on:()=>{},writable:()=>({value:0}),
        contribute:(_,entries)=>{[origin]=entries;}});
    },
    makeThing:async(_,kind,args)=>{
      const thing=thingIdFor(pi,kind,args.key);
      assert.equal(args.workspace,pi);
      rows.set(thing,{thing,name:args.name,madeBy:args.by,...args.input});
      return {thing};
    },
  },'serveMcpSync');
  serve({serve:(_,factory)=>{client=factory({},self);}});
  await fn();
  console.log('passed',title);
}
const out=new URL('../hashish/testing/testdata/pi-radius-sync.json',import.meta.url);
const text=JSON.stringify({revision,path,cases:cases.map(c=>c.title),mcp:extra.map(c=>c.title),contributions,
  url:mcp.mcpUrl('https://radius.example///'),steps},null,2)+'\n';
if(mode==='--write')writeFileSync(out,text);
else assert.equal(readFileSync(out,'utf8'),text);
console.log('Radius',cases.length,'locked field callbacks,',extra.length,'MCP callbacks,',steps.length,'kept-item steps');
