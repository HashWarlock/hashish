// Offline process checks for the built CLI. No plugin loader or account is required.
import assert from 'node:assert/strict';
import { spawn, spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, realpathSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { createInterface } from 'node:readline';
import test from 'node:test';
import { setTimeout as delay } from 'node:timers/promises';
import { fileURLToPath } from 'node:url';

const cli = fileURLToPath(new URL(process.platform === 'win32'
  ? '../../bin/hashish.exe' : '../../bin/hashish', import.meta.url));
const privateText = 'synthetic-content-not-for-display';

function fixture(t) {
  const root = realpathSync(mkdtempSync(join(tmpdir(), 'hashish-plugin-')));
  const marker = join(root, 'executed');
  t.after(() => {
    try {
      assert.ok(!existsSync(marker), 'a plugin ran during discovery');
    } finally {
      rmSync(root, {recursive: true, force: true, maxRetries: 3});
    }
  });
  const env = {PATH: process.env.PATH, SystemRoot: process.env.SystemRoot, HOME: root,
    USERPROFILE: root, TMPDIR: root, TEMP: root, TMP: root};
  const options = {cwd: root, env, windowsHide: true};
  const path = name => join(root, name);
  async function move(from, to) {
    // A concurrent Windows scan holds directory handles without delete sharing.
    for (let attempt = 0; ; attempt++) {
      try {
        return renameSync(path(from), path(to));
      } catch (error) {
        if (process.platform !== 'win32' || attempt >= 20 ||
            !['EPERM', 'EBUSY', 'EACCES'].includes(error.code)) throw error;
        await delay(50);
      }
    }
  }
  function write(file, data) {
    mkdirSync(dirname(path(file)), {recursive: true});
    writeFileSync(path(file), data);
  }
  function plugin(dir, name, fields = {}) {
    write(dir + '/plugin.json', JSON.stringify({
      name, version: '1.0', title: 'Example', description: privateText, ...fields,
    }));
  }
  // Valid in both modules and scripts on Node 24. Even if executed from
  // another working directory, the marker stays inside this test's root.
  const code = 'process.getBuiltinModule("fs").writeFileSync(' + JSON.stringify(marker)
    + ', "' + privateText + '");';
  function scan(status, ...args) {
    const result = spawnSync(cli, ['vroom', 'plugin-scan', ...args, '--root', root],
      {...options, encoding: 'utf8', timeout: 15000});
    assert.ifError(result.error);
    assert.ok(!result.stdout.includes(privateText) && !result.stderr.includes(privateText));
    const exit = status === 'error' ? 1 : ['refused','needsCompanions'].includes(status) ? 2 : 0;
    assert.equal(result.status, exit, result.stderr);
    if (exit === 1) {
      assert.equal(result.stdout, '');
      assert.ok(result.stderr.includes('hashish:'));
      return;
    }
    return preview(result.stdout, status);
  }
  return {root, options, code, move, write, plugin, scan};
}

function preview(text, status) {
  assert.ok(!text.includes(privateText));
  const result = JSON.parse(text);
  assert.equal(result.mode, 'localPreview');
  assert.equal(result.applied, false);
  assert.equal(result.status, status);
  return result;
}

test('plugin-scan resolves two local layers without running facets or applying plans', t => {
  const {plugin, write, scan, code} = fixture(t);
  plugin('own/client', 'acme.client', {requires: ['acme.data']});
  write('own/client/server.ts', code);
  write('own/client/plugin.ts', 'export const client = plugin("acme.client");');
  write('own/client/README.md', privateText);
  plugin('shared/client', 'acme.hidden');
  plugin('shared/alternative', 'acme.client');
  plugin('shared/@acme/data', 'acme.data', {default: 'off'});
  write('shared/@acme/data/src/worker.mjs', code);
  write('shared/@acme/data/src/web.tsx', code);
  const inventory = scan('inventory', 'own');
  assert.deepEqual(inventory.folders[0].facets, ['server']);
  assert.equal(inventory.folders[0].readme, true);
  assert.equal(inventory.folders[0].maker, 'matched');
  const plan = (status, data) => {
    write('plan.json', JSON.stringify(data));
    return scan(status, 'own', 'plan.json', 'shared');
  };
  const change = {plugins: ['acme.client'], on: true, switches: {'acme.client': false}};
  const proposal = plan('needsCompanions', change);
  assert.deepEqual(proposal.also, ['acme.data']);
  const state = name => proposal.states.find(row => row.name === name);
  assert.equal(state('pi.auth').origin, 'shipped');
  assert.equal(state('acme.client').origin, 'own');
  assert.equal(state('acme.client').source, 'app');
  assert.equal(state('acme.client').on, false);
  assert.equal(state('acme.data').origin, 'shared');
  assert.deepEqual(state('acme.data').facets, ['worker', 'web']);
  assert.equal(state('acme.hidden'), undefined);
  assert.equal(proposal.folders.length, 4);
  for (const folder of ['client', 'alternative']) {
    const row = proposal.folders.find(f => f.layer === 'shared' && f.folder === folder);
    assert.equal(row.verdict, 'shadowed');
  }
  plan('namedOnly', {...change, others: 'leave'});
  plan('consistent', {...change, fileOn: ['acme.data']});
  const denied = plan('refused', {...change, deny: ['acme.data']});
  assert.deepEqual(denied.problems, [
    {kind: 'blocked', plugin: 'acme.client', through: ['acme.data'], reason: 'denied'},
  ]);
  const admin = plan('refused', {required: ['acme.client', 'acme.data']});
  assert.deepEqual(admin.states, []);
  assert.deepEqual(admin.problems.map(p => [p.kind, p.plugin, p.reason]), [
    ['discovery', 'acme.client', 'missing'], ['discovery', 'acme.data', 'missing'],
  ]);
  assert.deepEqual(scan('inventory', 'own'), inventory);
});

test('plugin-scan separates refused folders from invalid inputs and omits file contents', t => {
  const {plugin, write, scan, code} = fixture(t);
  plugin('own/one', 'acme.duplicate');
  plugin('own/two', 'acme.duplicate');
  plugin('own/reserved', 'pi.auth');
  plugin('own/empty', 'acme.empty');
  plugin('own/conflict', 'acme.conflict');
  write('own/conflict/plugin.ts', 'export const a = plugin("acme.other");');
  write('own/absent/server.ts', code);
  write('own/broken/plugin.json', '{"name":"' + privateText + '"');
  write('own/oversize/plugin.json', privateText.repeat(1024));
  const report = scan('refused', 'own');
  assert.ok(report.folders.every(f => f.verdict === 'refused'));
  assert.deepEqual(Object.fromEntries(report.folders.map(f => [f.folder, f.reason])), {
    one: 'duplicate', two: 'duplicate', reserved: 'reserved', conflict: 'mismatch',
    absent: 'missing', broken: 'json', oversize: 'too_large', empty: 'no_facets',
  });
  assert.equal(report.states.find(row => row.name === 'pi.auth').origin, 'shipped');
  assert.ok(report.states.every(row => row.origin === 'shipped'));
  scan('error', 'missing');
  scan('error', 'own/broken/plugin.json');
  scan('error', 'own', 'own/broken/plugin.json');
  write('plan.json', JSON.stringify({plugins: [privateText], on: 'invalid'}));
  scan('error', 'own', 'plan.json');
  write('own/absent/server.js', code);
  scan('error', 'own');
});

test('plugin-scan honors package exclusions and refuses incomplete or escaping listings', t => {
  const {plugin, write, scan, code} = fixture(t);
  plugin('own/apps/active', 'acme.active');
  write('own/apps/active/web.js', code);
  write('own/apps/active/src/server.ts', code);
  plugin('own/apps/draft', 'acme.draft');
  write('own/apps/draft/worker.ts', code);
  const list = (...plugins) => write('own/package.json', JSON.stringify({chord: {plugins}}));
  list('apps/*', 'apps/active', '!apps/draft');
  const view = scan('inventory', 'own');
  assert.deepEqual(view.folders.map(row => row.folder), ['apps/active']);
  assert.deepEqual(view.folders[0].facets, ['web']);
  assert.ok(!view.states.some(row => row.name === 'acme.draft'));
  list('apps/*', '../other');
  scan('error', 'own');
  list('apps/*', '!apps/*');
  scan('error', 'own');
  write('own/package.json', '{"chord":');
  scan('error', 'own');
});

test('plugin-watch suppresses repeats, preserves claims across failures and forgets removed folders', async t => {
  const {root, options, write, move, plugin, code} = fixture(t);
  plugin('own/demo', 'acme.demo');
  write('own/demo/server.ts', code);
  const watcher = spawn(cli, ['vroom', 'plugin-watch', 'own', '--root', root], options);
  const closed = new Promise(resolve => watcher.once('close', resolve));
  const deadline = setTimeout(() => watcher.kill('SIGKILL'), 30000);
  let errors = '';
  watcher.on('error', error => { errors += error.message; });
  watcher.stderr.setEncoding('utf8').on('data', chunk => { errors += chunk; });
  const events = createInterface({input: watcher.stdout, crlfDelay: Infinity})[Symbol.asyncIterator]();
  async function next(status) {
    const {value, done} = await events.next();
    assert.ok(!done, 'watcher stopped before ' + status + ': ' + errors);
    return preview(value, status);
  }
  try {
    const first = await next('inventory');
    assert.equal(first.folders[0].claim, 'acme.demo');
    // Leave the snapshot unchanged through one poll. A repeated inventory
    // would be queued by readline and fail the very next status check.
    await delay(1250);
    await move('own', 'paused');
    const outage = await next('unavailable');
    assert.deepEqual(outage.folders, []);
    assert.deepEqual(outage.states, []);
    write('paused/demo/plugin.json', '{' + privateText);
    await move('paused', 'own');
    const broken = await next('refused');
    assert.equal(broken.folders[0].reason, 'json');
    assert.equal(broken.folders[0].claim, 'acme.demo');
    plugin('replacement', 'acme.demo');
    await move('replacement/plugin.json', 'own/demo/plugin.json');
    assert.deepEqual(await next('inventory'), first);
    await move('own/demo', 'removed');
    const empty = await next('inventory');
    assert.deepEqual(empty.folders, []);
    assert.ok(!empty.states.some(row => row.name === 'acme.demo'));
    write('removed/plugin.json', '{' + privateText);
    await move('removed', 'own/demo');
    assert.equal((await next('refused')).folders[0].claim, '');
  } finally {
    clearTimeout(deadline);
    watcher.kill('SIGKILL');
    await closed;
    assert.ok(!errors.includes(privateText));
  }
});
