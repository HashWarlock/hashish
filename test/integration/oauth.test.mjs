// Exercise the compiled CLI over real TLS with a disposable issuer, home and product.
import assert from 'node:assert/strict';
import { execFile, execFileSync, spawn } from 'node:child_process';
import { once } from 'node:events';
import { cpSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { createServer } from 'node:https';
import { tmpdir } from 'node:os';
import { basename, join, resolve } from 'node:path';
import { createInterface } from 'node:readline';
import test from 'node:test';
import { promisify } from 'node:util';

const run = promisify(execFile);
const cli = resolve('bin/hashish');
const read = name => JSON.parse(readFileSync(name, 'utf8'));
const secrets = /fixture-token|fixture-device|fixture-subject/;

test('signed-in workflow, scoped MCP access, trace, revocation and logout', {
  timeout: 60000, skip: process.platform !== 'linux',
}, async t => {
  const home = mkdtempSync(join(tmpdir(), 'hashstack-login-'));
  const root = join(home, 'dispatch');
  const cert = join(home, 'cert.pem');
  const key = join(home, 'key.pem');
  let issuer;
  let revoked = false;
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
        if (revoked || req.headers.authorization !== 'Bearer fixture-token') {
          return reply({ error: 'fixture-token' }, 401);
        }
        return reply({ sub: 'fixture-subject', iss: issuer });
      }
      if (req.headers.authorization) return reply({}, 400);
      if (req.method === 'GET' && req.url === '/.well-known/openid-configuration') {
        return reply({ issuer, device_authorization_endpoint: issuer + '/device',
          token_endpoint: issuer + '/token', userinfo_endpoint: issuer + '/user' });
      }
      if (req.method !== 'POST') return reply({}, 400);
      let body = '';
      for await (const chunk of req) body += chunk;
      const params = new URLSearchParams(body);
      if (params.get('client_id') !== 'test+client') return reply({}, 400);
      if (req.url === '/device' && params.get('scope') === 'openid') {
        return reply({ verification_uri: issuer + '/verify', user_code: 'EXAMPLE',
          device_code: 'fixture-device+1', expires_in: 60, interval: 1 });
      }
      if (req.url === '/token' && params.get('device_code') === 'fixture-device+1'
          && params.get('grant_type') === 'urn:ietf:params:oauth:grant-type:device_code') {
        return reply({ token_type: 'Bearer', access_token: 'fixture-token', expires_in: 300 });
      }
      reply({}, 400);
    });
  t.after(() => {
    provider.close();
    rmSync(home, { recursive: true, force: true });
  });
  provider.listen(0, '127.0.0.1');
  await once(provider, 'listening');
  issuer = 'https://127.0.0.1:' + provider.address().port;
  const env = { HOME: home, PATH: process.env.PATH, CURL_CA_BUNDLE: cert,
    HASHSTACK_ISSUER: issuer, HASHSTACK_CLIENT_ID: 'test+client', HASHSTACK_AGENT: 'orchestrator' };
  cpSync('examples/dispatch', root, { recursive: true, filter: p => basename(p) !== '.hashstack' });
  async function command(...args) {
    const { stdout, stderr } = await run(cli, [...args, '--root', root], { env, timeout: 15000 });
    assert.doesNotMatch(stdout + stderr, secrets);
    return JSON.parse(stdout);
  }
  const { user } = await command('login');
  assert.match(user, /^sha256:[0-9a-f]{64}$/);
  assert.deepEqual(await command('whoami'), { user });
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
    const log = await command('activity', '--trace', result.traceId);
    assert.equal(log.summary.traces, 1);
    assert.ok(log.events.every(e => e.user === user && e.trace === result.traceId));
    assert.ok(log.events.some(e => e.action === 'rule.cisa.recorded-steps' && e.agent === 'guard'));
    assert.deepEqual(log.events.filter(e => e.node && e.outcome === 'success' && !e.action.startsWith('rule.'))
      .map(e => e.node).reverse(), policy.workflows.inspect.nodes.map(n => n.id));
    revoked = true;
    assert.equal((await call('tools/list')).error.code, -32001);
  } finally {
    child.stdin.end();
    await finished;
  }
  const denied = e => e.code === 1 && /Sign in/.test(e.stderr) && !secrets.test(e.stdout + e.stderr);
  await assert.rejects(command('whoami'), denied);
  assert.deepEqual(await command('logout'), { signedOut: true });
  revoked = false;
  await assert.rejects(command('whoami'), denied);
  assert.doesNotMatch(readFileSync(join(root, '.hashstack/audit.sqlite'), 'latin1'), secrets);
});
