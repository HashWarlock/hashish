// Explicit opt-in for a test credential store. Never inherit a Linux bus.
import assert from 'node:assert/strict';
import {execFile} from 'node:child_process';
import {mkdirSync,mkdtempSync,realpathSync,rmSync} from 'node:fs';
import {createServer} from 'node:net';
import {tmpdir} from 'node:os';
import {join,resolve} from 'node:path';
import test from 'node:test';
import {promisify} from 'node:util';
import {isolatedKeyring} from './keyring.mjs';

const run=promisify(execFile);
const win=process.platform==='win32';
const program=resolve(process.env.HASHISH_SERVICE_FIXTURE || (win?'bin/service-host.exe':'bin/service-host'));

test('Detached Vroom service retires the previous browser key and listener',{
  skip:process.env.HASHISH_TEST_KEYSTORE!=='1',timeout:120000,
},async t=>{
  const home=realpathSync(mkdtempSync(join(tmpdir(),'service-')));
  t.after(()=>rmSync(home,{recursive:true,force:true,maxRetries:5}));
  const root=join(home,'Test product');
  mkdirSync(root,{mode:0o700});
  const base=win?{USERPROFILE:home,SystemRoot:process.env.SystemRoot,PATH:process.env.PATH}:
    process.platform==='linux'?await isolatedKeyring(t,home):{HOME:home,PATH:process.env.PATH};
  const env={...base,HASHISH_TEST_KEYSTORE:'1'};
  const command=async action=>{
    const {stdout,stderr}=await run(program,[root,action],{env,windowsHide:true,timeout:45000});
    assert.ok(!stderr);
    return JSON.parse(stdout);
  };
  const check=async (origin,key,status)=>{
    const res=await fetch(origin+'/api',{method:'POST',body:'{"tool":"test"}',
      headers:{origin,'X-Hashish-Map':key,'Content-Type':'application/json'},
      signal:AbortSignal.timeout(5000)});
    assert.equal(res.status,status);
    if(status===200)assert.deepEqual(await res.json(),{ready:true});
  };
  assert.deepEqual(await command('status'),{state:'stopped'});
  try {
    const first=await command('start');
    const before=new URL(first.url);
    assert.equal(before.origin,'http://127.0.0.1:'+first.port);
    await check(before.origin,before.hash.slice(1),200);
    assert.ok((await command('start')).url===first.url);
    const info=await command('status');
    assert.equal(info.pid,first.pid);
    assert.ok(!('url' in info));
    const next=await command('restart');
    const after=new URL(next.url);
    assert.ok(next.pid!==first.pid && after.hash!==before.hash);
    await check(after.origin,before.hash.slice(1),403);
    await check(after.origin,after.hash.slice(1),200);
    assert.deepEqual(await command('stop'),{state:'stopped'});
    const listener=createServer();
    try {
      await new Promise((resolve,reject)=>listener.once('error',reject).listen(next.port,'127.0.0.1',resolve));
    } finally { listener.close(); }
  } finally {
    await command('stop');
  }
  assert.deepEqual(await command('status'),{state:'stopped'});
});
