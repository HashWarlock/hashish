import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';

const example = fileURLToPath(new URL('../../examples/vroom/follow.mjs', import.meta.url));
const id = '00000000-0000-7000-8000-000000000001';

// --cli points to Node. Its first argument "vroom" runs this local script
// in a fresh directory. No shell, credentials or actual account required.
const mock = String.raw`
const assert = require('node:assert/strict');
const lines = require('node:readline').createInterface({ input: process.stdin })[Symbol.asyncIterator]();
const send = frame => process.stdout.write(Buffer.from(JSON.stringify(frame)).toString('base64') + '\r\n');
const next = async () => JSON.parse(Buffer.from((await lines.next()).value, 'base64'));
const scenario = process.env.SCENARIO;
const id = '00000000-0000-7000-8000-000000000001';
(async () => {
  console.error('Private diagnostics');
  assert.deepEqual(process.argv.slice(2), ['link', id, 'text', '--root=root here', '--policy=other.json']);
  send(['h', 5, id, 1]);
  const hello = await next();
  assert.deepEqual(hello, ['h', 5, hello[2], 1]);
  const since = scenario === 'stream' ? 0 : 5;
  assert.deepEqual(await next(), ['H', 1, 'hashish.vroom.watch', 1, '8bb526bc07a20964',
    [0, { since }], ['hashish', {}]]);
  send(['p']);
  assert.deepEqual(await next(), ['P']);
  const entry = revision => ({ revision, message: 'Private message', user: 'Private user' });
  const page = { id, product: 'dispatch', since, revision: since+1, entries: [entry(since+1)] };
  if (scenario === 'empty') Object.assign(page, { revision: since, entries: [] });
  if (scenario === 'mismatch') page.id = '00000000-0000-7000-8000-000000000002';
  if (scenario === 'gap') page.entries[0].revision += 1;
  if (scenario === 'corrupt') return process.stdout.write('Private bad wire\n');
  send(['b', [[1, [], [[0, [0, page]]]]]]);
  if (scenario === 'stream') {
    assert.deepEqual(await next(), ['a']);
    const update = { ...page, since: 1, revision: 3, entries: [entry(2), entry(3)] };
    send(['s', [[1, [[0, [0, [['r', update]]]]]]]]);
    assert.deepEqual(await next(), ['a']);
    // A stale cursor must not generate a third line or receive an ack.
    send(['s', [[1, [[0, [0, [['r', update]]]]]]]]);
    return;
  }
  // SIGINT may preempt the callback that acknowledges the last write.
  let final = await next();
  if (scenario === 'interrupt' && final[0] === 'a') final = await next();
  assert.deepEqual(final, ['R', 1]);
  process.exit(0);
})().catch(() => process.exit(2));
`;

async function run(t, scenario, args, interrupt = false) {
  const cwd = mkdtempSync(join(tmpdir(), 'follow-'));
  t.after(() => rmSync(cwd, { recursive: true, force: true }));
  writeFileSync(join(cwd, 'vroom'), mock);
  const child = spawn(process.execPath, [example, id, ...args, '--cli', process.execPath,
    '--root', 'root here', '--policy', 'other.json'], {
    cwd, env: { ...process.env, SCENARIO: scenario }, timeout: 10_000, killSignal: 'SIGKILL',
  });
  let stdout = '', stderr = '';
  child.stdout.setEncoding('utf8').on('data', data => {
    stdout += data;
    if (interrupt && stdout.endsWith('\n')) child.kill('SIGINT');
  });
  child.stderr.setEncoding('utf8').on('data', data => { stderr += data; });
  const [code, signal] = await once(child, 'close');
  assert.equal(signal, null);
  assert.equal(stderr, '');
  return { code, stdout };
}

const summary = (since, revision) => JSON.stringify({ id, since, revision, count: revision-since }) + '\n';

test('follow --once releases the binding after one summary, including at the live edge', async t => {
  assert.deepEqual(await run(t, 'once', ['5', '--once']), { code: 0, stdout: summary(5, 6) });
  assert.deepEqual(await run(t, 'empty', ['--since', '5', '--once']), { code: 0, stdout: summary(5, 5) });
});

test('follow acknowledges complete pages and refuses a repeated state', async t => {
  assert.deepEqual(await run(t, 'stream', []), { code: 1, stdout: summary(0, 1) + summary(1, 3) });
});

test('follow rejects an invalid binding, wire frame or cursor without diagnostic output', async t => {
  for (const scenario of ['mismatch', 'gap', 'corrupt']) {
    assert.deepEqual(await run(t, scenario, ['5', '--once']), { code: 1, stdout: '' });
  }
  assert.deepEqual(await run(t, 'once', ['5', '--since', '5', '--once']), { code: 1, stdout: '' });
});

// ChildProcess.kill forcibly terminates instead of delivering SIGINT on Windows.
test('follow releases on interruption', { skip: process.platform === 'win32' }, async t => {
  assert.deepEqual(await run(t, 'interrupt', ['5'], true), { code: 0, stdout: summary(5, 6) });
});
