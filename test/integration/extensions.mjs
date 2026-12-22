import assert from 'node:assert/strict';
import { execFile, execFileSync, spawn } from 'node:child_process';
import { once } from 'node:events';
import { appendFileSync, readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { createInterface } from 'node:readline';
import { promisify } from 'node:util';

const run = promisify(execFile);
const examples = 'examples/extensions';
const read = path => JSON.parse(readFileSync(path, 'utf8'));

// Use the loopback issuer and signed-in HOME from the surrounding test.
// Only the disposable fixture gets an automatic test pin.
export async function exerciseExtensions(cli, home, session, user) {
  const install = join(home, 'extension workers');
  const root = join(home, 'triage');
  const setup = { ...process.env, HASHISH_EXTENSIONS_DIR: install };
  const env = { ...session, HASHISH_EXTENSIONS_DIR: install };
  execFileSync(process.execPath, [examples + '/build.mjs'], { env: setup });
  execFileSync(process.execPath, [examples + '/prepare.mjs', root], { env: setup });
  const file = join(root, 'harness.json');
  const policy = read(file);
  assert.deepEqual(policy.principals, {});
  const write = () => writeFileSync(file, JSON.stringify(policy));
  const command = async (...args) => {
    const result = await run(cli, [...args, '--root', root], { env, timeout: 15000 });
    return JSON.parse(result.stdout);
  };
  const direct = name => command('run', examples + '/custom-skill/' + name + '.json');
  const triage = name => command('run', examples + '/custom-workflow-node/' + name + '.json');
  const approve = async () => {
    write();
    const review = await command('review');
    assert.equal(review.inactiveRules.length, 0);
    env.HASHSTACK_POLICY_SHA256 = review.approvalDigest;
  };
  // A manifest's declared outputs participate in graph compilation.
  policy.extensions['ext.score'].output.urgent = 'string';
  write();
  await assert.rejects(command('review'), /incompatible workflow/);
  policy.extensions['ext.score'].output.urgent = 'boolean';
  await approve();
  await assert.rejects(direct('score'), /not assigned/);
  policy.principals[user] = { agents: ['orchestrator'], workflowOnly: true, audit: false };
  await approve();
  await assert.rejects(direct('score'), /only run approved workflows/);
  const result = await triage('run');
  assert.deepEqual(result.output, { queue: 'expedite', approved: true });
  const trace = await command('activity', '--trace', result.traceId, '--limit', '500');
  assert.ok(trace.events.some(e => e.node === 'route' && e.agent === 'dispatcher'
    && e.action === 'extension.ext.routing' && e.outcome === 'success'));
  const metrics = await command('telemetry', '--trace', result.traceId);
  assert.equal(metrics.categories.find(c => c.category === 'extension').success, 2);
  assert.ok(!JSON.stringify(metrics).includes('ext.routing'));
  await assert.rejects(triage('denied'), asyncError => {
    assert.match(asyncError.stderr, /triage.urgent-only denied/);
    assert.equal(asyncError.stdout, '');
    return true;
  });
  const denied = (await command('activity', '--limit', '500')).events
    .find(e => e.action === 'rule.triage.urgent-only' && e.outcome === 'denied');
  assert.ok(denied);
  const stopped = await command('activity', '--trace', denied.trace);
  assert.ok(!stopped.events.some(e => e.node === 'route'));

  policy.principals[user] = { agents: ['observer', 'dispatcher'], audit: false };
  await approve();
  env.HASHSTACK_AGENT = 'observer';
  await assert.rejects(direct('score'), /not granted/);
  const feed = await direct('feed');
  assert.equal(feed.backend, 'ext.feed');
  assert.equal(feed.recordCount, 1);
  assert.equal(feed.updates[0].observed, 'retired-owner');
  const summary = await direct('summary');
  assert.match(summary.text, /^completed=[1-9]\d* denied=[1-9]\d*$/);
  env.HASHSTACK_AGENT = 'dispatcher';
  assert.deepEqual(await direct('route'), { queue: 'standard' });

  const child = spawn(cli, ['harness-mcp', '--root', root], { env, timeout: 30000 });
  const finished = once(child, 'close');
  const lines = createInterface({ input: child.stdout })[Symbol.asyncIterator]();
  let id = 0;
  async function call(method, params) {
    child.stdin.write(JSON.stringify({ jsonrpc: '2.0', id: ++id, method, params }) + '\n');
    const message = JSON.parse((await lines.next()).value);
    assert.equal(message.id, id);
    return message;
  }
  try {
    assert.ok((await call('initialize', { protocolVersion: '2025-11-25' })).result);
    child.stdin.write('{"jsonrpc":"2.0","method":"notifications/initialized"}\n');
    const tools = (await call('tools/list', {})).result.tools;
    assert.deepEqual(tools.map(tool => tool.name), ['route', 'score']);
    assert.equal(tools[1].inputSchema.properties.priority.type, 'integer');
    const score = args => call('tools/call', { name: 'score', arguments: args });
    assert.equal((await score({ priority: 4, path: '/bin/false' })).result.isError, true);
    assert.equal((await score({ priority: '4' })).result.isError, true);
    assert.deepEqual(JSON.parse((await score({ priority: 4 })).result.content[0].text), { urgent: true });
    assert.equal((await score({ priority: 6 })).result.isError, true);
    // Changing a file cannot switch a live MCP session to another implementation.
    appendFileSync(join(install, 'ext.score'), 'drift');
    assert.equal((await score({ priority: 5 })).result.isError, true);
    policy.extensions['ext.summary'].digest = policy.extensions['ext.feed'].digest;
    write();
    assert.notEqual((await command('review')).approvalDigest, env.HASHSTACK_POLICY_SHA256);
    assert.ok((await call('tools/list', {})).error);
  } finally {
    child.stdin.end();
    await finished;
  }
}
