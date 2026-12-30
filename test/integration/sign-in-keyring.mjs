// Run the actual OS round trip in a private Linux session, never in
// the developer's desktop keyring. Other OSes use the native CI job.
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import test from 'node:test';
import { isolatedKeyring } from './keyring.mjs';

test('Adopt, reopen, isolate and erase a synthetic sign-in', {
  skip: process.platform !== 'linux',
}, async t => {
  const home = mkdtempSync(join(tmpdir(), 'sign-in-'));
  t.after(() => rmSync(home, {recursive:true, force:true}));
  const vault = await isolatedKeyring(t, home);
  const program = resolve(process.env.HASHISH_SIGN_IN_TEST || 'bin/sign-ins');
  const run = spawnSync(program, [], {
    cwd: home, timeout: 30000, encoding: 'utf8',
    env: {...vault, LD_LIBRARY_PATH:process.env.LD_LIBRARY_PATH, HASHISH_TEST_KEYSTORE:'1'},
  });
  assert.ifError(run.error);
  assert.equal(run.status, 0, run.stderr);
});
