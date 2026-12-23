import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { createRequire } from 'node:module';
import { join } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';

// The HTTP test keeps one view open. Chromium must join its generation,
// queue one more turn, show the new response and release only its own view.
async function browserView(app, model, id, generation) {
  const { chromium } = createRequire(import.meta.url)('playwright');
  const browser = await chromium.launch({ executablePath:process.env.CHROMIUM_PATH });
  const origin = new URL(app.href).origin;
  const before = model.calls.length;
  const errors = [], submissions = [], views = [];
  let manual = 0;
  try {
    const page = await browser.newPage({ viewport:{ width:1440, height:920 }, serviceWorkers:'block' });
    page.setDefaultTimeout(10000);
    page.on('pageerror', error => errors.push(error.name));
    await page.context().route('**/*', route => {
      const request = route.request();
      if (new URL(request.url()).origin !== origin) {
        errors.push('Unexpected external request');
        return route.abort();
      }
      if (request.url() === origin + '/api') {
        const { tool, args } = request.postDataJSON();
        if (tool === 'vroom.run') manual++;
        if (tool === 'vroom.generate') submissions.push(args.requestId);
        if (tool === 'vroom.worker' && args.action === 'attach') views.push(args.view);
      }
      return route.continue();
    });
    const until = action => page.waitForResponse(response => {
      if (response.url() !== origin + '/api') return false;
      const request = response.request().postDataJSON();
      return request.tool === 'vroom.worker' && request.args.id === id && request.args.action === action;
    });
    const button = name => page.getByRole('button', { name, exact:true });
    // Playwright includes the private URL fragment in navigation errors.
    try { await page.goto(app.href); }
    catch { throw new Error('Could not open the signed-in dashboard'); }
    await page.locator('#rooms').click();
    const [attached] = await Promise.all([until('attach'),
      page.locator('.room-index .room-link[data-room="' + id + '"]').click()]);
    const state = await attached.json();
    assert.equal(state.generation, generation);
    assert.equal(state.holds, 2);
    await page.getByText('Worker running', { exact:true }).waitFor();
    const replies = page.locator('.room-response .body');
    assert.equal(await replies.count(), 1);
    await button('Ask model').click();
    await page.locator('#vroom-provider').selectOption('local_reply');
    const prompt = 'Summarize the next action for the dashboard team.';
    await page.locator('#vroom-prompt').fill(prompt);
    const preview = page.locator('.vroom-log .room-live-preview .body');
    if (model.streaming) model.afterPrefix(async prefix => {
      await preview.waitFor();
      assert.equal(await preview.innerText(), prefix);
      assert.equal(await replies.count(), 1);
      if (process.env.HASHISH_VROOM_SCREENSHOTS) {
        await page.screenshot({ path:join(process.env.HASHISH_VROOM_SCREENSHOTS, 'vroom-stream.png'), animations:'disabled' });
      }
    });
    await button('Generate response').click();
    await replies.nth(1).waitFor({ timeout:20000 });
    model.check();
    assert.equal(await preview.count(), 0);
    assert.equal(await page.locator('.room-generation .body').last().innerText(), prompt);
    assert.equal(await replies.nth(1).innerText(),
      'Parcel Support owns the missed handoff. Confirm the cutoff with the Delivery team.');
    if (process.env.HASHISH_VROOM_SCREENSHOTS) {
      await page.screenshot({ path:join(process.env.HASHISH_VROOM_SCREENSHOTS, 'vroom-worker.png'), animations:'disabled' });
    }
    const [release] = await Promise.all([until('release'), button('Back to map').click()]);
    assert.deepEqual(await release.json(), { released:true });
    assert.equal(views.length, 1);
    assert.equal(release.request().postDataJSON().args.view, views[0]);
    assert.equal(manual, 0);
    assert.equal(submissions.length, 1);
    assert.deepEqual(model.calls.slice(before).map(call => call.key), submissions);
    assert.deepEqual(errors, []);
  } finally {
    await browser.close();
    for (const view of views) await app.post('vroom.worker', { id, action:'release', view });
  }
}

