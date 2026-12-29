// Synthetic signed-in clients and system keys only. Compare names, skips,
// successful resolutions and refreshes against the pinned Pi registrations.
import assert from 'node:assert/strict';
import {execFile} from 'node:child_process';
import {readFileSync,readdirSync} from 'node:fs';
import {resolve} from 'node:path';
import test from 'node:test';
import {isDeepStrictEqual,promisify} from 'node:util';
import {vaultFixture} from './vault-fixture.mjs';

const run=promisify(execFile);
const program=resolve(process.env.HASHISH_PROVIDER_FIXTURE||
  (process.platform==='win32'?'bin/provider-host.exe':'bin/provider-host'));
const pin=JSON.parse(readFileSync(new URL('../../hashish/testing/testdata/pi-provider-server.json',import.meta.url)));
test('Three provider profiles match Pi over signed-in Chord with OS key custody',{
  skip:process.env.HASHISH_TEST_KEYSTORE!=='1',timeout:180000,
},async t=>{
  const {home,root,env}=await vaultFixture(t);
  const {stdout,stderr}=await run(program,[root],{
    env:{...env,TMP:home,TEMP:home,TMPDIR:home},timeout:150000,windowsHide:true,
  }).catch(e=>{
    const first=e.stderr?.split(/\r?\n/)[0]??'';
    const [stage,cases='']=first.split(' ');
    const ids=cases.split(',').filter(id=>pin.profiles.some(p=>p.passed.includes(id)));
    const detail=['custody','cleanup','contract'].includes(stage)&&ids.length
      ?' during '+stage+' ('+ids.join(', ')+')':'';
    assert.fail('Provider fixture failed'+detail);
  });
  assert.ok(!stderr);
  assert.equal(pin.revision,'24110871cb139a4a4cfb77fcec32cc6ceb147708');
  assert.equal(pin.profiles.length,3);
  const rows=JSON.parse(stdout);
  assert.equal(rows.length,3);
  for(const [i,row] of rows.entries()){
    const {cases,references,duration_ms,...profile}=row;
    assert.ok(isDeepStrictEqual(profile,pin.profiles[i]),'Provider comparison '+i);
    assert.equal(cases,9);
    assert.ok(Number.isInteger(references)&&references>0&&Number.isSafeInteger(duration_ms)&&duration_ms>0);
    t.diagnostic([profile.name,profile.passed.length+' passed',profile.skipped.length+' skipped',
      references+' references released',duration_ms+' ms'].join(' · '));
  }
  assert.deepEqual(readdirSync(root),[]);
  assert.deepEqual(readdirSync(home).filter(f=>f.startsWith('vroom-test-')),[]);
});
