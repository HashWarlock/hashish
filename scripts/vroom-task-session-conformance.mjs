// Pinned Pi signal, scheduler and tool decisions. Only the two in-memory
// examples are run. No provider, live build service or HTTP listener.
import assert from 'node:assert/strict';
import {spawnSync} from 'node:child_process';
import {mkdtempSync,readFileSync,rmSync,writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {signalReference} from './vroom-signal-reference.mjs';
import {storeReference} from './vroom-store-reference.mjs';

const [repo,mode]=process.argv.slice(2);
assert.ok(repo && ['--check','--write'].includes(mode) && process.argv.length===4);
const moduleURL='pin:/durable/src/harness/join-fixture.ts';
function slice(text,from,until) {
  const i=text.indexOf(from),j=text.indexOf(until,i+from.length);
  assert.ok(i>=0&&j>i,from);
  return text.slice(i,j);
}
function prepare(sources,blob) {
  // Replace only the platform clock. Run the reference wrapper and
  // delay slicing verbatim, without waiting for multi-day timeouts.
  sources.set('pin:/durable/src/timers.ts',[
    'export const pending=[];',
    'function setTimeout(fire,ms){const rec={fire,ms,off:false,unref(){}};pending.push(rec);return rec}',
    'function clearTimeout(rec){rec.off=true}',
    blob('durable/src/timers'),
  ].join('\n'));
  const scheduler=blob('durable/src/harness/scheduler');
  const child=blob('durable/test/examples/42-parallel-children');
  const ci=blob('durable/test/examples/40-tool-waits-for-webhook');
  const method=name=>slice(scheduler,'\n\t#'+name+'(','\n\t}')+'\n\t}';
  sources.set(moduleURL,[
    'import {defineSignal,sleepWake} from "../signals.ts";',
    'import {obj,oneOf,str} from "@earendil-works/pi-schema";',
    'const context={}, defineTool = value=>value;',
    slice(child,'const Report =','const faux ='),
    slice(ci,'const HOUR =','const faux ='),
    'export {research,researchBoth,runCi,CiResult,Report,webhooks};',
    'export class Scheduler {',
    '#live=new Map(); #liveRecord(id){return this.#live.get(id)}',
    '#ownedLive(){throw Error("Unexpected abort")}',
    method('woke'),method('waitingOn'),
    'wake(record,live){this.#live=new Map(live.map(id=>[id,true]));',
    'if(this.#waitingOn(record).length)return undefined;return this.#woke(record,0)}',
    '}',
  ].join('\n'));
}
const {pi,revision,extra:[reference,timerModule]}=await signalReference(repo,prepare,()=>Promise.all([
  import(moduleURL),import('pin:/durable/src/timers.ts'),
]));
const {research,researchBoth,runCi,CiResult,Report,webhooks,Scheduler}=reference;
const cli=process.env.HASHISH_STORE_CLI;
const scheduler=new Scheduler();
const frame=q=>JSON.stringify(q)+'\n';
const event=(match,payload)=>({op:'event',match,payload});
const cases=[];
async function scenario(name,policy,kind,deliveries) {
  const pair=kind==='research';
  const calls=pair ? [
    {key:'a',tool:kind,match:'route-a',input:{topic:'Durable objects'}},
    {key:'b',tool:kind,match:'route-b',input:{topic:'SQLite'}},
  ] : [{key:'ci',tool:kind,match:'build-'+name,input:{ref:'main'}}];
  const requestId='review';
  const children=Object.fromEntries(calls.map(({key},i)=>[key,i+3]));
  const requests=[],store=new Map(),values=new Map();
  let sequence=2,done=[],finished=false,checkpoint;
  const add=(request,result)=>requests.push({request,result,sequence});
  const summary=()=>structuredClone({id:2,children,done,...(finished?
    {status:'terminal',results:Object.fromEntries(calls.map(c=>[c.key,values.get(children[c.key])]))}:
    {status:'waiting',on:Object.values(children).filter(id=>!done.includes(id))})});
  const start={op:'start',requestId,policy,calls};
  const invoke=async (call,id)=>{
    const {memos}=store.get(id)??{};
    const api={
      readSignal:async(t,k)=>pi.readSignal(memos,t,k),
      taskId:id,memo:async()=>call.match,details:async()=>{},now:()=>0,
    };
    return (pair?research:runCi).execute(call.input,api,{});
  };
  const parent=async wake=>{
    const api={checkpoint,wake,executeTool:async(tool,input,ctx,opts)=>{
      const id=children[opts.key];
      assert.equal(opts.wait,false);
      assert.equal(tool,'research');
      assert.deepEqual(input,calls[id-3].input);
      return {taskId:id,result:async()=>({structuredOutput:values.get(id)})};
    }};
    const answer=await researchBoth.execute({x:calls[0].input.topic,y:calls[1].input.topic},api,{});
    checkpoint=answer.checkpoint;
    if(answer.kind==='wait'){
      assert.equal(answer.policy,'any');
      assert.deepEqual(answer.on,summary().on);
      assert.deepEqual(checkpoint.done,done);
    }else assert.equal(answer.output[0].text,[values.get(3),values.get(4)].join('\n'));
  };
  if(pair&&policy==='any')await parent();
  for(const call of calls) {
    const id=children[call.key],state=await invoke(call,id);
    assert.equal(state.kind,'sleep');
    store.set(id,{state:{status:'sleeping',signals:state.signals},memos:{}});
    pi.checkSleep(store.get(id).state,{},id);
  }
  add(start,summary());
  for(const next of deliveries){
    if(next===null) {
      const request={op:'step',requestId};
      let changed=false;
      for(const [id,row] of store) {
        if(row.state.status!=='sleeping'||!pi.sleepDue(row.state,row.memos,0))continue;
        const signal=scheduler.wake(row,[]);
        assert.equal(signal.wake.reason,'signal');
        Object.assign(row.memos,signal.memos);
        assert.equal(pi.sleepDue(row.state,row.memos,0),false);
        const result=await invoke(calls[id-3],id);
        values.set(id,pair?result.output[0].text:result);
        row.state={status:'terminal'};
        changed=true;
      }
      if(!changed){add(request,null);continue}
      const live=[...store].filter(([,r])=>r.state.status!=='terminal').map(([id])=>id);
      const state={status:'waiting',policy,on:summary().on};
      const wake=scheduler.wake({state},live)?.wake??null;
      if(wake) {
        done.push(...wake.ended);
        finished=done.length===calls.length;
        if(pair&&policy==='any')await parent(wake);
      }
      sequence++;
      add(request,{wake,task:summary()});
    }else{
      const [key,value]=next;
      const call=calls.find(c=>c.key===key);
      const deliver=(id,token,k,payload)=>{
        const out=pi.deliverSignal(store.get(id),token,k,payload,0);
        if(out.record){store.set(id,out.record);sequence++}
        return out.result;
      };
      const result=pair?deliver(children[key],Report,'report',value):
        await webhooks.deliver({signal:deliver},call.match,value);
      add(event(call.match,value),result);
    }
  }
  assert.ok(finished);
  add({op:'get',requestId},summary());
  cases.push({name,requests});
}
const a=['a',{text:'Isolated per tenant'}],b=['b',{text:'Embedded ✓'}];
for(const policy of ['any','allSettled']){
  for(const [order,first,second] of [['forward',a,b],['reverse',b,a]]){
    await scenario(policy+'-'+order,policy,'research',[null,first,first,null,first,null,second,null,null]);
  }
  await scenario(policy+'-together',policy,'research',[b,a,null,null]);
}
for(const status of ['passed','failed']){
  const valid=['ci',{status,logUrl:'https://example.invalid/result'}];
  await scenario(status,'any','build',[['ci',{status:'unknown'}],valid,valid,null,valid,null]);
}
const file=new URL('../hashish/internal/durable/testdata/pi-task-session.json',import.meta.url);
const timers=[];
for(const action of ['accept','decline','fail']){
  for(const background of [false,true]){
    let reports=0;
    const host=timerModule.hostTimers((fire,ms,opt)=>{
      assert.equal(opt.background,background);
      if(action==='fail')throw Error('simulated host failure');
      if(action==='accept')return timerModule.nativeTimer(fire,ms,opt);
    },()=>reports++);
    for(const cancel of [false,true]){
      timerModule.pending.length=0;
      let calls=0;
      const stop=host[background?'background':'foreground'](()=>calls++,2147483651);
      if(cancel)stop?.();
      for(const alarm of timerModule.pending)if(!alarm.off)alarm.fire();
      timers.push({action,background,cancel,reports,armed:!!stop,calls,delays:timerModule.pending.map(t=>t.ms)});
    }
  }
}
assert.equal(timers.length,12);
const content=JSON.stringify({revision,cases,timers})+'\n';
if(mode==='--write')writeFileSync(file,content);
else assert.equal(readFileSync(file,'utf8')===content,true,'Pinned task decisions changed');
if(cli){
  const {sqliteBackend,openNodeSqliteDatabase,StoreStorage,importStore,context}=await storeReference(repo);
  const root=mkdtempSync(join(tmpdir(),'vroom-join-'));
  try{
    for(const {name,requests} of cases){
      function run(adapter,action,items) {
        const p=spawnSync(cli,['vroom',adapter,action,name,'harness','--root',root],{
          cwd:root,encoding:'utf8',timeout:30000,input:items.map(frame).join('')});
        assert.equal(p.status,0,p.stderr);
        return p.stdout.trim().split('\n').map(line=>JSON.parse(line).result);
      }
      for(const [i,{request,result,sequence}] of requests.entries()){
        const [actual,view]=run('task-store',i===0?'create':'write',[request,{op:'graph'}]);
        assert.deepEqual(actual,result,name+' '+i);
        assert.equal(view.sequence,sequence);
      }
      const [parts]=run('chord-store','read',[{op:'export'}]);
      const copy=await importStore(sqliteBackend(await openNodeSqliteDatabase(':memory:')),parts,context);
      const reader=await StoreStorage.open(copy,'harness',context);
      const result=requests.at(-1).result;
      for(const [key,id] of Object.entries(result.children)){
        const child=await reader.task(id,context);
        assert.equal(child.owner,2);
        assert.deepEqual(child.state.outcome.result,result.results[key]);
      }
      assert.deepEqual((await reader.task(2,context)).state.outcome.result,{done:result.done,results:result.results});
      await reader.close(context);
      await copy.close(context);
    }
  }finally{rmSync(root,{recursive:true,force:true})}
}
console.log('Task sessions',cases.length,'scenarios',cases.reduce((n,c)=>n+c.requests.length,0),'frames',timers.length,'timers',cli?'Pi and V':'Pi');
