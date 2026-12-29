// Pi's actual agent-to-agent decision, store and send code. The table
// adapter is in memory. Session delivery is synthetic and never leaves it.
import assert from 'node:assert/strict';
import {source,evaluate,save} from './lib-pinned-roam.mjs';

const ts=name=>source('plugins/agent-to-agent/'+name+'.ts');
const rules=evaluate(ts('rules'),{},'{decide,inboxState,refusalText}');
const tests=[];
evaluate(ts('test/rules.test'),{...rules,assert,ids:{thing:x=>x},describe:(_,fn)=>fn(),it:(name,fn)=>{fn();tests.push(name);}});
const decisions=[],inboxes=[];
for(const verb of ['send','answer','stop'])for(const self of [false,true])for(const live of [false,true])
for(const network of ['','org','override'])for(const open of [false,true])for(const admin of [false,true])
for(const grant of [false,true]){
  const target=live?{kind:'live',name:'other',network:network||undefined,inbox:open?'open':'replies',admin}:{kind:'gone'};
  const outcome=rules.decide({verb,self,network:'org',target,grant});
  decisions.push({verb,self,live,network,open,admin,grant,result:outcome.why??outcome.kind});
}
for(const saved of ['','open','replies'])for(const previous of [false,true])for(const hidden of [false,true]){
  const row=rules.inboxState(saved?{inbox:saved,whilePrivate:previous}:undefined,hidden);
  inboxes.push({saved,previous,hidden,inbox:row.inbox,explicit:row.set});
}

const tables={};
const plugin={
  table:(name,spec)=>tables[name]={name,key:spec.key[0],rows:new Map()},
  id:name=>name
};
function query(table){
  const row=new Proxy({},{get:(_,key)=>key});
  return {table,test:()=>true,order:[],
    where(f){this.test=f(row);return this;},
    orderBy(f){this.order.push(f(row));return this;}};
}
const all={
  get:(t,key)=>t.rows.get(key[t.key]),
  put:(t,row)=>t.rows.set(row[t.key],row),
  delete:(t,key)=>t.rows.delete(key[t.key]),
  deleteWhere(t,f){
    const test=f(new Proxy({},{get:(_,key)=>key}));
    for(const [key,row] of t.rows)if(test(row))t.rows.delete(key);
  },
  update(t,key,change){Object.assign(t.rows.get(key[t.key]),change);},
  page(t,q,limit){
    const rows=[...t.rows.values()].filter(q.test);
    rows.sort((a,b)=>{for(const col of q.order)if(a[col]!==b[col])return a[col]<b[col]?-1:1;return 0;});
    return {items:rows.slice(0,limit)};
  }
};
let clock=0,store;
const A2AStore={},SessionControl={},Things={};
const common={A2AStore,SessionControl,Things,agentToAgentPlugin:plugin,EpochMs:{},SessionId:{},bool:()=>({}),str:()=>({}),
  and:(...parts)=>row=>parts.every(test=>test(row)),eq:(k,v)=>row=>row[k]===v,gt:(k,v)=>row=>row[k]>v,
  epochNow:()=>++clock,query};
const {serveStore}=evaluate(ts('store'),common,'{serveStore}');
serveStore({serve:(_,fn)=>{store=fn({},{
  table:t=>t,queries:()=>null,tx:fn=>fn(all)
});}});
const sessions=new Set(['source','target','another']);
const attempts=[];
let phase;
function failure(code){return Object.assign(Error('synthetic'),{code});}
class PluginError extends Error {constructor(code){super('synthetic');this.code=code;}}
const root={get:async (type,{session})=>{
  if(type===A2AStore)return store;
  if(type===Things)return {archivedOf:({workspaces})=>workspaces.filter(x=>sessions.has(x)).map(workspace=>({workspace}))};
  assert.equal(type,SessionControl);
  if(phase==='before')throw failure('forbidden');
  return {send:async input=>{
    attempts.push(input.requestId+' '+input.whenBusy);
    if(phase==='remove')sessions.delete(session);
    if(phase==='refuse')throw failure('invalid');
    if(phase==='lost')throw failure('connection');
  }};
}};
const {brokerMethods}=evaluate(ts('removed')+'\n'+ts('broker'),{
  ...common,...rules,PluginError,forbidden:()=>failure('forbidden'),BACKGROUND_CONTEXT:{},
  isChordError:(e,code)=>e.code===code,
  sessionNow:async id=>sessions.has(id)?{name:id}:undefined,
  inEffectAt:async()=>({thing:'org'}),targetOf:async (_,id)=>sessions.has(id)?
    {kind:'live',network:'org',inbox:id==='source'?'replies':'open',admin:false,name:id}:{kind:'gone'}
},'{brokerMethods}');
const steps=[];
async function send(from,to,call,outcome='ok',steer=false,off=false){
  phase=outcome;
  const api=brokerMethods({caller:{kind:'agent',session:from},thing:'org',disabled:()=>off?['send']:[],
    host:{root:fn=>fn(root)}});
  let result;
  try{result=(await api.send({session:to,message:'Synthetic review',call,steer},{})).as;}
  catch(e){if(!['invalid','forbidden','connection','outcome-unknown'].includes(e.code))throw e;
    result=e.code==='outcome-unknown'?'unknown':'refused';}
  const grants=[...tables.grants.rows.values()].sort((a,b)=>a.at-b.at).map(row=>row.request);
  const receipts=Object.fromEntries([...tables.sends.rows.values()].map(row=>[row.request,row.as]));
  steps.push({sender:from,target:to,call,phase,steer,off,result,attempts:attempts.splice(0),grants,receipts});
}
await send('target','source','missing');
await send('source','target','disabled','ok',false,true);
await send('source','target','denied','refuse');
await send('source','target','start');
await send('source','target','start');
await send('source','target','second','ok',true);
await send('target','source','before','before');
await send('target','source','reply','refuse');
await send('target','source','reply');
await send('target','source','reply');
await send('target','source','held','lost');
await send('target','source','held');
await send('target','source','none');
await send('another','target','next');
await send('source','target','last','remove');
assert.deepEqual(steps.at(-1).grants,[]);
assert.deepEqual(steps.at(-1).receipts,{});
save('internal/roomplugins/testdata/pi-agent-mail.json',{tests,decisions,inboxes,steps});
console.log(tests.length,'Pi rule tests,',decisions.length,'decisions,',inboxes.length,'inbox cases,',steps.length,'broker transitions');
