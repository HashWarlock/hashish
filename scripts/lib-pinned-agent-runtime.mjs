// Local fixtures for the pinned control tests. The base supplies build
// observations and a session transport. V owns tool policy and recovery.
import assert from 'node:assert/strict';
import {spawn} from 'node:child_process';
import {once} from 'node:events';
import {createInterface} from 'node:readline';
import {readFile,readdir} from 'node:fs/promises';
import {join} from 'node:path';
import {createRequire} from 'node:module';

const {build,transform}=createRequire(new URL('../test/integration/package.json',import.meta.url))('esbuild');
const read=async path=>readFile(path,'utf8').catch(e=>{
  if(e.code==='ENOENT')return '';
  throw e;
});

// Send one call to a V worker. The supervisor can stop it after commit
// but before the worker receives its answer. Use the very same call ID on
// the next worker. A second mutation is a test failure.
export async function agentWire(exe,root,base,trace){
  let child,lines,ended,lease=0,serial=0;
  async function get(){
    let timer;
    try{
      const {value,done}=await Promise.race([lines.next(),new Promise((_,reject)=>{
        timer=setTimeout(()=>reject(Error('Worker timeout')),30000);
      })]);
      assert.ok(!done,'Unexpected worker exit');
      return JSON.parse(value);
    }finally{clearTimeout(timer)}
  }
  async function open(){
    lease++;
    child=spawn(exe,[],{stdio:['pipe','pipe','inherit'],env:{
      ...process.env,HASHISH_AGENT_CONTROL_TEST:'1',HASHISH_AGENT_CONTROL_ROOT:root}});
    ended=once(child,'exit');
    lines=createInterface({input:child.stdout})[Symbol.asyncIterator]();
    assert.deepEqual(await get(),{ready:true});
  }
  async function close(){
    if(child && child.exitCode===null){
      child.stdin.end();
      const [code]=await ended;
      assert.equal(code,0);
    }
  }
  function send(value){child.stdin.write(JSON.stringify(value)+'\n')}
  async function exchange(cmd){
    send({...cmd,lease,work:base.work,started:base.started,now:base.now});
    for(;;){
      const msg=await get();
      if(msg.error)throw Error(msg.error);
      if(!msg.base)return msg.reply;
      if(msg.base!=='snapshot')trace('effects',msg.base);
      const result=await base.operation(msg.base,msg.args,msg.request);
      if(result===stopWorker){
        const old=child.pid;
        child.kill('SIGKILL');
        await ended;
        await open();
        assert.notEqual(child.pid,old);
        trace('events','worker replaced before acknowledgement');
        const prior=base.switches;
        const resumed=await exchange(cmd);
        assert.equal(base.switches,prior);
        assert.equal(resumed.status,'interrupted');
        return resumed;
      }
      send(result);
    }
  }
  await open();
  return {close,exchange,pid:()=>child.pid,async renew(){await close();await open()},
    async invoke(tool,args,conversation='main'){
    const request='c'+(++serial);
    const res=await exchange({tool,args,conversation,request});
    const body=JSON.parse(res.body);
    return {status:res.status,lines:res.lines,body};
  }};
}
const stopWorker=Symbol('worker stopped');

async function diagnose(file,code){
  try{
    if(file==='web.tsx'){
      await build({stdin:{contents:code,sourcefile:file,loader:'tsx'},write:false,treeShaking:false,
        logLevel:'silent',bundle:true,plugins:[{name:'fixture-host',setup(api){
          api.onResolve({filter:/^@earendil-works\/pi-roam\/v1\/web$/},
            ({path})=>({path,namespace:'host'}));
          api.onLoad({filter:/.*/,namespace:'host'},()=>({contents:'export const page = true;'}));
        }}]});
    }else await transform(code,{loader:'ts',sourcefile:file,logLevel:'silent'});
    return [];
  }catch(e){
    if(!e.errors)throw e;
    return e.errors.map(({text,location:l})=>file+':'+l.line+':'+(l.column+1)+': '+text.replace('"host:@','"@'));
  }
}

