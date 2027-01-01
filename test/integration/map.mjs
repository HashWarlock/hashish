import { translatedPages } from './translated-pages.mjs';
import { exercisePersonalPreferences } from './personal-preferences.mjs';
import { exerciseBudgets } from './budget-profiles.mjs';
import { isolatedKeyring } from './keyring.mjs';
import { modelFixture, exerciseGeneration, exerciseContextPressure } from './generation.mjs';
import { startArgumentRecovery } from './argument-recovery.mjs';
import { startPendingRecovery } from './deferred-recovery.mjs';
import { exerciseModelTools } from './model-tools.mjs';
import { exerciseRoleAccess } from './role-access.mjs';
import { exerciseRoomWorker } from './vroom-worker.mjs';
import { exerciseRoomSupervisor } from './vroom-supervisor.mjs';
import { exerciseRoomViews } from './vroom-views.mjs';
import { exerciseFileRestart, measureVroom } from './vroom-quality.mjs';
import { exerciseVroom } from './vroom.mjs';
import { exerciseTerminal, exerciseTerminalBrowser } from './terminal.mjs';
import { exerciseRadiusRoster } from './radius-roster.mjs';
import { exerciseWorkspaceBackup } from './workspace-backup.mjs';
import { exerciseBrowserPairing } from './browser-pairing.mjs';
import { exerciseVroomLink } from './vroom-link.mjs';
import assert from 'node:assert/strict';
import { exerciseRemote } from './vroom-remote.mjs';
import { randomUUID } from 'node:crypto';
import { execFile, spawn } from 'node:child_process';
import { once } from 'node:events';
import { basename, join } from 'node:path';
import { cpSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { createInterface } from 'node:readline';
import { promisify } from 'node:util';

const run = promisify(execFile);

// The two CLI processes have distinct OAuth sessions, agents, ports and map
// secrets. Only their reviewed product directory is shared.
export async function withMapUsers({ t, cli, home, session, user, secrets, watchIdentity, directory }, check) {
  const root = join(home, 'shared-map');
  cpSync('examples/dispatch', root, { recursive: true, filter: p => basename(p) !== '.hashstack' });
  const first = { ...session, HASHSTACK_AGENT: 'mapper' };
  const peer = { ...session, HOME: join(home, 'peer'), HASHSTACK_AGENT: 'curator',
    HASHSTACK_CLIENT_ID: 'peer+client' };
  mkdirSync(peer.HOME, { mode: 0o700 });
  Object.assign(peer, await isolatedKeyring(t, peer.HOME));
  async function command(env, ...args) {
    const { stdout, stderr } = await run(cli, [...args, '--root', root], { env, timeout: 15000 });
    assert.doesNotMatch(stdout + stderr, secrets);
    return JSON.parse(stdout);
  }
  const { user: reviewer } = await command(peer, 'login');
  assert.notEqual(reviewer, user);
  async function start(env, directory = root) {
    // A case may hold both sessions until an active policy is revoked.
    // Leave time for cleanup before the outer sign-in deadline.
    const lifetime = process.env.HASHISH_VROOM_BROWSER === '1' ? 540000 : 360000;
    const child = spawn(cli, [env === first ? 'vroom' : 'map', '--root', directory], { env, timeout: lifetime });
    const finished = once(child, 'close');
    const close = () => { child.kill(); return finished; };
    t.after(close);
    let diagnostics = '';
    child.stderr.setEncoding('utf8').on('data', text => { diagnostics += text; });
    const lines = createInterface({ input: child.stdout })[Symbol.asyncIterator]();
    const { value } = await lines.next();
    assert.doesNotMatch(diagnostics, secrets);
    assert.ok(value, diagnostics || 'No map session URL');
    assert.match(value, /^http:\/\/127\.0\.0\.1:\d+\/#[a-f0-9]{64}$/);
    const url = new URL(value);
    async function post(tool, args = {}, status = 200, headers = {}, product = 'dispatch') {
      const request = ['map.view','map.layout','preferences.read','preferences.save'].includes(tool) ? { tool, args } : { tool, product, args };
      const res = await fetch(url.origin + '/api', {
        method: 'POST', body: JSON.stringify(request), signal: AbortSignal.timeout(10000),
        headers: { 'content-type': 'application/json', origin: url.origin,
          'x-hashish-map': url.hash.slice(1), ...headers },
      }).catch(error => {
        assert.doesNotMatch(diagnostics, secrets);
        throw new Error(tool + ' request failed. ' + diagnostics, { cause: error });
      });
      const text = await res.text();
      assert.doesNotMatch(text, secrets);
      assert.ok(!text.includes(url.hash.slice(1)));
      const body = JSON.parse(text);
      assert.equal(res.status, status, body.error || tool);
      return body;
    }
    return { href: url.href, post, pid:child.pid, close };
  }

  await check({ t, cli, root, home, session, user, first, reviewer, peer, secrets, watchIdentity,
    directory, command, start });
}

async function recovery({ t, cli, home, session, user, peer, reviewer, secrets }) {
  const finishArguments = await startArgumentRecovery(t, { cli, home, session, user, secrets });
  const finishPendingRecovery = await startPendingRecovery(t, { cli, home, session, user, peer, reviewer, secrets });
  await finishPendingRecovery();
  await finishArguments();
}

async function permissions({ cli, home, first, peer, user, reviewer, secrets, start, directory, watchIdentity }) {
  await exerciseRoleAccess({ cli, home, first, peer, user, reviewer, secrets, start });
  await exerciseRadiusRoster({ cli, home, first, peer, user, reviewer, secrets, api: directory, startMap: start });
  await exerciseWorkspaceBackup({ cli, home, first, peer, user, reviewer, secrets, watchIdentity });
}

export const mapChecks = {
  ...(process.env.HASHISH_VROOM_BROWSER === '1' ? {
    'localized browser sessions': fixture => withProduct(fixture, translatedPages, false),
  } : {}),
  'recovery of interrupted tool calls and provider jobs': recovery,
  'model tools and replay': exerciseModelTools,
  'role access, directory and workspace backup': permissions,
  'lifecycle files after restart': fixture => withProduct(fixture, exerciseFileRestart, false),
  'product map, browser, terminal and links': fixture => withProduct(fixture, exerciseMap),
  'generation, usage and provider replay': fixture => withProduct(fixture, generation),
  'context pressure and budgets': fixture => withProduct(fixture, pressure),
  'room workers and remote clients': fixture => withProduct(fixture, workers),
};

async function withProduct(fixture, check, withModel = true) {
  const { t, home, root, user, first, peer, reviewer, command } = fixture;
  const policy = JSON.parse(readFileSync('examples/harness/dispatch.json', 'utf8'));
  const file = join(root, 'harness.json');
  policy.agents.room_reader = ['map_view','vroom_read'];
  policy.principals[user] = { agents: ['mapper','room_reader'], workflowOnly: false, audit: false };
  policy.principals[reviewer] = { agents: ['curator'], workflowOnly: false, audit: false };
  const model = withModel && await modelFixture(home, policy, first, true);
  if (model) t.after(() => model.close());
  writeFileSync(file, JSON.stringify(policy));
  const { approvalDigest } = await command(first, 'review');
  first.HASHSTACK_POLICY_SHA256 = peer.HASHSTACK_POLICY_SHA256 = approvalDigest;

  await check({ ...fixture, model, file, policy });
}

async function exerciseMap({ t, cli, home, root, user, first, peer, reviewer, secrets, command, start,
  file, policy }) {
  const mapper = await start(first);
  if (process.env.HASHISH_VROOM_BROWSER === '1') await exerciseBrowserPairing(mapper,user,root,
    async ()=>(await command(first,'activity','--limit','500')).events);
  const curator = await start(peer);
  await exercisePersonalPreferences(t,{root,home,first,user,mapper,curator,start,command});
  await mapper.post('map.view', {}, 403, { origin: new URL(curator.href).origin });
  await mapper.post('map.view', {}, 403, { 'x-hashish-map': new URL(curator.href).hash.slice(1) });
  const { products, index } = await mapper.post('map.view');
  assert.equal(products.length, 1);
  const [product] = products;
  assert.equal(product.id, 'dispatch');
  assert.equal(product.user, user);
  assert.equal(product.profile.portfolio, 'Operations');
  assert.equal(product.profile.supportTeam, 'Parcel Support');
  assert.ok(product.nodes.some(n => n.designRole === 'sad'));
  assert.deepEqual(product.nodes.find(n => n.id === 'trait:api').rules, ['api-contract']);
  assert.deepEqual(product.capabilities.agents.map(a => a.name), ['mapper']);
  assert.ok(product.permissions.includes('map.comment'));
  assert.ok(!product.permissions.includes('map.review'));
  assert.match(index.root, /^sha256:[a-f0-9]{64}$/);
  const example = (env, name) => command(env, 'run', 'examples/map/' + name + '.json');
  const placed = await example(first, 'move');
  assert.deepEqual(placed.positions, [{ id: 'dispatch', x: 120, y: -60, revision: 1 }]);
  assert.deepEqual((await curator.post('map.view')).layout, placed);
  const move = { action: 'move', id: product.id, x: -85, y: 211, revision: 1 };
  const layout = await mapper.post('map.layout', move);
  assert.deepEqual(layout, { editable: true, connections: [], positions: [{ id: product.id, x: -85, y: 211, revision: 2 }] });
  // Check the layout receipt before subsequent edits rotate the bounded activity window.
  const layoutEvents = (await command(first, 'activity', '--limit', '500')).events;
  assert.ok(layoutEvents.some(e => e.action === 'tool.map.layout' && e.outcome === 'success'
    && e.agent === 'mapper' && e.user === user));
  const peerView = await curator.post('map.view');
  assert.deepEqual(peerView.layout, layout);
  assert.equal(peerView.index.root, index.root);
  await mapper.post('map.layout', { action: 'connect', from: product.id, to: 'unknown', revision: 0 }, 403);
  const stale = await curator.post('map.layout', { ...move, x: 100 }, 409);
  assert.deepEqual(stale, { error: 'This map item changed. Refresh the map before editing it again.' });
  await curator.post('map.layout', { ...move, revision: undefined }, 403);
  await curator.post('map.layout', { ...move, x: 0.5 }, 403);
  assert.deepEqual((await mapper.post('map.view')).layout, layout);
  const { id: target, hash } = product.nodes.find(n => n.id === 'product:dispatch');
  const fork = await exerciseVroom(root, command, first, peer, mapper, curator, product, () => start(first));
  const message = 'Review dispatch grace periods before the next rollout.';
  const posted = await mapper.post('map.comment', { target, hash, message });
  assert.equal(posted.status, 'pending');
  const { id } = posted;
  const snapshot = (await curator.post('map.view')).products[0];
  assert.equal(snapshot.user, reviewer);
  assert.ok(snapshot.permissions.includes('map.review'));
  assert.equal(snapshot.comments[0].actor, 'mapper@' + user);
  assert.equal(snapshot.comments[0].message, message);
  const reply = await curator.post('map.comment', { target, hash, replyTo: id,
    message: 'Please confirm which regions this change affects.' });
  const query = { query: 'grace periods', kind: 'comment', depth: 0 };
  assert.deepEqual((await mapper.post('context.build', query)).evidence, []);
  await mapper.post('map.review', { id, verdict: 'accept' }, 403);
  await curator.post('map.review', { id: reply.id, verdict: 'accept' }, 403);
  assert.deepEqual(await curator.post('map.review', { id, verdict: 'accept' }),
    { id, status: 'accepted' });
  const refreshed = await mapper.post('map.view');
  const { comments } = refreshed.products[0];
  assert.equal(comments[0].reviewer, 'curator@' + reviewer);
  assert.equal(comments[1].replyTo, id);
  assert.equal(comments[1].status, 'pending');
  assert.equal(refreshed.index.root, index.root);
  assert.equal(refreshed.products[0].catalogDigest, product.catalogDigest);
  const { evidence } = await mapper.post('context.build', query);
  assert.deepEqual(evidence.map(n => n.id), ['comment:' + id]);
  assert.equal(evidence[0].trust, 'untrusted');
  assert.equal(evidence[0].data.trust, 'untrusted');
  assert.equal(evidence[0].data.message, message);

  // A classified case changes the decision index. Filtering preserves its root.
  await mapper.post('case.open', { id: 'rollout', stage: 'design', topic: 'dispatch',
    intent: 'review-timing', description: 'When should the grace period expire?', links: [target] });
  const prefix = 'v1/design/dispatch/review-timing';
  const active = (await curator.post('map.view', { prefix, status: 'open' })).index;
  assert.notEqual(active.root, index.root);
  assert.equal(active.items[0].fingerprint, prefix);
  assert.deepEqual(active.items[0].links, [target]);
  const hidden = (await mapper.post('map.view', { status: 'closed' })).index;
  assert.equal(hidden.root, active.root);
  assert.equal(hidden.matched, 0);
  const { events } = await command(peer, 'activity', '--limit', '500');
  assert.ok(events.some(e => e.action === 'tool.map.review' && e.outcome === 'success'
    && e.agent === 'curator' && e.user === reviewer));
  assert.ok(!readFileSync(join(root, '.hashstack/audit.sqlite'), 'latin1').includes(message));

  // Exercise the published CLI examples against the exact Dispatch node.
  await assert.rejects(example(first, 'move'), error => /This map item changed/.test(error.stderr));
  assert.deepEqual((await curator.post('map.view')).layout, layout);
  assert.equal((await example(first, 'view')).products[0].id, 'dispatch');
  const receipt = await example(first, 'comment');
  assert.deepEqual(await example(first, 'comment'), receipt);
  assert.deepEqual((await example(first, 'context')).evidence, []);
  assert.equal((await example(peer, 'review')).status, 'accepted');
  assert.equal((await example(first, 'context')).evidence[0].id, 'comment:' + receipt.id);
  assert.equal((await example(first, 'case')).status, 'open');
  assert.equal((await example(first, 'index')).index.items[0].id, 'handoff-22');
  assert.ok((await command(first, 'telemetry')).categories.some(c => c.category === 'map' && c.success));

  // A catalog correction leaves a stale thread visible but removes it from context.
  const catalog = join(root, 'product.json');
  const edited = JSON.parse(readFileSync(catalog, 'utf8'));
  edited.collaboration = {
    chats: [{ name: 'Delivery', provider: 'Slack', url: 'https://example.org/rooms/dispatch' }],
    designSpaces: [{ name: 'Journey', provider: 'Figma', url: 'https://example.org/design/dispatch' }],
  };
  edited.identity.description = 'Track parcels, including weekend handoffs.';
  writeFileSync(catalog, JSON.stringify(edited));
  await command(first, 'sync');
  const updated = (await mapper.post('map.view')).products[0];
  const branch = await mapper.post('vroom.context', {id:fork, revision:1});
  assert.deepEqual(branch.stale, ['product:dispatch']);
  assert.ok(!branch.evidence.some(e => e.id === 'product:dispatch'));
  assert.ok(updated.comments.every(c => c.stale));
  const chat = updated.nodes.find(n => n.id === 'chat:Delivery');
  assert.equal(chat.url, edited.collaboration.chats[0].url);
  assert.equal(updated.nodes.find(n => n.id === 'designSpace:Journey').provider, 'Figma');
  await mapper.post('map.comment', { target: chat.id, hash: chat.hash, message: 'Check the channel owner.' });
  const last = (await curator.post('map.view')).products[0].comments.at(-1);
  assert.equal(last.target, chat.id);
  assert.equal(last.stale, false);
  assert.deepEqual((await example(first, 'context')).evidence, []);
  await mapper.post('map.comment', { target, hash, message: 'This revision is obsolete.' }, 403);

  await measureVroom(mapper, root);
  // The terminal needs an unread answer alongside the fork and reset room.
  // Produce it with the approved worker without importing another case's data.
  const unread = await command(first, 'vroom', 'create', 'Product owner handoff');
  const job = await mapper.post('vroom.generate', { id: unread.id, revision: unread.revision,
    requestId: randomUUID(), provider: 'local_reply', prompt: 'Who owns our new dispatch handoff?' });
  const answered = await mapper.post('vroom.run', { id: unread.id, taskId: job.taskId });
  assert.equal(answered.tasks[0].status, 'completed');
  const checkTerminalRevoked = await exerciseTerminal({cli, root, first, mapper, fork, secrets});

  // Existing sessions must respect a changed policy on the next call.
  await exerciseVroomLink(cli, root, first, mapper, curator, fork, secrets, () => {
    policy.principals[user].workflowOnly = true;
    writeFileSync(file, JSON.stringify(policy));
  });
  await checkTerminalRevoked();
  await mapper.post('vroom.read', { id:fork }, 403);
  await mapper.post('vroom.seen', {id:fork,answerRevision:1},403);
  await mapper.post('vroom.read', { query:'handoff' }, 403);
  await mapper.post('preferences.read', {key:'pi.transcript.detail'}, 403);
  await mapper.post('preferences.save', {key:'pi.transcript.detail',version:1,value:1,revision:2}, 403);
  await mapper.post('plugins.read', {}, 403);
  await mapper.post('plugins.save', {revision:3,plugins:['pi.context'],on:false}, 403);
  await mapper.post('map.layout', move, 403);
  await mapper.post('map.view', {}, 403);
}

async function generation({ cli, root, command, first, peer, model, file, policy, user, start }) {
  const mapper = await start(first);
  const curator = await start(peer);
  await exerciseGeneration(cli, root, command, first, peer, mapper, curator, model, file, policy, user);
}

async function pressure({ cli, home, first, peer, policy, user, model, start, secrets }) {
  await exerciseContextPressure({cli,home,first,peer,policy,user,model,start,secrets});
  await exerciseBudgets({cli,home,first,policy,model,start,secrets});
}

async function workers({ cli, root, command, first, peer, model, file, policy, user, start, secrets }) {
  const mapper = await start(first);
  const curator = await start(peer);
  const blockWorker = blocked => {
    const current = structuredClone(policy);
    current.principals[user].workflowOnly = blocked;
    writeFileSync(file, JSON.stringify(current));
  };
  await exerciseRoomWorker(cli, root, command, first, peer, mapper, model, secrets, blockWorker);
  await exerciseRoomSupervisor(cli, root, command, first, mapper, model, secrets, blockWorker);
  await exerciseRoomViews({ start, first, mapper, curator, model, block: blockWorker });

  await exerciseTerminalBrowser({cli, root, first, mapper, block:blockWorker});

  await exerciseRemote({ start, command, first, peer, mapper, curator, secrets, block:blockWorker });
}
