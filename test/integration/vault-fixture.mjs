// Credentials only in the isolated test vault. No personal bus or
// login keychain is eligible as a fallback.
import assert from 'node:assert/strict';
import {execFile} from 'node:child_process';
import {mkdirSync,mkdtempSync,realpathSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {basename,join} from 'node:path';
import {promisify} from 'node:util';
import {isolatedKeyring} from './keyring.mjs';

const run=promisify(execFile),win=process.platform==='win32';

export async function vaultFixture(t){
  assert.equal(process.env.HASHISH_TEST_KEYSTORE,'1');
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
  return {root,home,env};
}
