// The parent test supplies a disposable keyring, issuer, home and signed-in user.
import assert from 'node:assert/strict';
import { execFile, spawn } from 'node:child_process';
import { createHash } from 'node:crypto';
import { once } from 'node:events';
import { cpSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { basename, join } from 'node:path';
import { createInterface } from 'node:readline';
import { promisify } from 'node:util';

const run = promisify(execFile);
const fixtures = {
  github: { GITHUB_TOKEN: 'vault-fixture-github' },
  mongodb: { HASHSTACK_MONGODB_URI: 'mongodb://tester:vault-fixture-mongo@db.invalid:27017' },
  neo4j: { HASHSTACK_NEO4J_URI: 'neo4j+s://vault-fixture-graph.invalid',
    HASHSTACK_NEO4J_USER: 'vault-fixture-user', HASHSTACK_NEO4J_PASSWORD: 'vault-fixture-private phrase' },
};
const clean = text => assert.ok(!/vault-fixture-|fixture-(token|device|subject)/.test(text),
  'A credential reached the output or audit log');

// Exercise the embedded bridge using only local stand-ins for driver packages.
// Store expected digests in the fake modules so no fixture secrets go on disk.
function driver(dir, name, values, source) {
  const module = join(dir, 'node_modules', name);
  mkdirSync(module, { recursive: true });
  const digest = createHash('sha256').update(JSON.stringify(Object.values(values))).digest('hex');
  writeFileSync(join(module, 'index.js'), `
    const assert = require('node:assert/strict');
    const verify = (...values) => assert.equal(require('node:crypto').createHash('sha256')
      .update(JSON.stringify(values)).digest('hex'), '${digest}');
    for (const key of ['GH_TOKEN','GITHUB_TOKEN','DBUS_SESSION_BUS_ADDRESS','HASHSTACK_CLIENT_ID'])
      assert.equal(process.env[key], undefined);
    ${source}`);
}

export async function exerciseCredentials(cli, home, session, user) {
  assert.equal(process.platform, 'linux');
  assert.equal(session.HOME, home);
  assert.equal(session.XDG_RUNTIME_DIR, join(home, 'run'));
  assert.match(session.DBUS_SESSION_BUS_ADDRESS, /^unix:/);
  assert.notEqual(session.DBUS_SESSION_BUS_ADDRESS, process.env.DBUS_SESSION_BUS_ADDRESS);
  const root = join(home, 'credential-dispatch'), drivers = join(home, 'credential-drivers');
  cpSync('examples/dispatch', root, { recursive: true, filter: p => basename(p) !== '.hashstack' });
  const policy = JSON.parse(readFileSync('examples/harness/dispatch.json', 'utf8'));
  policy.tools.push('catalog.review');
  policy.toolchains.push('node-drivers');
  policy.directives.find(d => d.id === 'local').deny = ['catalog.publish'];
  policy.agents.reviewer = ['review_mongodb', 'review_neo4j'];
  policy.principals[user] = { agents: ['reviewer'], audit: true };
  for (const backend of ['mongodb', 'neo4j']) {
    policy.skills['review_' + backend] = { backend, steps: ['catalog.review'], description: 'Review fixture records.' };
  }
  writeFileSync(join(root, 'harness.json'), JSON.stringify(policy));
  driver(drivers, 'mongodb', fixtures.mongodb, `
    for (const key of ['URI','USER','PASSWORD']) assert.equal(process.env['HASHSTACK_NEO4J_' + key], undefined);
    exports.MongoClient = class {
      constructor(uri) { verify(uri); this.options = {} }
      db() { return this } collection() { return this } find() { return this }
      sort() { return this } limit() { return [] } close() {}
    };`);
  driver(drivers, 'neo4j-driver', fixtures.neo4j, `
    assert.equal(process.env.HASHSTACK_MONGODB_URI, undefined);
    exports.auth = { basic: (user, password) => [user, password] };
    exports.driver = (uri, auth) => { verify(uri, ...auth); return exports };
    exports.session = () => exports;
    exports.run = () => [];
    exports.close = () => {};`);

  const env = { ...session, HASHSTACK_AGENT: 'reviewer' };
  async function command(args, extra = {}) {
    const { stdout, stderr } = await run(cli, [...args, '--root', root], {
      env: { ...env, ...extra }, timeout: 15000,
    }).catch(error => { clean(error.stdout + error.stderr); throw error; });
    clean(stdout + stderr);
    return JSON.parse(stdout);
  }
  env.HASHSTACK_POLICY_SHA256 = (await command(['review'])).approvalDigest;
  async function credential(action, service) {
    const receipt = await command(['credential', action, service], action === 'store' ? fixtures[service] : {});
    assert.deepEqual(receipt, { service, action });
  }
  for (const service of Object.keys(fixtures)) await credential('store', service);
  assert.deepEqual(await command(['whoami']), { user });

  // The live MCP process has no stored secrets in its launcher environment.
  // A conflicting Neo4j endpoint must never receive a stored password.
  const child = spawn(cli, ['harness-mcp', '--root', root], { timeout: 30000, env: {
    ...env, HASHSTACK_DRIVERS: drivers, HASHSTACK_NODE: process.execPath,
    HASHISH_MONGODB_CREDENTIAL: 'system', HASHISH_NEO4J_CREDENTIAL: 'system',
    HASHSTACK_NEO4J_URI: 'neo4j+s://vault-fixture-decoy.invalid', GH_TOKEN: 'vault-fixture-decoy',
  } });
  const finished = once(child, 'close');
  const lines = createInterface({ input: child.stdout })[Symbol.asyncIterator]();
  let stderr = '', stdout = '', id = 0;
  child.stderr.on('data', chunk => { stderr += chunk; });
  child.stdout.on('data', chunk => { stdout += chunk; });
  async function call(method, params) {
    child.stdin.write(JSON.stringify({ jsonrpc: '2.0', id: ++id, method, params }) + '\n');
    const { value } = await lines.next();
    clean(value);
    const message = JSON.parse(value);
    assert.equal(message.id, id);
    return message.result;
  }
  try {
    assert.ok(await call('initialize', { protocolVersion: '2025-11-25' }));
    child.stdin.write('{"jsonrpc":"2.0","method":"notifications/initialized"}\n');
    await credential('erase', 'github');
    for (const backend of ['mongodb', 'neo4j']) {
      const review = () => call('tools/call', { name: 'review_' + backend, arguments: {} });
      const result = await review();
      assert.ok(!result.isError);
      const report = JSON.parse(result.content[0].text);
      assert.equal(report.backend, backend);
      assert.equal(report.recordCount, 0);
      await credential('erase', backend);
      const denied = await review();
      assert.equal(denied.isError, true);
      assert.match(denied.content[0].text, /credential missing from the OS credential store/);
    }
  } finally {
    child.stdin.end();
    await finished;
    clean(stdout + stderr);
  }
  assert.deepEqual(await command(['whoami']), { user });
  const { events } = await command(['activity', '--limit', '500']);
  for (const service of Object.keys(fixtures)) {
    for (const action of ['store', 'erase']) {
      assert.ok(events.some(e => e.action === 'auth.credential.' + action + '.' + service && e.outcome === 'success'));
    }
  }
  clean(readFileSync(join(root, '.hashstack/audit.sqlite'), 'latin1'));
}
