import assert from 'node:assert/strict';
import { execFile, spawn } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { promisify } from 'node:util';
import { inflateRawSync } from 'node:zlib';
import { randomUUID } from 'node:crypto';
import { once } from 'node:events';
import { createInterface } from 'node:readline';

const type = 'hashish.vroom.watch';
const fingerprint = '8bb526bc07a20964';
const hold = (params, token = 1) => ['H',token,type,1,fingerprint,[0,params],['hashish',{}]];
const bound = (page, token = 1) => ['b',[[token,[],[[0,[0,page]]]]]];
const state = (page, token = 1) => ['s',[[token,[[0,[0,[['r',page]]]]]]]];

// Independent protocol-5 binary probes. All request lengths fit one byte.
// The response's part prefix can be a padded varint, including on a long page.
function binaryHold(since) {
  const json = Buffer.from(JSON.stringify({since}));
  return Buffer.from([1,1,type.length,...Buffer.from(type),1,...Buffer.from(fingerprint,'hex'),
    json.length*2,...json,7,...Buffer.from('hashish'),2,123,125,0]);
}

function binaryPage(bytes, snapshot, compressed = false) {
  const header = snapshot ? [5,1,1,0,1,0] : [6,1,1,1,0];
  assert.deepEqual(bytes.subarray(0,header.length), Buffer.from(header));
  let offset = header.length, length = 0;
  for (let i = 0; ; i++) {
    assert.ok(i < 5 && offset < bytes.length);
    const byte = bytes[offset++];
    length += (byte & 127) * 128 ** i;
    if (byte < 128) break;
  }
  assert.equal(length, 2 * (bytes.length - offset - 1) + Number(compressed));
  assert.equal(bytes.at(-1), 0); // No failed, retired or fresh members.
  const part = bytes.subarray(offset,-1);
  const data = compressed ? inflateRawSync(part, {maxOutputLength:4194304}) : part;
  return JSON.parse(data.toString());
}

async function session({cli, root, env, id, secrets}, codec, run, denied = false) {
  const text = codec.startsWith('text');
  const child = spawn(cli, ['vroom','link',id,codec,'--root',root], {env, timeout:15000});
  const closed = once(child,'close');
  let diagnostics = '', writeError;
  child.stderr.setEncoding('utf8').on('data', chunk => { diagnostics += chunk; });
  child.stdin.on('error', error => { writeError = error; });
  const lines = createInterface({input:child.stdout, crlfDelay:Infinity})[Symbol.asyncIterator]();
  const line = value => child.stdin.write(value + '\n');
  const send = value => line((Buffer.isBuffer(value) ? value : Buffer.from(JSON.stringify(value))).toString('base64'));
  async function next() {
    const {done, value} = await lines.next();
    assert.ok(!done, 'Vroom link closed before the expected frame');
    const data = Buffer.from(value,'base64');
    assert.ok(data.length && data.toString('base64') === value, 'Expected one canonical base64 frame');
    assert.ok(!secrets.test(data.toString()), 'A link frame exposed authentication data');
    return text ? JSON.parse(data.toString()) : data;
  }
  try {
    const hello = await next();
    const uuid = randomUUID();
    if (text) {
      assert.match(hello[2], /^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/);
      assert.deepEqual(hello, ['h',5,hello[2],1]);
      send(['h',5,uuid,1]);
    } else {
      assert.equal(hello.length, 19);
      assert.deepEqual([hello[0],hello[1],hello.at(-1)], [0,5,1]);
      send(Buffer.from([0,5,...Buffer.from(uuid.replaceAll('-',''),'hex'),1]));
    }
    await run({next,send,line,eof:() => child.stdin.end()});
    // Release and refusal must terminate even while stdin is still open.
    assert.ok((await lines.next()).done, 'Vroom link emitted an unrequested frame');
    const [status, signal] = await closed;
    assert.equal(signal, null);
    assert.ifError(writeError);
    if (denied) {
      assert.notEqual(status, 0);
      assert.ok(diagnostics.trim().length > 0 && diagnostics.length <= 1024);
    } else {
      assert.equal(status, 0);
    }
  } finally {
    child.kill();
    await closed;
    assert.ok(!secrets.test(diagnostics) && !diagnostics.includes(id) &&
      !diagnostics.includes('watch-probe') && !diagnostics.includes(root),
      'Vroom link diagnostics included private data');
  }
}

