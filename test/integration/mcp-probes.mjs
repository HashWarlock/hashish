// Synthetic loopback tests only. Send credentials through a private pipe
// and report counts only. Never inherit the desktop's credential store.
import assert from 'node:assert/strict';
import {spawn} from 'node:child_process';
import {randomBytes} from 'node:crypto';
import {mkdirSync,mkdtempSync,readFileSync,readdirSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join,resolve} from 'node:path';
import {setTimeout as wait} from 'node:timers/promises';
import {isolatedKeyring} from './keyring.mjs';

export async function policyPeers(t,httpMcp,flag,program){
  assert.equal(process.platform,'linux');
  const home=mkdtempSync(join(tmpdir(),'vroom-policy-')),root=join(home,'product');
  t.after(()=>rmSync(home,{recursive:true,force:true}));
  mkdirSync(root,{mode:0o700});
  const env=await isolatedKeyring(t,home);
  const a=await httpMcp();t.after(()=>a.close());
  // The public name is normalized. Identify B by its unique tool description.
  const b=await httpMcp({more:[{name:'where',description:'Second server (only-b)',inputSchema:{type:'object'}}]});
  t.after(()=>b.close());
  const secrets=[a,b].map(server=>{
    const token=randomBytes(32).toString('hex');server.requireBearer(token);return token;
  });
  const binary=resolve(program);
  const ports=[a,b].map(peer=>new URL(peer.url).port);
  const times=[];
  let runs=0;
  async function probe(mode,token='',crash=false){
    const start=performance.now();
    runs++;
    const child=spawn(binary,[flag,...ports,mode],{cwd:root,
      env:{...env,LD_LIBRARY_PATH:process.env.LD_LIBRARY_PATH??''},timeout:40000,killSignal:'SIGKILL'});
    let out='',err='',killed=false;
    const done=new Promise((resolve,reject)=>{
      child.on('error',reject);
      child.on('close',(code,signal)=>resolve({code,signal}));
    });
    child.stdout.on('data',s=>{
      out+=s;
      if(crash&&!killed&&out.trim()==='durable') killed=child.kill('SIGKILL');
    });
    child.stderr.on('data',s=>err+=s);
    if(crash&&token)child.stdin.write(token+'\n');
    if(!crash)child.stdin.end(token+'\n');
    const {code,signal}=await done;
    assert.ok(!secrets.some(key=>(out+err).includes(key)),'sensitive output');
    assert.ok(err==='',mode+' emitted a diagnostic in process '+runs);
    if(crash){
      assert.ok(killed&&signal==='SIGKILL'&&out.trim()==='durable',mode+' checkpoint');
    }else{
      assert.ok(code===0&&out.trim()==='checked',mode+' failed');
      if(mode!=='late') times.push(performance.now()-start);
    }
  }
  const traffic=()=>[a,b].map(peer=>peer.authorizations().length);
  const held=async(mode='held')=>{
    const before=traffic();await probe(mode);assert.deepEqual(traffic(),before);
  };
  async function interrupt(change){
    const before=traffic()[0],release=a.stallListing();
    const late=probe('late').then(()=>null,error=>error);
    try{
      const deadline=performance.now()+12000;
      while(traffic()[0]<before+3&&performance.now()<deadline) await wait(25);
      assert.equal(traffic()[0],before+3,'initialize, initialized and stalled listing');
      await change();
    }finally{release();}
    const error=await late;if(error)throw error;
  }
  function finish(description){
    const folder=join(root,'.hashstack');
    for(const file of readdirSync(folder).filter(name=>name.startsWith('vroom-mcp-settings.sqlite'))){
      const data=readFileSync(join(folder,file));
      assert.ok(![...secrets,a.url,b.url].some(text=>data.includes(text)),'private settings storage');
    }
    times.sort((x,y)=>x-y);
    const ms=p=>times[Math.ceil(p*times.length)-1].toFixed(2);
    console.log('PASS',runs,description,a.connects(),b.connects(),
      'timed',times.length,'p50/p95/p99 ms',ms(.5),ms(.95),ms(.99));
  }
  return {a,b,root,secrets,probe,held,interrupt,finish};
}
