// Adapt the local Pi test server interface to a persistent V base. No
// production sign-in, network listener, or unreviewed code is required.
import assert from 'node:assert/strict';
import {spawn} from 'node:child_process';
import {once} from 'node:events';
import {createInterface} from 'node:readline';
import {mkdtemp} from 'node:fs/promises';
import {join} from 'node:path';
import {files,startProcess} from './lib-pinned-deployment-files.mjs';

export const Probe={},ControlPlugins={},ServerRuntime={},ServerCommands={},WorkerRunners={};
export async function eventually(read,check){
  for(let i=0;i<200;i++){
    const value=await read();
    if(check(value))return value;
    await new Promise(resolve=>setTimeout(resolve,10));
  }
  throw Error('Timed out observing a deployment');
}

async function connect(exe,dir,inventory){
  const child=spawn(exe,[],{stdio:['pipe','pipe','inherit'],
    env:{...process.env,HASHISH_DEPLOYMENT_TEST:'1',HASHISH_DEPLOYMENT_ROOT:dir}});
  const done=once(child,'exit');
  const output=createInterface({input:child.stdout})[Symbol.asyncIterator]();
  const send=data=>child.stdin.write(JSON.stringify(data)+'\n');
  async function exchange(message){
    send(message);
    for(;;){
      let timer;
      try{
        const line=await Promise.race([output.next(),new Promise((_,reject)=>{
          timer=setTimeout(()=>reject(Error('No reply for '+(message.op??'open'))),20000);
        })]);
        assert.equal(line.done,false,'V host stopped');
        const data=JSON.parse(line.value);
        if(data.mount){send(await inventory.mount(data.mount));continue}
        assert.equal(data.problem,undefined,'V '+(message.op??'open')+' '+(data.problem??''));
        return data.reply;
      }finally{clearTimeout(timer)}
    }
  }
  try{assert.ok(await exchange(await inventory.scan()))}
  catch(error){child.kill();await done;throw error}
  let queue=Promise.resolve();
  return {
    pid:child.pid,
    request(message){
      const reply=queue.then(()=>exchange(message));
      queue=reply.catch(()=>{});
      return reply;
    },
    async close(){
      await queue;
      child.stdin.end();
      const [code]=await done;
      assert.equal(code,0);
    }
  };
}