// Called only after the other signed-in tests have finished counting rooms.
// Compare every field to the durable watch, including the local revision cursor.
export async function exerciseVroomLink(cli, root, env, mapper, curator, otherId, secrets, revoke) {
  const id = randomUUID();
  const options = {cli, root, env, id, secrets};
  await mapper.post('vroom.write', {action:'create', id, revision:0,
    title:'Delivery watch-probe', requestId:randomUUID()});
  let revision = 1;
  async function append() {
    const expected = revision + 1;
    const result = await curator.post('vroom.write', {action:'message', id, revision,
      message:'Dispatch watch-probe ' + expected + ' Check the current delivery schedule.'.repeat(40), requestId:randomUUID()});
    assert.equal(result.revision, expected);
    revision = expected;
  }
  async function page(since) {
    const {entries} = await mapper.post('vroom.read', {id,since});
    const count = Math.min(revision - since,16);
    assert.equal(entries.length, revision - since);
    return {id, product:'dispatch', since, entries:entries.slice(0,count), revision:since+count};
  }
  while (revision < 17) await append();
  const first = await page(0);
  await session(options, 'text', async ({send,next}) => {
    send(hold({since:0}));
    assert.deepEqual(await next(), bound(first));
    // Leave one page outstanding with both a backlog and a new peer commit.
    // A pong fences prior output without a timing-dependent sleep.
    await append();
    send(['p']);
    assert.deepEqual(await next(), ['P']);
    send(['a']);
    assert.deepEqual(await next(), state(await page(first.revision)));
    send(['R',1]);
  });

  // Opt-in compression must preserve every entry and remain readable by an
  // independent, bounded inflater. Small pages still travel as ordinary JSON.
  await session(options, 'text+deflate', async ({send,next}) => {
    send(hold({since:0}));
    const frame = await next();
    const part = frame[1][0][2][0][1];
    assert.equal(part[0], 1);
    const opened = JSON.parse(inflateRawSync(Buffer.from(part[1], 'base64'), {maxOutputLength:4194304}));
    assert.deepEqual(opened, first);
    send(['a']);
    assert.deepEqual(await next(), state(await page(first.revision)));
    send(['R',1]);
  });
  await session(options, 'binary+deflate', async ({send,next}) => {
    send(binaryHold(0));
    assert.deepEqual(binaryPage(await next(), true, true), first);
    send(Buffer.from([2,1]));
  });
  const example = fileURLToPath(new URL('../../examples/vroom/follow.mjs', import.meta.url));
  const {stdout,stderr} = await promisify(execFile)(process.execPath, [
    example, id, '0', '--once', '--cli', cli, '--root', root,
  ], {env, timeout:15000});
  assert.equal(stderr, '');
  assert.deepEqual(JSON.parse(stdout), {id, since:0, revision:16, count:16});

  // Reconnect from the last acknowledged cursor with a different codec.
  await session(options, 'binary', async ({send,next}) => {
    send(binaryHold(first.revision));
    const resumed = binaryPage(await next(), true);
    assert.deepEqual(resumed, await page(first.revision));
    await append();
    send(Buffer.from([15]));
    assert.deepEqual(await next(), Buffer.from([16]));
    send(Buffer.from([13]));
    assert.deepEqual(binaryPage(await next(), false), [['r',await page(resumed.revision)]]);
    send(Buffer.from([2,1]));
  });

  await session(options, 'text', async ({send,next,eof}) => {
    const cursor = revision;
    const token = Number.MAX_SAFE_INTEGER;
    send(hold({since:cursor}, token));
    assert.deepEqual(await next(), bound(await page(cursor), token));
    send(['a']);
    send(['p']);
    assert.deepEqual(await next(), ['P']);
    // At the live edge, a new peer commit must arrive without another ack.
    await append();
    assert.deepEqual(await next(), state(await page(cursor), token));
    eof();
  });
  for (const params of [{since:0,product:'watch-probe'}, {since:0,id:otherId}]) {
    await session(options, 'text', async ({send}) => send(hold(params)), true);
  }
  await session(options, 'text', async ({line}) => line('!watch-probe!'), true);
  await session(options, 'text', async ({send}) => send(['c',0,1,0]), true);
  await session(options, 'binary', async ({send}) => send(Buffer.from([1,1,0x80])), true);

  const metrics = await mapper.post('vroom.stats');
  assert.ok(metrics.operations.some(op => op.action === 'vroom.link' && op.success >= 9));
  assert.ok(!(await curator.post('vroom.stats')).operations.some(op => op.action === 'vroom.link'));
  assert.ok(!JSON.stringify(metrics).includes(id) && !JSON.stringify(metrics).includes('watch-probe'));

  // Reuse the policy change that the map suite also verifies. An authorized
  // initial page must never be a grant to fetch later pages after revocation.
  await session(options, 'text', async ({send,next}) => {
    send(hold({since:0}));
    assert.deepEqual(await next(), bound(first));
    revoke();
    send(['a']);
  }, true);
}
