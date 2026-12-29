// Test accounts are unique even on a test runner that reuses its OS user.
// No credential contents or account names are logged.
import assert from 'node:assert/strict';
import {execFile} from 'node:child_process';
import {randomBytes} from 'node:crypto';
import {mkdirSync,mkdtempSync,readdirSync,readFileSync,realpathSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {basename,join,resolve} from 'node:path';
import test from 'node:test';
import {promisify} from 'node:util';
import {isolatedKeyring} from './keyring.mjs';

const run=promisify(execFile),win=process.platform==='win32';
const program=resolve(process.env.HASHISH_VAULT_FIXTURE||(win?'bin/vault-host.exe':'bin/vault-host'));
const pin=JSON.parse(readFileSync(new URL('../../hashish/testing/testdata/pi-interface-kits.json',import.meta.url)));
const expected=pin.suites.find(s=>s.name==='vault').rows.find(r=>r.fault==='normal');

test('Vroom OS vault passes the pinned kit and survives competing provisions and restarts',{
  skip:process.env.HASHISH_TEST_KEYSTORE!=='1',timeout:240000,
},async t=>{
  const home=realpathSync(mkdtempSync(join(tmpdir(),'hashish-vault-')));
  t.after(()=>rmSync(home,{recursive:true,force:true,maxRetries:5}));
  const root=join(home,'Vault fixture');
  mkdirSync(root,{mode:0o700});
  const env=win?{USERPROFILE:home,SystemRoot:process.env.SystemRoot,PATH:process.env.PATH}:
    process.platform==='linux'?await isolatedKeyring(t,home):{HOME:process.env.HOME,PATH:process.env.PATH};
  if(process.platform==='darwin'){
    const keychain=process.env.HASHISH_TEST_KEYCHAIN;
    assert.ok(keychain&&basename(keychain)==='hashish-test.keychain-db');
    for(const verb of ['default-keychain','list-keychains']){
      const {stdout}=await run('/usr/bin/security',[verb,'-d','user']);
      const paths=stdout.trim().split(/\r?\n/).map(s=>realpathSync(s.trim().replace(/^"|"$/g,'')));
      assert.deepEqual(paths,[realpathSync(keychain)]);
    }
  }
  env.HASHISH_TEST_KEYSTORE='1';
  async function invoke(action,...args){
    const childEnv=action==='offline'?{...env,DBUS_SESSION_BUS_ADDRESS:'unix:path='+join(home,'absent')}:env;
    const result=await run(program,[root,action,...args],{env:childEnv,timeout:25000,windowsHide:true})
      .catch(()=>assert.fail('OS vault fixture failed during '+action));
    assert.ok(!result.stderr);
    return result.stdout.trim();
  }
  const begun=performance.now();
  const cases=await invoke('kit');
  assert.equal(pin.revision,'24110871cb139a4a4cfb77fcec32cc6ceb147708');
  assert.equal(expected.passed.length,6);
  assert.ok(cases===expected.passed.join(','));
  t.diagnostic('Six native vault cases including cleanup in '+(performance.now()-begun).toFixed(2)+' ms');
  const a=randomBytes(32).toString('hex'),b=randomBytes(32).toString('hex');
  const different='0'.repeat(64);
  const check=async(action,...args)=>assert.ok(await invoke(action,...args)==='ok',action);
  await check('absent',a,different);
  const start=performance.now();
  const attempts=await Promise.allSettled(Array.from({length:6},()=>invoke('provision',a)));
  const values=attempts.filter(a=>a.status==='fulfilled').map(a=>a.value);
  const actual=values[0];
  assert.ok(actual&&/^[0-9a-f]{64}$/.test(actual),'no fingerprint');
  try{
    assert.ok(values.length===6&&values.every(v=>v===actual),'provision replaced a key');
    t.diagnostic('Six racing V processes converged in '+(performance.now()-start).toFixed(2)+' ms');
    await check('load',a,actual);
    await check('absent',b,actual);
    await check('wrong',a,different);
    await check('load',a,actual);
    if(process.platform==='linux')await check('offline',a,actual);
    assert.ok(await invoke('provision',a)===actual);
  }finally{
    await check('retire',a,actual);
  }
  await check('absent',a,actual);
  assert.deepEqual(readdirSync(root),[]);
  // Compile the private-module test in the same isolated OS account.
  // Its direct record injection cannot be invoked from the host CLI.
  const compiler=process.env.HASHISH_VAULT_TEST_CC;
  if(compiler){
    assert.ok(['clang','gcc'].includes(compiler));
    const exe=resolve(win?'.tools/v/v.exe':'.tools/v/v');
    const testEnv={...env,TMP:home,TEMP:home,TMPDIR:home};
    const checkRecords=await run(exe,['-cc',compiler,'hashish/internal/keystore/vault_test.v'],
      {env:testEnv,timeout:120000,windowsHide:true}).catch(()=>assert.fail('Native record replay failed'));
    assert.ok(checkRecords.stdout.includes('Matched 11 native vault record cases'));
    t.diagnostic('Eleven native record cases matched the pinned Keychain decisions');
  }
});