export async function openServer(env,options){
  const {exe,root,builtin,trace}=env;
  const data=options.dataDir??await mkdtemp(join(root,'product-'));
  const workers=new Map(),held=new Set(),allowed=new Set(),observers=new Set();
  const inventory=await files(data,builtin,options,workers,trace);
  const wire=await connect(exe,data,inventory);
  const ask=(op,opts={})=>wire.request({op,...opts});
  const view={},observations=[];
  let latest,failures,revision,stopped=false,ticket,released=Promise.resolve();
  for(const key of ['marks','state','status','lastApply','plugins','problems','failing'])
    view[key]={watch:async()=>({start(){}}),refresh:refresh};
  function update({raw,patch}){
    latest=raw;
    for(const [name,value] of Object.entries(patch))if(view[name])view[name].value=value;
    if(revision!==raw.deployment.failures){
      failures=raw.failures;
      if(revision!==undefined)for(const observer of observers)observer.advance({kind:'value',value:failures});
      revision=raw.deployment.failures;
    }else assert.deepEqual(raw.failures,failures);
    view.state.value={kind:'live'};
  }
  async function read(){update(await ask('snapshot'))}
  function notify(work){
    released=released.then(work);
    released.catch(()=>{});
    return released;
  }
  async function scan(){
    const plan=await inventory.scan();
    return ask('inspect',{plan});
  }
  async function refresh(){await released;await scan();await read()}
  const runtime={
    cacheDir:data,
    workerReported(session,report){
      assert.equal(report.session,session);
      return notify(async()=>{await ask('publish',{key:report.key});await read()});
    },
    plugins:{
      rows:()=>({applied:()=>latest.applied}),
      async failures(observer){
        await released;
        observers.add(observer);
        return {value:failures,detach(){observers.delete(observer)}};
      }
    }
  };
  async function start(session){
    assert.ok(allowed.has(session) && !workers.has(session));
    const entry={runner:startProcess()};
    workers.set(session,entry);
    const event=await ask('start',{session});
    entry.incarnation=event.incarnation;
    trace.starts++;
    await runtime.workerReported(session,{...event,session,kind:'ready'});
  }
  async function stop(session,crash=false){
    const entry=workers.get(session);
    assert.ok(entry);
    await entry.runner.stop(crash);
    workers.delete(session);
    const event=await ask('stop',{session,incarnation:entry.incarnation});
    trace.exits++;
    await runtime.workerReported(session,{...event,session,kind:'exited'});
  }
  const runner={
    state:()=>Object.fromEntries([...workers].map(([id,entry])=>[id,{status:'running',pid:entry.runner.pid}])),
    stop,
    retry(session){
      const job=start(session);
      job.catch(()=>{});
      observations.push(job);
    },
    async reload(){
      await ask('step',{ticket,stage:'workers'});
      await read();
      for(const id of held)if(!workers.has(id))await start(id);
    }
  };
  async function probe(session){
    assert.ok(allowed.has(session));
    held.add(session);
    if(!workers.has(session))await start(session);
    return {
      pid:{get value(){return workers.get(session)?.runner.pid},async refresh(){await Promise.all(observations);await released}},
      crash:()=>stop(session,true),
      release:()=>held.delete(session)
    };
  }
  async function apply(){
    await released;
    const revision=await scan();
    const prior=inventory.built.get('server:control');
    let result;
    if(host.reload!==serverStage || runner.reload!==workersStage){
      // The original fixtures place barriers between these real V stages.
      ticket=await ask('begin',{revision});
      await host.reload();
      await runner.reload();
      await ask('step',{ticket,stage:'web'});
      result={seq:ticket};
      trace.barriers++;
    }else{
      result=await ask('owner',{method:'apply',args:{}});
      for(const id of held)if(!workers.has(id))await start(id);
    }
    if(inventory.built.get('server:control')!==prior){
      view.state.value={kind:'replacing'};
      await ask('reconnect');
      trace.reconnects++;
    }
    await read();
    assert.equal(result.seq,latest.lastApply.seq);
    trace.records.push(result.seq);
    return result;
  }
  const serverStage=async()=>{await ask('step',{ticket,stage:'server'});await read()};
  const workersStage=runner.reload;
  const commands=new Map([
    ['apply',{async run(){
      await scan();
      const record=await ask('command');
      trace.records.push(record.seq);
      await read();
      return record;
    }}],
    ['probe.start',{async run(){
      const session='live-'+(allowed.size+1);
      allowed.add(session);
      await probe(session);
    }}]
  ]);
  const host={
    reload:serverStage,
    admit(session){allowed.add(session)},
    async registry(key){
      if(key===WorkerRunners)return {value:runner};
      if(key===ServerCommands)return {value:commands};
      assert.equal(key,ServerRuntime);
      return {value:runtime};
    }
  };
  view.apply=apply;
  for(const method of ['recheck','details','file'])view[method]=async args=>{
    await scan();
    const answer=await ask('owner',{method,args});
    if(method==='recheck')trace.records.push(answer.seq);
    await read();
    return answer;
  };
  const server={
    host,apply,port:{async open(){await ask('page');await read()}},errors:[],
    get plugins(){return {value:latest.marks}},
    async client(actor){
      assert.equal(actor,'owner');
      return {async get(key,args){
        if(key===Probe)return probe(args.session);
        assert.equal(key,ControlPlugins);
        await refresh();
        return view;
      }};
    },
    async restart(){
      const before=latest.lastApply;
      await this.close();
      const other=await openServer(env,{...options,dataDir:data});
      assert.notEqual(other.pid,wire.pid);
      assert.deepEqual(other.last,before);
      trace.restarts++;
      return other;
    },
    pid:wire.pid,get last(){return latest.lastApply},
    async close(){
      if(stopped)return;
      stopped=true;
      try{
        await Promise.all(observations);
        await released;
        // The test can deliver a held report without awaiting the observer.
        // Drain all late notifications and check the original quiet window.
        for(const observer of quiet)assert.deepEqual(observer.values,[]);
      }finally{
        await Promise.all([...workers.values()].map(x=>x.runner.stop(false)));
        await wire.close();
      }
    }
  };
  const quiet=[];
  const on=runtime.plugins.failures;
  runtime.plugins.failures=async observer=>{
    const result=await on(observer);
    const detach=result.detach;
    result.detach=()=>{
      // Pi's additional observers check that a publication stayed silent.
      // Leave them attached until queued deliveries have been observed.
      quiet.push(observer);
      void released.then(detach,detach);
    };
    return result;
  };
  await read();
  return server;
}
