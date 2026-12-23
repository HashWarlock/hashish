import assert from 'node:assert/strict';
import { createHash, randomUUID } from 'node:crypto';
import { readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';

// Independently check that both review windows bind all returned fields,
// including the archived prefix, the budget and the previous summary.
function assertPlanHash({ hash, ...plan }) {
  const canonical = JSON.stringify(plan, (_, v) => {
    if (!v || typeof v !== 'object' || Array.isArray(v)) return v;
    return Object.fromEntries(Object.keys(v).sort().map(k => [k, v[k]]));
  });
  assert.equal(hash, 'sha256:' + createHash('sha256').update(canonical).digest('hex'));
}

// Run after the shared room and plugin checks. A dedicated room keeps the
// existing reset, review and terminal fixtures at their original revisions.
export async function exerciseVroomSummary({ root, command, first, peer, mapper, curator, pin }) {
  const { id } = await command(first, 'vroom', 'create', 'Loading bay allocation');
  const write = (action, revision, fields = {}) =>
    ({ id, requestId: randomUUID(), action, revision, ...fields });
  const plan = (revision, keepRecentTokens = 1) => ({ id, revision, keepRecentTokens });
  const compact = ({ revision, hash, keepRecentTokens }, message) =>
    write('compact', revision, { message, hash, keepRecentTokens });
  const entries = async (room, revision) => (await curator.post('vroom.read',
    { id: room, entries: { limit: 10, atRevision: revision } })).items;
  const messages = ['Two vans arrive at noon.', 'Bay seven is available.', 'Notify the dock lead.'];
  const originals = [];
  for (const [index, message] of messages.entries()) {
    const receipt = await mapper.post('vroom.write', write('message', index + 1, { message }));
    originals.push({ id: index + 1, sourceId: id, revision: receipt.revision, role: 'user', message });
  }
  assert.deepEqual(await entries(id, 4), originals);
  const before = await mapper.post('vroom.stats');
  const preview = await command(first, 'vroom', 'plan-summary', id, '4', '1');
  assert.deepEqual(await curator.post('vroom.context', plan(4)), preview);
  assert.equal(preview.product, 'dispatch');
  assert.equal(preview.id, id);
  assert.equal(preview.revision, 4);
  assert.equal(preview.keepRecentTokens, 1);
  assert.equal(preview.total, 3);
  assert.equal(preview.previousSummary, '');
  assert.equal(preview.previousThrough, 0);
  assert.equal(preview.through, 2);
  assert.deepEqual(preview.entries, originals.slice(0, 2));
  assertPlanHash(preview);
  assert.equal(preview.estimatedTokens, messages.reduce((n, m) => n + Math.ceil(m.length / 3.5), 0));
  assert.equal(preview.retainedTokens, Math.ceil(messages[2].length / 3.5));

  const message = 'Reserve bay seven for both noon arrivals.';
  const save = compact(preview, message);
  const path = join(root, 'summary.json');
  writeFileSync(path, JSON.stringify(save));
  const reader = { ...first, HASHSTACK_AGENT: 'room_reader' };
  assert.equal((await command(reader, 'vroom', 'show', id)).revision, 4);
  const denied = e => e.code === 1 && !e.stdout && !messages.concat(message).some(m => e.stderr.includes(m));
  await assert.rejects(command(reader, 'vroom', 'plan-summary', id, '4', '1'), denied);
  await assert.rejects(command(reader, 'vroom', 'write', path), denied);
  for (const [tool, args] of [['vroom.context', plan(4)], ['vroom.write', save]]) {
    const rejected = await mapper.post(tool, args, 403, { 'x-hashish-map': '' });
    assert.ok(!messages.concat(message).some(m => JSON.stringify(rejected).includes(m)));
  }

  // A writer cannot apply another reviewer's plan through the browser
  // while their own context plugin is off. Other sessions stay independent.
  const preference = (revision, on) => curator.post('plugins.save', { revision, plugins: ['pi.context'], on });
  const off = await preference((await curator.post('plugins.read')).revision, false);
  assert.ok(off.applied);
  try {
    await curator.post('vroom.context', plan(4), 403);
    await curator.post('vroom.write', { ...save, requestId: randomUUID() }, 403);
    assert.deepEqual(await mapper.post('vroom.context', plan(4)), preview);
  } finally {
    assert.ok((await preference(off.revision, true)).applied);
  }

  const noCut = await mapper.post('vroom.context', plan(4, 20000));
  assert.equal(noCut.through, noCut.previousThrough);
  assert.deepEqual(noCut.entries, []);
  await mapper.post('vroom.write', compact(noCut, message), 403);
  for (const value of [0, 20001, 1.5, '1']) {
    await mapper.post('vroom.context', plan(4, value), 403);
  }
  await mapper.post('vroom.context', { ...plan(4), budgetBytes: 8192 }, 403);
  const credential = 'password=example-credential';
  const forgedHash = 'sha256:' + '0'.repeat(64);
  for (const change of [{ hash: forgedHash }, { keepRecentTokens: 2 }, { through: 1 },
    { message: '   ' }, { message: credential }, { message: 'é'.repeat(512) + 'x' }]) {
    const rejection = await mapper.post('vroom.write', { ...save, requestId: randomUUID(), ...change }, 403);
    assert.ok(!JSON.stringify(rejection).includes(credential));
  }
  assert.deepEqual((await mapper.post('vroom.stats')).storage, before.storage);

  const ack = await mapper.post('vroom.write', save);
  assert.equal(ack.revision, 5);
  assert.deepEqual(await command(first, 'vroom', 'write', path), ack);
  await curator.post('vroom.write', save, 403);
  await mapper.post('vroom.write', { ...save, message: 'Altered replay' }, 403);
  await mapper.post('vroom.write', { ...save, requestId: randomUUID() }, 403);
  await mapper.post('vroom.context', plan(4), 403);
  const context = await command(peer, 'vroom', 'context', id, '5');
  assert.deepEqual(await mapper.post('vroom.context', { id, revision: 5 }), context);
  assert.deepEqual(context.contextSummary, { message, through: 2, trust: 'untrusted', sourceId: id, revision: 5 });
  assert.deepEqual(context.entries.map(e => [e.message, e.revision, e.trust]), [[messages[2], 4, 'untrusted']]);
  for (const text of messages.slice(0, 2)) assert.ok(!JSON.stringify(context).includes(text));
  assert.deepEqual(await entries(id, 5), originals);
  const unchanged = await mapper.post('vroom.context', plan(5));
  assert.equal(unchanged.previousThrough, 2);
  assert.equal(unchanged.through, 2);
  assert.deepEqual(unchanged.entries, []);
  await mapper.post('vroom.write', compact(unchanged, 'Replace without progress'), 403);

  // A subsequent review receives the prior summary and just the newly
  // eligible prefix. The ordinal of the new message skips the compact event.
  const latest = 'The shift starts at eleven.';
  await curator.post('vroom.write', write('message', 5, { message: latest }));
  originals.push({ id: 4, sourceId: id, revision: 6, role: 'user', message: latest });
  const next = await mapper.post('vroom.context', plan(6));
  assertPlanHash(next);
  assert.equal(next.previousSummary, message);
  assert.equal(next.previousThrough, 2);
  assert.equal(next.through, 3);
  assert.equal(next.total, 4);
  assert.deepEqual(next.entries, [originals[2]]);
  const replacement = 'The dock lead will reserve bay seven for both vans.';
  await mapper.post('vroom.write', { ...compact(next, replacement), hash: preview.hash }, 403);
  writeFileSync(path, JSON.stringify(compact(next, replacement)));
  assert.equal((await command(first, 'vroom', 'write', path)).revision, 7);
  assert.deepEqual(await mapper.post('vroom.write', save), ack);
  const current = await curator.post('vroom.context', { id, revision: 7 });
  assert.deepEqual(current.contextSummary, { message: replacement, through: 3, trust: 'untrusted', sourceId: id, revision: 7 });
  assert.deepEqual(current.entries.map(e => e.message), [latest]);
  assert.ok(!JSON.stringify(current).includes(message));
  assert.deepEqual(await entries(id, 7), originals);
  const events = (await mapper.post('vroom.read', { id, since: 4 })).entries;
  assert.deepEqual(events.map(e => e.action), ['compact', 'message', 'compact']);
  assert.deepEqual((await mapper.post('vroom.read', { id })).tasks, []);

  // Fork the older summary after a replacement, then reset the parent.
  const child = randomUUID();
  await curator.post('vroom.write', write('fork', 0,
    { id: child, sourceId: id, sourceRevision: 5, title: 'Earlier loading plan' }));
  await mapper.post('vroom.write', write('reset', 7));
  const reset = await mapper.post('vroom.context', { id, revision: 8 });
  assert.equal(reset.contextSummary, undefined);
  assert.deepEqual(reset.entries, []);
  assert.deepEqual(await entries(id, 7), originals);
  const history = await curator.post('vroom.read', { id, query: 'two vans' });
  assert.deepEqual(history.hits.map(hit => hit.revision), [2]);
  const inherited = await mapper.post('vroom.context', { id: child, revision: 1 });
  assert.deepEqual(inherited.contextSummary, context.contextSummary);
  assert.deepEqual(inherited.entries.map(e => [e.message, e.sourceId]), [[messages[2], id]]);
  assert.deepEqual(await entries(child, 1), originals.slice(0, 3));

  const task = await mapper.post('vroom.write', write('submit', 1, { id: child, ...pin }));
  const pending = await command(first,'vroom','tasks',child);
  assert.deepEqual(pending, { product: preview.product, id: child, revision: task.revision,
    nodes: [{id: task.taskId,kind:'check',status:'pending',attempt:0}],edges:[] });
  assert.deepEqual(await curator.post('vroom.read',{id:child,taskGraph:true}),pending);
  await mapper.post('vroom.read',{id:child,taskGraph:true,since:1},403);
  await mapper.post('vroom.read',{id:child,taskGraph:false},403);
  await mapper.post('vroom.context', { ...plan(task.revision), id: child }, 403);
  const abort = await mapper.post('vroom.write', write('abort', task.revision, { id: child, taskId: task.taskId }));
  assert.deepEqual((await command(first,'vroom','tasks',child)).nodes,[]);
  const archived = await mapper.post('vroom.write', write('archive', abort.revision, { id: child }));
  await mapper.post('vroom.context', { ...plan(archived.revision), id: child }, 403);
  const after = await mapper.post('vroom.stats');
  assert.deepEqual(after.usage, before.usage);
  for (const action of ['vroom.compact', 'vroom.plan_summary']) {
    const measured = after.operations.find(op => op.action === action);
    assert.ok(measured?.success >= 2 && measured.failure >= 1, action);
  }
  const audit = readFileSync(join(root, '.hashstack/audit.sqlite'), 'latin1');
  for (const text of [message, replacement, credential]) {
    assert.ok(!JSON.stringify(after).includes(text));
    assert.ok(!audit.includes(text));
  }
}