// Drive the same authenticated HTTP endpoint as the dashboard. Both views
// belong to the mapper. A second agent has the same login but read access only.
export async function exerciseRoomViews({ start, first, mapper, curator, model, block }) {
  const env = { ...first, HASHISH_VROOM_WORKERS: '1' };
  const app = await start(env);
  const reader = await start({ ...env, HASHSTACK_AGENT: 'room_reader' });
  const snapshot = await app.post('map.view');
  assert.equal(snapshot.roomWorkers, true);
  assert.ok(!(await mapper.post('map.view')).roomWorkers);
  const product = snapshot.products.find(p => p.id === 'dispatch');
  const target = product.nodes.find(n => n.id === 'product:dispatch');
  const create = async title => {
    const id = randomUUID();
    await mapper.post('vroom.write', { id, revision:0, action:'create', requestId:randomUUID(), title });
    return id;
  };
  const id = await create('Shared dashboard worker');
  const other = await create('Separate dashboard queue');
  const one = randomUUID(), two = randomUUID(), three = randomUUID();
  const attach = { id, view:one, action:'attach' };
  const worker = (action, view, code=200) => app.post('vroom.worker', { id, view, action }, code);
  const release = async view => assert.deepEqual(await worker('release', view), { released:true });
  const read = room => app.post('vroom.read', { id:room });

  // A valid login and a visible room alone cannot start a process.
  assert.equal((await reader.post('vroom.read', { id })).id, id);
  await reader.post('vroom.worker', attach, 403);
  await mapper.post('vroom.worker', attach, 403);
  await app.post('vroom.worker', attach, 403, {}, 'unknown');
  for (const change of [{ id:randomUUID() }, { view:'invalid' }, { action:'stop' }, { actor:'curator' }]) {
    await app.post('vroom.worker', { ...attach, ...change }, 403);
  }
  const unknown = randomUUID();
  assert.deepEqual(await worker('renew', unknown), { expired:true });
  assert.deepEqual(await worker('retry', unknown), { expired:true });
  await release(unknown);
  await mapper.post('vroom.write', { id:other, revision:1, action:'archive', requestId:randomUUID() });
  await app.post('vroom.worker', { ...attach, id:other }, 403);
  await mapper.post('vroom.write', { id:other, revision:2, action:'restore', requestId:randomUUID() });

  // Two older tasks are ineligible for this worker. Only the authorized
  // generation can reach the local model. No explicit vroom.run is sent.
  const before = model.calls.length;
  const check = (client, room, revision) => client.post('vroom.write', {
    id:room, revision, action:'submit', requestId:randomUUID(), target:target.id, hash:target.hash,
  });
  const separate = await check(mapper, other, 3);
  const peer = await check(curator, id, 1);
  const turn = await mapper.post('vroom.generate', { id, revision:peer.revision,
    provider:'local_reply', requestId:randomUUID(), prompt:'Review the dashboard handoff.' });
  let generation;
  const state = async (action, view, holds) => {
    const result = await worker(action, view);
    assert.deepEqual(Object.keys(result).sort(), ['generation','holds','id','idle','kind','status']);
    assert.equal(result.kind, 'state');
    assert.equal(result.id, id);
    assert.equal(result.holds, holds);
    assert.ok(Number.isSafeInteger(result.generation) && result.generation > 0);
    generation ??= result.generation;
    assert.equal(result.generation, generation);
    assert.ok(['starting','running'].includes(result.status));
    assert.equal(typeof result.idle, 'boolean');
    return result;
  };
  try {
    await state('attach', one, 1);
    await state('attach', one, 1);
    await state('attach', two, 2);
    await app.post('vroom.worker', { ...attach, id:other, action:'release' }, 403);
    await state('renew', one, 2);
    await release(one);
    await release(one);
    assert.deepEqual(await worker('renew', one), { expired:true });
    const deadline = performance.now() + 12000;
    for (;;) {
      const current = await state('renew', two, 1);
      if (current.status === 'running' && current.idle) break;
      assert.ok(performance.now() < deadline, 'Dashboard worker did not become idle');
      await delay(100);
    }
    const room = await read(id);
    assert.deepEqual(room.tasks.map(t => [t.id,t.status]), [[peer.taskId,'pending'],[turn.taskId,'completed']]);
    assert.equal(room.entries.at(-1).action, 'respond');
    assert.deepEqual(model.calls.slice(before).map(c => c.key), [turn.taskId]);
    const sibling = await read(other);
    assert.deepEqual(sibling.tasks.map(t => [t.id,t.status]), [[separate.taskId,'pending']]);
    const abort = (client, room, taskId) => client.post('vroom.write', { id:room.id, revision:room.revision,
      action:'abort', requestId:randomUUID(), taskId });
    await abort(mapper, sibling, separate.taskId);
    await abort(curator, room, peer.taskId);
    if (process.env.HASHISH_VROOM_BROWSER === '1') {
      await browserView(app, model, id, generation);
      await state('renew', two, 1);
    }

    if (model.streaming) {
      // Let a second timed preview arrive *after* the user aborts. The
      // process must drain the provider and still handle the next task.
      const requestId = randomUUID();
      model.afterPrefix(async prefix => {
        const deadline = performance.now() + 7000;
        for (;;) {
          const room = await read(id);
          const task = room.tasks.at(-1);
          assert.equal(task.id, requestId);
          if (task.preview) {
            assert.equal(task.preview.text,prefix);
            await abort(mapper, {id,revision:room.revision-1}, requestId);
            break;
          }
          assert.ok(performance.now() < deadline, 'Expected a checkpoint before cancellation');
          await delay(80);
        }
      });
      const previous = model.calls.length;
      await mapper.post('vroom.generate', { id, revision:(await read(id)).revision,
        provider:'local_reply', requestId, prompt:'Cancel during supervised inference' });
      const deadline = performance.now() + 16000;
      for (;;) {
        model.check();
        const room = await read(id);
        if (room.tasks.at(-1).status === 'aborted') {
          assert.equal(room.entries.at(-1).interrupted.text, 'Parcel Support');
          await check(mapper,id,room.revision);
          break;
        }
        assert.ok(performance.now() < deadline);
        await delay(100);
      }
      while ((await read(id)).tasks.at(-1).status !== 'completed') {
        assert.ok(performance.now() < deadline, 'The same supervised worker must drain the next task');
        await delay(100);
      }
      await state('renew', two, 1);
      assert.deepEqual(model.calls.slice(previous).map(call => call.key), [requestId]);
    }

    // Revoke after two successful holds. A denied renewal loses its hold,
    // and the remaining view can still release without regaining access.
    await state('attach', three, 2);
    try {
      block(true);
      await worker('renew', three, 403);
      await worker('attach', randomUUID(), 403);
      await release(two);
    } finally { block(false); }
    assert.deepEqual(await worker('renew', three), { expired:true });
    assert.deepEqual(await worker('renew', two), { expired:true });
  } finally {
    await Promise.all([release(one), release(two), release(three)]);
  }
}
