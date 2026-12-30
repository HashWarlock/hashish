// Drive a compiled V panel over a test-only, bidirectional stream. The
// caller supplies the trusted base. Authority and member dispatch stay in V.
import assert from 'node:assert/strict';
import {spawn} from 'node:child_process';
import {once} from 'node:events';
import {createInterface} from 'node:readline';
import {ChordError} from './lib-pinned-failures.mjs';
import {ControlPlugins} from './lib-pinned-source-control.mjs';

export const account={kind:'person',person:'owner'};
export const pause=()=>new Promise(resolve=>setImmediate(resolve));
export async function until(member,check){
  for(let i=0;i<12;i++){
    await member.refresh();
    if(check(member.value))return member.value;
    await pause();
  }
  assert.fail('Owner member did not reach its expected state: '+member.name);
}
export function cases(){
  const tests=[];
  let setup,cleanup,first,last,group;
  const scope={
    describe:(name,f)=>{group=name;f()},it:(title,run)=>tests.push({group,title,run}),
    before:f=>{first=f},after:f=>{last=f},beforeEach:f=>{setup=f},afterEach:f=>{cleanup=f}
  };
  return {scope,async execute(count,start,finish){
    assert.equal(tests.length,count);
    try{
      await first?.();
      for(const {run,...meta} of tests){
        start(meta);
        const pending=[];
        try{
          await setup?.();
          await run({after:f=>pending.push(f)});
        }finally{
          for(const f of pending.reverse())await f();
          await cleanup?.();
        }
        finish();
      }
    }finally{await last?.()}
  }};
}

export async function connect(exe,root,base,trace){
  const child=spawn(exe,[],{stdio:['pipe','pipe','inherit'],env:{
    ...process.env,HASHISH_OWNER_TEST:'1',HASHISH_OWNER_ROOT:root,HASHISH_OWNER_FOLDERS:base.folders?'1':'0'}});
  const ended=once(child,'exit');
  const lines=createInterface({input:child.stdout})[Symbol.asyncIterator]();
  async function receive(){
    let timer;
    try{
      const result=await Promise.race([lines.next(),new Promise((_,reject)=>{
        timer=setTimeout(()=>reject(Error('No panel response')),30000);
      })]);
      assert.equal(result.done,false,'Panel stopped');
      return JSON.parse(result.value);
    }finally{clearTimeout(timer)}
  }
  function send(value){child.stdin.write(JSON.stringify(value)+'\n')}
  const readers=new Set();
  let serial=0,queue=Promise.resolve();
  async function exchange(message){
    send(message);
    for(;;){
      const data=await receive();
      if(data.base){
        assert.equal(data.issued,1);
        if(data.base!=='snapshot')trace('effects',data.base);
        let reply;
        try{reply=await base.request(data.base,data.args)}
        catch(e){send(null);throw e}
        send(reply);
        continue;
      }
      if(data.error){
        const code=data.error.split(':')[0];
        assert.ok(['invalid','forbidden','unavailable'].includes(code),data.error);
        trace('denials',code);
        throw new ChordError({code,message:data.error});
      }
      await base.interests?.(data.interests);
      return data.reply;
    }
  }
  function request(message){
    const next=queue.then(()=>exchange(message));
    queue=next.catch(()=>{});
    return next;
  }
  async function get(key,principal,ctx,options={}){
    assert.equal(key,ControlPlugins);
    const id=String(++serial);
    await request({op:'hold',id,kind:principal.kind,who:principal.person??''});
    const ref={},members={};
    let released;
    async function refresh(){
      const changes=await request({op:'poll',id});
      for(const [key,value] of Object.entries(changes)){
        assert.ok(Object.hasOwn(members,key),key);
        members[key].value=value;
        if(key==='plugins')trace('windows',value.rows.length);
        if(key==='status')trace('statuses',value.kind);
      }
    }
    for(const name of ['plugins','failing','pageErrors','problems','policy','toApply','marks','status','lastApply','supervised']){
      ref[name]=members[name]={name,refresh,async watch(){
        await request({id,op:'watch',name});
        await refresh();
        return {start(){}};
      }};
    }
    ref.bindings=async()=>request({id,op:'bindings'});
    ref.more=async()=>{await request({id,op:'more'});await refresh()};
    ref.release=()=>{
      if(!released){
        readers.delete(ref);
        released=request({id,op:'release'});
      }
      return released;
    };
    for(const name of ['details','file','topics','apply','switch','changes']){
      ref[name]=async args=>{
        trace('operations',name);
        return request({id,op:'call',name,args});
      };
    }
    ref.restart=async()=>{
      const token=await request({op:'prepare',id});
      trace('operations','reply');
      base.deferred=pause().then(()=>request({op:'sent',id,token}));
      return {};
    };
    readers.add(ref);
    await refresh();
    for(const name of options.follow??[])await ref[name].watch(ctx);
    return ref;
  }
  assert.deepEqual(await receive(),{ready:true});
  return {get,async command(name,args){
    const ref=await get(ControlPlugins,account);
    try{
      trace('operations',name);
      return await request({id:String(serial),op:'call',name,args:args??{}});
    }finally{await ref.release()}
  },async close(){
    try{
      if(base.deferred)await base.deferred;
      for(const ref of readers)await ref.release();
      await queue;
    }finally{
      child.stdin.end();
      const [code]=await ended;
      assert.equal(code,0);
      await base.detach?.();
    }
  }};
}
