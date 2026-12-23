// node examples/vroom/follow.mjs <room-id> [since] [--once] [--root <dir>] [--policy <file>] [--cli <path>]
// Use an existing signed-in Hashish session. Each output line describes one
// page. Pass its revision as the next since value to resume. Ctrl+C releases.
import { spawn } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { parseArgs } from 'node:util';

const uuid = /^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/;
const tuple = (value, size) => Array.isArray(value) && value.length === size;
const wire = frame => Buffer.from(JSON.stringify(frame)).toString('base64') + '\n';
const check = ok => { if (!ok) throw new Error(); };

// The local link carries one canonical base64 frame per line, up to 4 MiB decoded.
async function* frames(stream) {
  const utf8 = new TextDecoder('utf-8', { fatal: true });
  let pending = '';
  for await (const chunk of stream.setEncoding('latin1')) {
    const lines = (pending + chunk).split('\n');
    pending = lines.pop();
    check(pending.length <= 5_592_409);
    for (const line of lines) {
      const encoded = line.endsWith('\r') ? line.slice(0, -1) : line;
      const bytes = Buffer.from(encoded, 'base64');
      check(bytes.length <= 4_194_304 && bytes.toString('base64') === encoded);
      yield JSON.parse(utf8.decode(bytes));
    }
  }
  check(pending === '');
}

// One hold, one member. A binding supplies the page directly. Each subsequent
// state replaces the root of that member with the next page.
function readPage(frame, initial) {
  check(tuple(frame, 2) && frame[0] === (initial ? 'b' : 's') && tuple(frame[1], 1));
  const record = frame[1][0];
  check(tuple(record, initial ? 3 : 2) && record[0] === 1 && (!initial || tuple(record[1], 0)));
  const members = record.at(-1);
  check(tuple(members, 1) && tuple(members[0], 2) && members[0][0] === 0);
  const part = members[0][1];
  check(tuple(part, 2) && part[0] === 0);
  if (initial) return part[1];
  const ops = part[1];
  check(tuple(ops, 1) && tuple(ops[0], 2) && ops[0][0] === 'r');
  return ops[0][1];
}

async function follow() {
  const string = { type: 'string' };
  const { positionals, values, tokens } = parseArgs({
    allowPositionals: true, tokens: true,
    options: { cli: string, root: string, policy: string, since: string, once: { type: 'boolean' } },
  });
  const [id, after] = positionals;
  check(positionals.length <= 2 && uuid.test(id) && (after === undefined || values.since === undefined));
  check(tokens.filter(t => t.kind === 'option').length === Object.keys(values).length);
  const start = after ?? values.since ?? '0';
  check(/^\d{1,10}$/.test(start) && Number(start) <= 2_147_483_647);
  let since = Number(start);
  const args = ['vroom', 'link', id, 'text'];
  for (const flag of ['root', 'policy']) {
    if (values[flag] !== undefined) args.push('--' + flag + '=' + values[flag]);
  }
  const child = spawn(values.cli ?? 'hashish', args, { stdio: ['pipe', 'pipe', 'ignore'] });
  const closed = new Promise(resolve => {
    child.once('error', () => resolve(false));
    // A terminal interrupt can reach the whole foreground process group.
    child.once('close', (code, signal) => resolve(code === 0 || signal === 'SIGINT' || signal === 'SIGTERM'));
  });
  let held = false, stopping = false, product;
  const abort = () => child.kill('SIGKILL');
  let deadline = setTimeout(abort, 35_000);
  function release() {
    if (stopping) return;
    stopping = true;
    clearTimeout(deadline);
    deadline = setTimeout(abort, 3_000);
    child.stdin.end(held ? wire(['R', 1]) : undefined);
  }
  process.once('SIGINT', release);
  process.once('SIGTERM', release);
  child.stdin.on('error', abort);
  process.stdout.on('error', abort);
  try {
    for await (const frame of frames(child.stdout)) {
      if (stopping) continue;
      deadline.refresh();
      if (!held) {
        check(tuple(frame, 4) && frame[0] === 'h' && frame[1] === 5 && typeof frame[2] === 'string'
          && uuid.test(frame[2]) && frame[3] === 1);
        child.stdin.write(wire(['h', 5, randomUUID(), 1]));
        child.stdin.write(wire(['H', 1, 'hashish.vroom.watch', 1, '8bb526bc07a20964', [0, { since }], ['hashish', {}]]));
        held = true;
        continue;
      }
      if (tuple(frame, 1) && frame[0] === 'p') {
        child.stdin.write(wire(['P']));
        continue;
      }
      const initial = product === undefined;
      const page = readPage(frame, initial);
      check(page.id === id && page.since === since && Array.isArray(page.entries));
      check(typeof page.product === 'string' && page.product.length > 0 && (initial || page.product === product));
      product = page.product;
      const count = page.entries.length;
      const revision = since + count;
      check(count <= 16 && (count || (initial && since > 0)) && revision <= 2_147_483_647);
      check(page.revision === revision && page.entries.every((e, i) => e.revision === since + i + 1));
      // Acknowledge only after the summary has reached stdout.
      const line = JSON.stringify({ id, since, revision, count }) + '\n';
      await new Promise((resolve, reject) => process.stdout.write(line, err => err ? reject(err) : resolve()));
      since = revision;
      if (values.once) release();
      else if (!stopping) child.stdin.write(wire(['a']));
    }
    check(await closed && stopping);
  } finally {
    clearTimeout(deadline);
    if (child.exitCode === null && child.signalCode === null) abort();
    await closed;
  }
}

// The CLI may handle private room data. Never echo its diagnostics or frames.
try { await follow(); } catch { process.exitCode = 1; }
