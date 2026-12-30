// Private stdio bridge for a synthetic, local provider. Each command or
// completion crosses into the compiled V service. No fixture can launch
// a package manager or send a request to a registry.
import assert from 'node:assert/strict';
import {spawn} from 'node:child_process';
import {once} from 'node:events';
import {mkdtemp} from 'node:fs/promises';
import {dirname,join} from 'node:path';
import {createInterface} from 'node:readline';
import {context,invalid} from './lib-pinned-source-control.mjs';

export async function vSources(runtime,at,driver,scratch){
  const root=at?dirname(at):await mkdtemp(join(scratch,'root-'));
  const proc=spawn(driver,[],{stdio:['pipe','pipe','inherit'],env:{
    ...process.env,HASHISH_SOURCE_REPLAY:'1',HASHISH_SOURCE_TEST_ROOT:root}});
  const finished=once(proc,'exit');
  const output=createInterface({input:proc.stdout})[Symbol.asyncIterator]();
  async function read(){
    let timer;
    try{
      const line=await Promise.race([output.next(),new Promise((_,reject)=>{
        timer=setTimeout(()=>reject(Error('Timed out waiting for source controller')),15000);
      })]);
      assert.equal(line.done,false,'V source controller exited');
      return JSON.parse(line.value);
    }finally{clearTimeout(timer)}
  }
  const base=runtime.plugins.sources;
  let tail=Promise.resolve(),fault,status,listing,discovery,closed=false;
  const tasks=new Map(),copies=new Map(),running=new Set(),detach=[];
  // Rehydrate only a callback value whose complete JSON is unchanged.
  // JavaScript fixture identities and absent/undefined fields stay local.
  function original(copy){
    const staged=copies.get(copy.copy);
    assert.ok(staged,'Unknown staged copy');
    assert.deepEqual(copy,JSON.parse(JSON.stringify(staged)));
    return staged;
  }
  function fail(e){
    fault??=e;
    for(const [,p] of tasks)p.reject(fault);
    tasks.clear();
  }
  async function act({id,kind,body,task}){
    let data;
    switch(kind){
      case 'answer':case 'invalid':{
        const p=tasks.get(task);
        assert.ok(p,'No waiting caller');
        tasks.delete(task);
        if(kind==='answer')p.resolve(body);
        else p.reject(invalid('args',body.why));
        return;
      }
      case 'request':data=base.request(body.source,body.base);break;
      case 'stage':
        data=await base.stage(body.request,body.target,context);
        if(data.kind==='staged')copies.set(data.copy,data);
        break;
      case 'discard':await base.discard(original(body),context);return;
      case 'submit':
        data=await base.submit(body.map(c=>{
          if(c.staged)return {...c,staged:original(c.staged)};
          return c.kind==='follow'?{...c,staged:undefined}:c;
        }),context);break;
      case 'switch':data=await runtime.plugins.change(body,context);break;
      case 'check':data=await base.check(body,context);break;
      default:throw Error('Unexpected effect '+kind);
    }
    await send({op:'settle',id,data});
  }
  function send(msg,waiting){
    const sent=tail.then(async()=>{
      if(fault)throw fault;
      proc.stdin.write(JSON.stringify(msg)+'\n');
      const reply=await read();
      if(reply.error)throw invalid('args',reply.error);
      if(waiting){
        tasks.set(reply.task,waiting);
        const signal=waiting.signal;
        const stop=()=>{
          if(!tasks.delete(reply.task))return;
          send({op:'abandon',id:reply.task}).then(()=>waiting.reject(signal.reason),waiting.reject);
        };
        if(signal?.aborted)stop();
        else signal?.addEventListener('abort',stop,{once:true});
      }
      status=reply.status;
      for(const effect of reply.actions){
        const p=act(effect).catch(fail);
        running.add(p);
        p.finally(()=>running.delete(p));
      }
    });
    tail=sent.catch(e=>{
      if(waiting)waiting.reject(e);
      else fail(e);
    });
    return sent;
  }
  function publish(){
    const data={...listing,plugins:discovery.plugins};
    return send({op:'observe',data});
  }
  const watch=async(attach,set)=>{
    const value=await attach({advance:call=>{set(call.value);publish().catch(fail)}},context);
    detach.push(value.detach);
    set(value.value);
  };
  try{
    assert.ok((await read()).ready);
    await watch(base.listed,v=>{listing=v});
    await watch(runtime.plugins.discovery,v=>{discovery=v});
    await publish();
  }catch(e){proc.stdin.end();throw e}
  const service={
    available:{get value(){return status.available}},updates:{get value(){return status.updates}}
  };
  for(const name of ['lookUp','add','cancel','install','update','removeSource',
    'retrySource','list','setAutomatic','checkUpdates']){
    service[name]=(data,ctx)=>new Promise((resolve,reject)=>{
      send({op:'call',name,data},{resolve,reject,signal:ctx.abortSignal});
    });
  }
  return {service,pulse:()=>send({op:'tick'}),async close(){
    if(closed)return;
    closed=true;
    try{
      for(const stop of detach)stop();
      await tail;
      while(running.size)await Promise.all([...running]);
      await send({op:'close'});
      if(fault)throw fault;
      assert.equal(tasks.size,0);
    }finally{
      proc.stdin.end();
      assert.equal((await finished)[0],0);
    }
  }};
}
