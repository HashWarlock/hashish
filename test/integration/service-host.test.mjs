// Explicit opt-in for a test credential store. Never inherit a Linux bus.
import assert from 'node:assert/strict';
import {execFile} from 'node:child_process';
import {createHash} from 'node:crypto';
import {existsSync,mkdirSync,mkdtempSync,readFileSync,realpathSync,rmSync} from 'node:fs';
import {createServer} from 'node:net';
import {tmpdir} from 'node:os';
import {basename,join,resolve} from 'node:path';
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
  if (process.platform==='darwin') {
    // Security.framework must see the same user profile that selected the
    // private test Keychain. Refuse a developer's normal login Keychain.
    const vault=process.env.HASHISH_TEST_KEYCHAIN;
    assert.ok(vault && basename(vault)==='hashish-test.keychain-db','Select the isolated test Keychain');
    const selected=async verb=>(await run('/usr/bin/security',[verb,'-d','user'])).stdout
      .trim().split(/\r?\n/).map(line=>realpathSync(line.trim().replace(/^"|"$/g,'')));
    assert.deepEqual(await selected('default-keychain'),[realpathSync(vault)]);
    assert.deepEqual(await selected('list-keychains'),[realpathSync(vault)]);
    base.HOME=process.env.HOME;
    const scope=createHash('sha256').update(root).digest('hex');
    const records=join(base.HOME,'.hashish-vroom-'+scope);
    assert.ok(!existsSync(records));
    t.after(()=>rmSync(records,{recursive:true,force:true,maxRetries:5}));
  }
  const env={...base,HASHISH_TEST_KEYSTORE:'1'};
  const command=async action=>{
    const {stdout,stderr}=await run(program,[root,action],{env,windowsHide:true,timeout:45000}).catch(error=>{
      const marker=join(root,'last-stage');
      const value=existsSync(marker)?readFileSync(marker,'utf8'):'';
      const stage=['acquiring','binding','saving-key','serving','closing'].includes(value)?value:'unknown';
      t.diagnostic('Service command '+action+' failed during '+stage);
      throw error;
    });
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
  let failed=false;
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
  } catch (err) {
    failed=true;
    throw err;
  } finally {
    await command('stop').catch(err=>{ if (!failed) throw err; });
  }
  assert.deepEqual(await command('status'),{state:'stopped'});
});
