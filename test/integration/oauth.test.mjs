// Exercise the compiled CLI over real TLS with a disposable issuer, home and product.
import assert from 'node:assert/strict';
import { radiusFixture } from './radius-roster.mjs';
import { execFile, execFileSync, spawn } from 'node:child_process';
import { once } from 'node:events';
import { cpSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { createServer } from 'node:https';
import { tmpdir } from 'node:os';
import { basename, join, resolve } from 'node:path';
import { createInterface } from 'node:readline';
import test from 'node:test';
import { promisify } from 'node:util';
import { exerciseExtensions } from './extensions.mjs';
import { exerciseCredentials } from './credentials.mjs';
import { isolatedKeyring } from './keyring.mjs';
import { mapChecks, withMapUsers } from './map.mjs';
import { exerciseModelPolicy } from './model-policy.mjs';
import { exerciseService } from './vroom-service.mjs';

const run = promisify(execFile);
const cli = resolve('bin/hashish');
// Each case gets a fresh identity, issuer and private credential store.
const suiteSeconds = process.env.HASHISH_VROOM_BROWSER === '1' ? 720 : 480;
const read = name => JSON.parse(readFileSync(name, 'utf8'));
const secrets = /fixture-token|fixture-device|fixture-subject/;

function signedIn(name, check) {
  test('signed-in ' + name, { timeout: suiteSeconds * 1000, skip: process.platform !== 'linux' }, async t => {
    // Cancellation can arrive while a case is still awaiting I/O. Dispose
    // children and listeners before their private homes, even on timeout.
    const resources = new AsyncDisposableStack();
    let done;
    const close = () => done ??= resources.disposeAsync();
    t.after(close);
    // The hook awaits the same promise and reports any cleanup errors.
    t.signal.addEventListener('abort', () => { close().catch(() => {}); }, { once: true });
    await withIssuer({ after: fn => resources.defer(fn) }, check);
  });
}

async function withIssuer(t, check) {
  const home = mkdtempSync(join(tmpdir(), 'hashstack-login-'));
  t.after(() => rmSync(home, { recursive: true, force: true }));
  const root = join(home, 'dispatch');
  const cert = join(home, 'cert.pem');
  const key = join(home, 'key.pem');
  let issuer;
  let revoked = false, pauseUserInfo, onIdentity;
  const directory = radiusFixture();
  execFileSync('openssl', ['req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '1',
    '-subj', '/CN=127.0.0.1', '-addext', 'subjectAltName=IP:127.0.0.1',
    '-out', cert, '-keyout', key], { stdio: 'ignore' });
  const provider = createServer({ cert: readFileSync(cert), key: readFileSync(key) },
    async (req, res) => {
      function reply(data, code = 200) {
        res.writeHead(code, { 'Content-Type': 'application/json' });
        res.end(JSON.stringify(data));
      }
      if (req.method === 'GET' && req.url === '/user') {
        const peer = req.headers.authorization === 'Bearer fixture-token-peer';
        if (revoked || (!peer && req.headers.authorization !== 'Bearer fixture-token')) {
          return reply({ error: 'fixture-token' }, 401);
        }
        const send = () => reply({ sub: peer ? 'fixture-subject-peer' : 'fixture-subject', iss: issuer });
        onIdentity?.();
        if (pauseUserInfo) {
          const suspend = pauseUserInfo;
          pauseUserInfo = undefined;
          return suspend(send);
        }
        return send();
      }
      if (directory.handle(req,res)) return;
      if (req.headers.authorization) return reply({}, 400);
      if (req.method === 'GET' && req.url === '/.well-known/openid-configuration') {
        return reply({ issuer, device_authorization_endpoint: issuer + '/device',
          token_endpoint: issuer + '/token', userinfo_endpoint: issuer + '/user' });
      }
      if (req.method !== 'POST') return reply({}, 400);
      let body = '';
      for await (const chunk of req) body += chunk;
      const params = new URLSearchParams(body);
      const peer = params.get('client_id') === 'peer+client';
      if (!peer && params.get('client_id') !== 'test+client') return reply({}, 400);
      const device = peer ? 'fixture-device+2' : 'fixture-device+1';
      if (req.url === '/device' && params.get('scope') === 'openid') {
        return reply({ verification_uri: issuer + '/verify', user_code: 'EXAMPLE',
          device_code: device, expires_in: 60, interval: 1 });
      }
      if (req.url === '/token' && params.get('device_code') === device
          && params.get('grant_type') === 'urn:ietf:params:oauth:grant-type:device_code') {
        // Only the explicit revocation and logout checks should expire this grant.
        return reply({ token_type: 'Bearer',
          access_token: peer ? 'fixture-token-peer' : 'fixture-token', expires_in: suiteSeconds + 60 });
      }
      reply({}, 400);
    });
  t.after(() => {
    provider.close();
    provider.closeAllConnections();
  });
  provider.listen(0, '127.0.0.1');
  await once(provider, 'listening');
  issuer = 'https://127.0.0.1:' + provider.address().port;
  const env = { ...await isolatedKeyring(t, home), CURL_CA_BUNDLE: cert,
    HASHSTACK_ISSUER: issuer, HASHSTACK_CLIENT_ID: 'test+client', HASHSTACK_AGENT: 'orchestrator' };
  cpSync('examples/dispatch', root, { recursive: true, filter: p => basename(p) !== '.hashstack' });
  async function output(...args) {
    const { stdout, stderr } = await run(cli, [...args, '--root', root], { env, timeout: 15000 });
    assert.doesNotMatch(stdout + stderr, secrets);
    return stdout;
  }
  async function command(...args) {
    return JSON.parse(await output(...args));
  }
  const cache = join(home, '.hashstack-auth', 'session');
  const broken = { ...env, DBUS_SESSION_BUS_ADDRESS: 'unix:path=' + join(home, 'no-bus') };
  const unavailable = e => e.code === 1 && /credential store/.test(e.stderr)
    && !secrets.test(e.stdout + e.stderr);
  await assert.rejects(run(cli, ['login', '--root', root], { env: broken, timeout: 15000 }), unavailable);
  assert.equal(existsSync(cache), false);
  const { user } = await command('login');
  assert.equal(existsSync(cache), false);
  assert.match(user, /^sha256:[0-9a-f]{64}$/);
  assert.deepEqual(await command('whoami'), { user });
  await check({ t, cli, home, root, user, session: env, secrets, directory, command, output,
    cache, broken, unavailable, issuer,
    watchIdentity(fn) { onIdentity = fn; },
    pauseIdentity(fn) { pauseUserInfo = fn; },
    setRevoked(value) { revoked = value; } });
}

signedIn('service restart and revocation', exerciseService);
for (const [name, check] of Object.entries(mapChecks)) {
  signedIn(name, fixture => withMapUsers(fixture, check));
}
signedIn('model policy and stream isolation', exerciseModelPolicy);
signedIn('extension workers, routing and policy enforcement', ({ home, session, user }) =>
  exerciseExtensions(cli, home, session, user));
signedIn('workflow, scoped MCP access, telemetry, revocation and logout', async ({
  home, root, user, session: env, command, output, cache, broken, unavailable, issuer,
  pauseIdentity, setRevoked,
}) => {
  await exerciseCredentials(cli, home, env, user);
  const policy = read('examples/harness/dispatch.json');
  policy.principals[user] = { agents: ['orchestrator'], workflowOnly: true, audit: false };
  writeFileSync(join(root, 'harness.json'), JSON.stringify(policy));
  env.HASHSTACK_POLICY_SHA256 = (await command('review')).approvalDigest;
  const report = await command('run', 'examples/harness/inspect.json');
  assert.equal(report.status, 'completed');
  assert.equal(report.output.approved, true);

  // Exercise the root product example in isolation from the operator's own log.
  const native = join(home, 'hashish');
  for (const source of ['docs', 'standards.json', 'product.json', 'mise.toml']) {
    cpSync(source, join(native, source), { recursive: true });
  }
  const localPolicy = read('harness.json');
  localPolicy.principals[user] = { agents: ['coordinator'], workflowOnly: true, audit: false };
  writeFileSync(join(native, 'harness.json'), JSON.stringify(localPolicy));
  const localEnv = { ...env, HASHSTACK_AGENT: 'coordinator' };
  const review = await run(cli, ['review', '--root', native], { env: localEnv });
  localEnv.HASHSTACK_POLICY_SHA256 = JSON.parse(review.stdout).approvalDigest;
  const inspected = await run(cli, ['run', 'examples/harness/hashish.json', '--root', native],
    { env: localEnv, timeout: 15000 });
  assert.equal(JSON.parse(inspected.stdout).output.id, 'product:hashish');

  const child = spawn(cli, ['harness-mcp', '--root', root], { env, timeout: 30000 });
  const finished = once(child, 'close');
  const lines = createInterface({ input: child.stdout })[Symbol.asyncIterator]();
  let id = 0;
  async function call(method, params = {}) {
    child.stdin.write(JSON.stringify({ jsonrpc: '2.0', id: ++id, method, params }) + '\n');
    const { value } = await lines.next();
    assert.doesNotMatch(value, secrets);
    const message = JSON.parse(value);
    assert.equal(message.id, id);
    return message;
  }
  try {
    assert.ok((await call('initialize', { protocolVersion: '2025-11-25' })).result);
    child.stdin.write('{"jsonrpc":"2.0","method":"notifications/initialized"}\n');
    const list = (await call('tools/list')).result.tools.map(tool => tool.name);
    assert.deepEqual(list, ['workflow.inspect']);
    const direct = await call('tools/call', { name: 'read', arguments: { id: 'product:dispatch' } });
    assert.equal(direct.result.isError, true);
    const workflow = await call('tools/call', { name: 'workflow.inspect',
      arguments: { query: 'product:dispatch' } });
    const result = JSON.parse(workflow.result.content[0].text);
    assert.deepEqual(result.output, report.output);
    const log = await command('activity', '--trace', result.traceId, '--limit', '500');
    assert.equal(log.summary.traces, 1);
    assert.equal(log.truncated, false);
    assert.ok(log.events.every(e => e.user === user && e.trace === result.traceId));
    assert.ok(log.events.some(e => e.action === 'rule.cisa.recorded-steps' && e.agent === 'guard'));
    assert.deepEqual(log.events.filter(e => e.node && e.outcome === 'success' && /^(node|skill)\./.test(e.action))
      .map(e => e.node).reverse(), policy.workflows.inspect.nodes.map(n => n.id));

    // A historical trace is stable as the queries themselves receive new trace IDs.
    const filters = ['--trace', result.traceId];
    const metrics = await command('telemetry', ...filters);
    assert.deepEqual(metrics, await command('telemetry', ...filters, '--user', user, '--format=json'));
    assert.equal(metrics.summary.traces, 1);
    assert.equal(metrics.summary.events, log.events.length);
    assert.equal(metrics.summary.completed, log.events.filter(e => e.outcome !== 'started').length);
    assert.equal(metrics.summary.durationSumMs, log.events.reduce((sum, e) => sum + e.durationMs, 0));
    assert.ok(metrics.categories.some(c => c.category === 'rule' && c.success > 0));
    const tools = metrics.categories.find(c => c.category === 'tool');
    assert.ok(tools?.success >= 2);
    const text = await output('telemetry', ...filters, '--format', 'prometheus');
    assert.match(text, /^hashish_traces_total 1$/m);
    assert.match(text, /^hashish_actions_total\{category="rule",outcome="success"\} [1-9]\d*$/m);
    assert.ok(text.includes(`hashish_action_duration_seconds_bucket{category="tool",le="+Inf"} ${tools.completed}\n`));
    assert.ok(text.endsWith('\n'));
    for (const body of [text, JSON.stringify(metrics)]) {
      assert.ok(!body.includes(user) && !body.includes(result.traceId));
      assert.doesNotMatch(body, /orchestrator|analyst|guard|product:dispatch|rule\.cisa/);
    }
    await assert.rejects(output('telemetry', '--format', 'xml'),
      e => e.code === 1 && !e.stdout && /--format/.test(e.stderr));
    await assert.rejects(output('telemetry', '--user', 'anonymous', '--format', 'prometheus'),
      e => e.code === 1 && !e.stdout && /Audit permission/.test(e.stderr));
    setRevoked(true);
    assert.equal((await call('tools/list')).error.code, -32001);
  } finally {
    child.stdin.end();
    await finished;
  }
  const denied = e => e.code === 1 && /Sign in/.test(e.stderr) && !secrets.test(e.stdout + e.stderr);
  await assert.rejects(output('telemetry', '--format=prometheus'), e => denied(e) && !e.stdout);
  await assert.rejects(command('whoami'), denied);
  assert.deepEqual(await command('logout'), { signedOut: true });
  setRevoked(false);
  await assert.rejects(command('whoami'), denied);
  // Upgrade from the legacy Unix session. Missing Secret Service must
  // never authorize directly from the file, even for a valid grant.
  mkdirSync(join(home, '.hashstack-auth'), { mode: 0o700 });
  const writeLegacy = () => writeFileSync(cache, JSON.stringify({ issuer, client_id: env.HASHSTACK_CLIENT_ID,
    subject: 'fixture-subject', token: 'fixture-token', expires: Math.floor(Date.now()/1000)+300 }),
    { mode: 0o600 });
  writeLegacy();
  await assert.rejects(run(cli, ['whoami', '--root', root], { env: broken, timeout: 15000 }), unavailable);
  assert.ok(existsSync(cache));
  assert.deepEqual(await command('whoami'), { user });
  assert.equal(existsSync(cache), false);
  assert.deepEqual(await command('whoami'), { user });
  assert.deepEqual(await command('logout'), { signedOut: true });
  await assert.rejects(command('whoami'), denied);
  // Hold UserInfo open while a separate process signs out. The delayed
  // migration must never re-create the credential that logout just erased.
  writeLegacy();
  const paused = new Promise(pauseIdentity);
  const slow = command('whoami');
  const resume = await Promise.race([paused, slow.then(() => assert.fail('Expected live verification'))]);
  try {
    assert.deepEqual(await command('logout'), { signedOut: true });
    assert.equal(existsSync(cache), false);
  } finally { resume(); }
  await assert.rejects(slow, denied);
  await assert.rejects(command('whoami'), denied);
  assert.doesNotMatch(readFileSync(join(root, '.hashstack/audit.sqlite'), 'latin1'), secrets);
});