export function runtime(root,trace){
  const plugins=join(root,'plugins'),data=join(root,'data');
  const installed=new Map(),enabled=new Map(),commands=new Map(),problems=[];
  const harness={name:'pi.harness',requires:[],title:'Harness',description:'Worker'};
  let known=new Map(),rev=1,record=null;
  function running(row){return enabled.get(row.name)??true}
  function catalog(){
    return new Map([['harness',harness],...[...known].map(([path,item])=>[path,item.manifest]),...installed]);
  }
  function bind(){
    commands.clear();
    for(const [path,{manifest,server}] of known){
      if(running(manifest) && server.includes('name: "'+path+'-ping"'))commands.set(path+'-ping',{});
    }
  }
  function snapshot(){
    return {revision:rev,supervised:false,lastApply:record,discovery:{plugins:[...catalog()].map(([plugin,manifest])=>({
      plugin,root:'fixture',dir:plugin,origin:'yours',manifest:{requires:[],...manifest},verdict:{kind:'chosen'},
      switch:{kind:'free',on:running(manifest),from:enabled.has(manifest.name)?'app':'default'}
    }))},pageErrors:{errors:problems,dropped:0}};
  }
  async function apply(){
    const next=new Map(),added=[],changed=[],removed=[],serverFailures=[],webFailures=[];
    for(const path of (await readdir(plugins)).sort()){
      const dir=join(plugins,path);
      const text=await read(join(dir,'plugin.json'));
      if(!text)continue;
      const manifest=JSON.parse(text),server=await read(join(dir,'server.ts'));
      const worker=await read(join(dir,'worker.ts'));
      if(worker)await transform(worker,{loader:'ts',sourcefile:'worker.ts',logLevel:'silent'});
      const tsx=await read(join(dir,'web.tsx')),web=tsx || await read(join(dir,'web.ts'));
      const previous=known.get(path);
      if(!previous)added.push(path);
      else if(previous.text!==text || previous.server!==server || previous.web!==web || previous.worker!==worker)changed.push(path);
      if(previous && previous.web!==web){
        for(let i=problems.length-1;i>=0;i--)if(problems[i].plugin===path)problems.splice(i,1);
      }
      for(const [file,code,failures] of [['server.ts',server,serverFailures],[tsx?'web.tsx':'web.ts',web,webFailures]]){
        if(!code)continue;
        const lines=await diagnose(file,code);
        if(lines.length)failures.push({plugin:path,lines});
      }
      next.set(path,{manifest,server,worker,web,text});
    }
    for(const path of known.keys())if(!next.has(path))removed.push(path);
    known=next;bind();rev++;
    const steps=[['server',serverFailures],['web',webFailures]].map(([name,failed])=>({
      name,hosts:[{kind:'reloaded',host:name,failed}],unreported:[]}));
    record={seq:(record?.seq??0)+1,steps,stopped:null,restartNeeded:[],comparison:{kind:'compared'}};
    return {record,steps:[{hosts:[{kind:'reloaded',report:{plugins:{added,changed,removed}}}]}]};
  }
  async function config(check){
    const files=[];
    for(const name of ['pi.json','mcp.json']){
      const text=await read(join(data,name));
      if(!text)continue;
      const leaves=[],entries=[],value=JSON.parse(text);
      for(const [key,item] of Object.entries(value.kinds??{})){
        for(const [field,raw] of Object.entries(item))leaves.push({at:'/kinds/'+key+'/'+field,value:raw});
      }
      for(const [key,item] of Object.entries(value.mcpServers??{})){
        const at='/mcpServers/'+key;
        // Synthetic values are deliberately over-inclusive to test projection.
        leaves.push({at,value:item});
        entries.push({at,status:item.headers?'not-applied':'applied',text:JSON.stringify(item)});
      }
      files.push({name,layers:[{layer:'pi',leaves}],entries});
    }
    return {checked:check===true,files};
  }
  const base={plugins,data,work:true,started:100,now:200,switches:0,commands,apply,problems,
    snapshot,errors:[],runner:{async reload(){return apply()}},
    async operation(op,args,request){
      if(op==='snapshot')return snapshot();
      if(op==='startCheck')return {supervised:false,kind:'unavailable'};
      if(op==='config')return config(args.check);
      if(op==='rollout'){
        const dir=args.source.slice(4);
        assert.ok([join(root,'code','made'),join(root,'agents-plugin')].includes(dir));
        const manifest=JSON.parse(await readFile(join(dir,'plugin.json'),'utf8'));
        assert.deepEqual(args.plugins,[manifest.name]);
        assert.ok((await read(join(dir,'server.v'))) || (await read(join(dir,'server.ts'))));
        if(manifest.name==='ana.made'){
          const names=(await readdir(dir)).sort();
          assert.equal(names.length,14);
          assert.ok(names.includes('view_test.v') && names.includes('server_test.v'));
          trace('events','14 V starter files published');
        }
        installed.set(manifest.name,manifest);rev++;
        return {kind:'applied',receipt:request,record:null};
      }
      if(op==='apply'){
        assert.equal(args.revision,rev);
        if(!base.replacing)return await apply();
        base.errors.push({kind:'host',error:{kind:'drain_timeout'}});
        base.pending=base.runner.reload({});
        return {kind:'released'};
      }
      if(op==='switch'){
        assert.equal(args.revision,rev);
        for(const name of args.plugins)enabled.set(name,args.on);
        rev++;base.switches++;bind();
        if(args.plugins.includes('pi.harness') && !args.on)return stopWorker;
        return {kind:'delivered',switched:args.plugins.map(plugin=>({plugin,on:args.on})),record:null};
      }
      throw Error('Unexpected base operation '+op);
    }};
  return base;
}

// Hold one worker inside apply after its durable claim. A second process
// must finish the same request without calling the base or waiting for
// the first transport to settle. Distinct process leases share a session.
export async function contestedApply(exe,root){
  const base=runtime(root,()=>{});
  const entered=Promise.withResolvers(),release=Promise.withResolvers();
  let dispatches=0;
  const operation=base.operation;
  base.operation=async (op,args,id)=>{
    if(op!=='apply')return operation(op,args,id);
    dispatches++;
    assert.equal(dispatches,1);
    entered.resolve();
    await release.promise;
    return {kind:'released'};
  };
  const one=await agentWire(exe,root,base,()=>{});
  const two=await agentWire(exe,root,base,()=>{});
  const change={tool:'pi__control__plugins__apply',args:{},conversation:'main',request:'concurrent'};
  try{
    await two.renew();
    const first=one.exchange(change);
    await Promise.race([entered.promise,first.then(()=>assert.fail('Missing apply'))]);
    const second=await two.exchange(change);
    assert.equal(second.status,'interrupted');
    release.resolve();
    assert.deepEqual(JSON.parse((await first).body),{kind:'replaced'});
    assert.deepEqual(JSON.parse((await two.exchange(change)).body),{kind:'replaced'});
    assert.equal(dispatches,1);
    console.log('Concurrent V workers dispatched one apply');
  }finally{
    release.resolve();
    await Promise.all([one.close(),two.close()]);
  }
}
