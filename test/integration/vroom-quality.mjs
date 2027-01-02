// Optional checks against the compiled app and disposable signed-in product.
// Never print the browser URL or any request payload.
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { readFileSync, statSync, writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { join } from 'node:path';
import { performance } from 'node:perf_hooks';
import { checkSignedInTransfers } from './lifecycle-transfers.mjs';

function distribution(samples) {
  const sorted = samples.map(s => s.ms).sort((a,b) => a - b);
  const sum = sorted.reduce((a,b) => a + b);
  const round = n => Math.round(n * 1000) / 1000;
  const rank = p => round(sorted[Math.ceil(p * samples.length) - 1]);
  return { n: sorted.length, minMs: round(sorted[0]), p50Ms: rank(.50), p95Ms: rank(.95),
    p99Ms: rank(.99), maxMs: rank(1), meanMs: round(sum / sorted.length),
    opsPerSecond: round(1000 * sorted.length / sum),
    meanJsonBytes: round(samples.reduce((n,s) => n + s.bytes, 0) / sorted.length) };
}

// Linux only. Use kernel counters of the foreground V server, never sample
// command lines or process environments. A missing procfs counter is optional.
function counters(pid, root) {
  const read = file => {
    try { return readFileSync('/proc/' + pid + '/' + file, 'utf8'); }
    catch { return ''; }
  };
  const io = read('io');
  // /proc/PID/stat fields 14 and 15 aggregate the process's threads.
  // Skip the parenthesized command field before indexing from field 3.
  const stat = read('stat');
  const fields = stat.slice(stat.lastIndexOf(')') + 2).trim().split(/\s+/);
  return {
    serverCpuTicks: Number(fields[11]) + Number(fields[12]),
    readBytes: Number(io.match(/^read_bytes: *(\d+)/m)?.[1]),
    writeBytes: Number(io.match(/^write_bytes: *(\d+)/m)?.[1]),
    highWaterKiB: Number(read('status').match(/^VmHWM:\s*(\d+)/m)?.[1]),
    roomDbBytes:statSync(join(root,'.hashstack','vroom.sqlite')).size,
    auditDbBytes:statSync(join(root,'.hashstack','audit.sqlite')).size,
  };
}

async function benchmark({ post, pid }, root) {
  const warmup = 5, samples = 50;
  const id = randomUUID();
  await post('vroom.write', { action:'create', title:'Local benchmark', id, revision:0, requestId:randomUUID() });
  const timings = {};
  let before;
  async function measure(index, name, tool, args) {
    const start = performance.now();
    const value = await post(tool, args);
    const ms = performance.now() - start;
    if (index >= warmup) (timings[name] ??= []).push({ ms, bytes:Buffer.byteLength(JSON.stringify(value)) });
    return value;
  }
  for (let i = 0; i < samples + warmup; i++) {
    if (i === warmup) before = counters(pid, root);
    const message = 'Test dispatch handoff ' + i;
    const args = { action:'message', id, revision:i+1, requestId:randomUUID(), message };
    const receipt = await measure(i, 'append', 'vroom.write', args);
    assert.equal(receipt.revision, i+2);
    assert.deepEqual(await measure(i, 'retry', 'vroom.write', args), receipt);
    const feed = await measure(i, 'watchOne', 'vroom.read', { id, since:i+1 });
    assert.deepEqual(feed.entries.map(e => e.message), [message]);
    const room = await measure(i, 'read', 'vroom.read', { id });
    assert.equal(room.entries.length, i+2);
    const packet = await measure(i, 'context', 'vroom.context', { id, revision:i+2 });
    assert.equal(packet.entries.at(-1).message, message);
    assert.ok(packet.bytes <= 32768);
    assert.equal(packet.entries.length + packet.omittedEntries, i+1);
    const handoff = await measure(i, 'handoff', 'vroom.handoff', { id, revision:i+2,
      stage:'operate',template:'brief',objective:'Plan a dispatch review',
      references:['vroom://dispatch/' + id + '/entry/' + (i+2)] });
    assert.equal(handoff.references[0].text,message);
    assert.equal(handoff.bytes,Buffer.byteLength(handoff.prompt));
  }
  const after = counters(pid, root);
  const resources = { processPeakKiB:after.highWaterKiB };
  for (const key of ['serverCpuTicks','readBytes','writeBytes','roomDbBytes','auditDbBytes']) {
    if (Number.isFinite(after[key] - before[key])) resources[key + 'Delta'] = after[key] - before[key];
  }
  const results = Object.fromEntries(Object.entries(timings).map(([name,data]) => [name, distribution(data)]));
  console.log('Vroom loopback benchmark', JSON.stringify({ platform:process.platform, arch:process.arch,
    node:process.version, warmup, samples, resources, results }));
}

async function openProductRoom(browser, href, title, captureName) {
  const page = await browser.newPage({ viewport:{ width:1440, height:920 }, serviceWorkers:'block' });
  page.setDefaultTimeout(8000);
  const errors = [];
  page.on('pageerror', e => errors.push(e.name));
  const host = new URL(href).origin;
  await page.context().route('**/*', route => {
    if (new URL(route.request().url()).origin === host) return route.continue();
    errors.push('Unexpected external request');
    return route.abort();
  });
  const button = name => page.getByRole('button', { name, exact:true });
  const capture = async name => {
    if (process.env.HASHISH_VROOM_SCREENSHOTS) {
      await page.screenshot({ path:join(process.env.HASHISH_VROOM_SCREENSHOTS, name + '.png'), animations:'disabled' });
    }
  };
  // Playwright's navigation log includes the launcher fragment on failure.
  try { await page.goto(href); }
  catch { throw new Error('Could not open signed-in Vroom'); }
  await page.locator('.product-node[data-product="dispatch"] .node-main').click();
  await button('New Vroom').click();
  await page.getByLabel('Vroom title').fill(title);
  if (captureName) await capture(captureName);
  await button('Create Vroom').click();
  return { page, capture, errors, button };
}

// A separate, new product keeps replay and restart independent of model
// builds. Both browser and CLI writers use the same signed map routes.
export async function exerciseFileRestart({ t, start, command, first, peer, root, file, policy, user }) {
  const app = await start(first);
  const title = 'Delivery files';
  let transfer;
  if (process.env.HASHISH_VROOM_BROWSER === '1') {
    const { chromium } = createRequire(import.meta.url)('playwright');
    const browser = await chromium.launch({ executablePath: process.env.CHROMIUM_PATH });
    t.after(() => browser.close());
    const { page, errors } = await openProductRoom(browser, app.href, title);
    await page.locator('#vroom-message').waitFor();
    const [product] = (await app.post('map.view')).products;
    const { id } = product.vrooms.find(room => room.title === title);
    transfer = await checkSignedInTransfers(page, id, app.post, { benchmark: false });
    assert.deepEqual(errors, []);
    await browser.close();
  } else {
    const { id, revision } = await command(first, 'vroom', 'create', title);
    const request = { id, revision, requestId: randomUUID(), action: 'put_file',
      path: 'plan/coverage.md', content: 'Applies to weekend dispatch 📦\r\n' };
    const receipt = await app.post('vroom.write', request);
    const replacement = '# Coverage\nWeekend support';
    await app.post('vroom.write', { ...request, content: replacement, revision: receipt.revision,
      requestId: randomUUID() });
    transfer = { request, receipt, replacement };
  }
  await app.close();
  const { request, receipt, replacement } = transfer;
  const { id, path, content } = request;
  const restarted = await start(first);
  const reviewer = await start(peer);
  const revision = receipt.revision;
  assert.equal(revision, 2);
  assert.deepEqual(await restarted.post('vroom.write', request), receipt);
  await restarted.post('vroom.write', { ...request, content: 'Conflicting retry' }, 403);
  await reviewer.post('vroom.write', request, 403);
  for (const client of [restarted, reviewer]) {
    assert.equal((await client.post('vroom.read', { id })).revision, revision + 1);
    assert.equal((await client.post('vroom.read', { id, path, revision })).content, content);
    assert.equal((await client.post('vroom.read', { id, path })).content, replacement);
  }
  const audit = readFileSync(join(root, '.hashstack', 'audit.sqlite'), 'latin1');
  for (const text of ['Applies to weekend dispatch', 'Weekend support', 'Conflicting retry']) {
    assert.ok(!audit.includes(text));
  }
  policy.principals[user].workflowOnly = true;
  writeFileSync(file, JSON.stringify(policy));
  await restarted.post('vroom.write', request, 403);
  await restarted.post('vroom.read', { id, path, revision }, 403);
}

async function browserCheck({ href, post }) {
  const { chromium } = createRequire(import.meta.url)('playwright');
  const browser = await chromium.launch({ executablePath:process.env.CHROMIUM_PATH });
  try {
    const { page, errors, button, capture } = await openProductRoom(browser, href, 'Weekend handoffs', 'vroom-create');
    await page.locator('#vroom-message').fill('Which team should follow up when a carrier misses the weekend cutoff?');
    await button('Post message').click();
    await page.locator('.room-post').waitFor();
    await page.locator('#vroom-record').selectOption('chat:Delivery');
    await button('Pin record').click();
    await page.getByText('Pinned records · 1').waitFor();
    await button('Run context check').click();
    await page.getByText(/records · \d+ omitted/).waitFor();
    await capture('vroom-room');
    await button('Browse messages').click();
    const messages = page.locator('.message-browser');
    await messages.locator('.message-page li').first().waitFor();
    assert.equal(await messages.locator('.message-page li').count(),1);
    assert.match(await messages.locator('.message-page .body').innerText(),/weekend cutoff/);
    assert.equal(await messages.locator('.message-range').innerText(),'1–1 of 1');
    await capture('vroom-messages');
    await page.keyboard.press('Escape');
    await messages.waitFor({state:'hidden'});
    // Check saved choices through the compiled V server as well as through
    // the browser fixtures. A change to this profile leaves the room intact.
    const toggle = name => page.getByRole('switch',{name,exact:true});
    const previous = await post('plugins.read');
    await button('Plugin settings').click();
    await capture('vroom-plugins');
    await toggle('Search messages').click();
    await page.getByText(/Context preview will also turn off/).waitFor();
    await capture('vroom-plugins-confirm');
    await button('Apply changes').click();
    await page.getByText('Changes saved.').waitFor();
    assert.equal((await post('plugins.read')).revision,previous.revision + 1);
    await button('Close dialog').click();
    assert.ok(await page.locator('#search-messages').isHidden());
    assert.ok(await button('Build Vroom context').isHidden());
    await button('Plugin settings').click();
    await toggle('Context preview').click();
    await page.getByText(/Search messages will also turn on/).waitFor();
    await button('Apply changes').click();
    await page.getByText('Changes saved.').waitFor();
    await button('Close dialog').click();
    const restored = await post('plugins.read');
    assert.equal(restored.revision,previous.revision + 2);
    assert.deepEqual(restored.states,previous.states);
    assert.ok(await page.locator('#search-messages').isVisible());
    await button('Build Vroom context').click();
    await page.getByText('Untrusted room messages').waitFor();
    await capture('vroom-context');
    await button('Close dialog').click();
    await button('Build handoff').click();
    await page.locator('#handoff-stage').selectOption('operate');
    await page.locator('#handoff-template').selectOption('decision');
    await page.locator('#handoff-objective').fill('Decide who should cover the weekend carrier cutoff. Review [nist.ac-2.1].');
    await button('Add reference').click();
    const message = page.locator('#handoff-reference option[value$="/entry/2"]');
    await page.locator('#handoff-reference').selectOption(await message.getAttribute('value'));
    await button('Add reference').click();
    await capture('vroom-references');
    await button('Preview handoff').click();
    const handoff = JSON.parse(await page.locator('#handoff-prompt').inputValue());
    assert.equal(handoff.protocol,'hashish.vroom.handoff/v1');
    assert.equal(handoff.nodes[1].data.length,2);
    assert.match(handoff.nodes[1].data[0].text,/weekend cutoff/);
    assert.ok(handoff.nodes[2].data.considerations.some(item=>item.id==='nist.ac-2.1' && item.explicit));
    await capture('vroom-handoff');
    await button('Close dialog').click();
    // This disposable product grants only the synthetic local worker in
    // generation.mjs. Exercise the signed-in UI through the real V server.
    const before = (await post('vroom.stats')).usage;
    await button('Ask model').click();
    await page.locator('#vroom-provider').selectOption('local_reply');
    // This fixture pauses between streaming chunks long enough to publish
    // a preview as well as measure the first validated worker text.
    const prompt = 'Who owns our new dispatch handoff?';
    await page.locator('#vroom-prompt').fill(prompt);
    await button('Generate response').click();
    const response = page.locator('.room-response');
    await response.waitFor({timeout:20000});
    assert.equal(await page.locator('.room-generation .body').innerText(),prompt);
    assert.equal(await response.locator('.body').innerText(),
      'Parcel Support owns the missed handoff. Confirm the cutoff with the Delivery team.');
    await response.getByText('Untrusted model output',{exact:true}).waitFor();
    await page.getByText('qwen3:0.6b · 103 input tokens · 17 output tokens',{exact:true}).waitFor();
    assert.ok(await page.locator('#board').evaluate(el => el.scrollWidth <= el.clientWidth));
    await capture('vroom-model');
    // The viewer sees the real final text. A committed read position is
    // independent of the shared room's immutable revision.
    await response.locator('.body').scrollIntoViewIfNeeded();
    const roomAddress = handoff.nodes[0].data.room;
    assert.match(roomAddress,/^vroom:\/\/dispatch\/[a-f0-9-]{36}$/);
    const roomId = roomAddress.slice('vroom://dispatch/'.length);
    const limit = performance.now()+8000;
    let visible;
    do {
      visible = await post('vroom.read',{id:roomId});
      if (visible.readRevision===visible.revision) break;
      await page.waitForTimeout(100);
    } while (performance.now()<limit);
    assert.equal(visible.answerRevision,visible.revision);
    assert.equal(visible.readRevision,visible.answerRevision);
    assert.equal(visible.sessionStatus,'idle');
    const metrics = page.waitForResponse(r => r.url().endsWith('/api') &&
      r.request().method() === 'POST' && r.request().postDataJSON().tool === 'vroom.stats');
    await button('Metrics').click();
    await page.locator('.room-metrics').getByText('message', { exact:true }).waitFor();
    assert.deepEqual(await page.locator('.room-usage dd').allTextContents(),
      [before.responses + 1,before.inputTokens + 103,before.outputTokens + 17].map(String));
    const report = await (await metrics).json();
    for (const [task,phase,label] of [['pi.generation','request','Generation'],['vroom.context','check','Context']]) {
      const row = report.phases.find(p => p.task === task && p.phase === phase && p.outcome === 'done');
      assert.ok(row?.count > 0);
      const rendered = page.locator('.room-phases tbody tr').filter({hasText:label}).filter({hasText:'Completed'});
      assert.deepEqual(await rendered.locator('td').allTextContents(),
        [phase === 'request' ? 'Request' : 'Check','Completed',row.count,row.p50Ms,row.p95Ms,row.p99Ms].map(String));
    }
    for (const [action,label] of [['vroom.first_delta','First worker text'],['vroom.first_preview','First saved preview']]) {
      const row = report.operations.find(op => op.action === action);
      assert.ok(row?.completed > 0);
      const rendered = page.locator('.room-operations tbody tr').filter({hasText:label});
      assert.deepEqual(await rendered.locator('td').allTextContents(),
        [row.completed,row.failure,row.denied,row.p50Ms,row.p95Ms,row.p99Ms].map(String));
    }
    await capture('vroom-metrics');
    await button('Close dialog').click();
    await page.locator('#rooms').click();
    await button('Room map').click();
    await page.locator('.room-map .room-fork').first().waitFor();
    await capture('vroom-map');
    const search = page.getByRole('searchbox',{name:'Search Vrooms'});
    await search.fill(roomAddress);
    assert.equal(await page.locator('.room-map .room-node').count(),1);
    await search.press('Enter');
    await button('Build handoff').waitFor();
    assert.equal(await page.locator('#board h2').first().innerText(),'Weekend handoffs');
    await page.keyboard.press('Control+k');
    await page.locator('#message-search').fill('carrier weekend');
    const match = page.locator('.message-result').filter({hasText:'Weekend handoffs'});
    await match.first().waitFor();
    await capture('vroom-search');
    await match.first().click();
    const hit = page.locator('.vroom-log .search-target');
    await hit.waitFor();
    assert.match(await hit.innerText(),/misses the weekend cutoff/);
    assert.equal(await hit.getAttribute('data-entry-revision'),'2');
    await capture('vroom-search-entry');
    await page.locator('#lifecycle-files').click();
    await page.locator('#lifecycle-new').click();
    await page.locator('#lifecycle-path').fill('plan/outcome.md');
    const text = '# Weekend delivery\n\nNotify Parcel Support within 15 minutes of a missed cutoff.\n\nOwner: Delivery operations\nMeasure: Time to first response';
    await page.locator('#lifecycle-content').fill(text);
    await page.locator('#lifecycle-save').click();
    await page.locator('#lifecycle-copy').waitFor();
    assert.equal(await page.locator('#lifecycle-content').inputValue(),text);
    await capture('vroom-lifecycle');
    const selectText = async selection => page.locator('#lifecycle-content').evaluate((area,words)=>{
      const at=area.value.indexOf(words);
      if (at<0) throw Error('Missing saved review selection');
      area.focus();
      area.setSelectionRange(at,at+words.length);
    },selection);
    await selectText('15 minutes');
    await page.locator('#lifecycle-replace').click();
    await page.locator('#lifecycle-replacement').fill('10 minutes');
    await page.locator('#lifecycle-replace-apply').click();
    await page.waitForFunction(()=>document.querySelector('#lifecycle-content')?.value.includes('10 minutes'));
    await page.setViewportSize({width:1440,height:1280});
    const reviews = [['Parcel Support','Confirm weekend staffing.'],['10 minutes','Measure from the first missed cutoff.']];
    const detached = 'Confirm the owner.';
    const allNotes = [...reviews.map(([,n])=>n),detached];
    for (const [selection,note] of [...reviews,['Delivery operations',detached]]) {
      await selectText(selection);
      await page.locator('#lifecycle-comment').click();
      await page.locator('#lifecycle-comment-text').fill(note);
      const previous = await page.evaluate(()=>sessionStorage.getItem(sessionStorage.key(0)));
      await page.locator('#lifecycle-comment-add').click();
      await page.waitForFunction(old=>sessionStorage.length === 1 &&
        sessionStorage.getItem(sessionStorage.key(0)) !== old,previous);
    }
    // A second authorized client commits a full save and an ordered
    // edit. The browser has the old offsets in its private review.
    const priorFile = (await post('vroom.read',{id:roomId})).revision;
    const path = 'plan/outcome.md';
    const content = '🚚 Weekend handoffs\n\n' + text.replace('15 minutes','10 minutes');
    await post('vroom.write',{action:'put_file',id:roomId,path,content,revision:priorFile,requestId:randomUUID()});
    const version = await post('vroom.read',{id:roomId,path,revision:priorFile+1});
    const edits = [{old:' Support',new:' Weekend Support'},{old:'Delivery operations',new:'Field operations'}];
    await post('vroom.write',{action:'edit_file',id:roomId,path,edits,hash:version.digest,
      revision:priorFile+1,requestId:randomUUID()});
    const originalRevision = priorFile+2;
    const updated = edits.reduce((s,e)=>s.replace(e.old,e.new),content);
    reviews[0][0] = 'Parcel Weekend Support';
    // Reload the real V host. A stripped link alone grants no access.
    await page.reload();
    await page.locator('#notice').filter({hasText:/private link/i}).waitFor();
    try { await page.goto(href); }
    catch { throw new Error('Could not reopen signed-in Vroom'); }
    await page.locator('#rooms').click();
    await search.fill(roomAddress);
    await search.press('Enter');
    await page.locator('#lifecycle-files').click();
    const consent = page.locator('#lifecycle-comment-reanchor');
    await consent.waitFor();
    assert.ok(await page.locator('#lifecycle-comment-send').isDisabled());
    assert.ok(await consent.isDisabled());
    await page.getByText('Passage deleted',{exact:true}).waitFor();
    assert.deepEqual(await page.locator('.review-list .review-quote').allTextContents(),
      ['Parcel Weekend Support','10 minutes','Delivery operations']);
    await page.locator('.review-list').scrollIntoViewIfNeeded();
    await capture('vroom-review-moved');
    await button('Keep note 3 without quote').click();
    assert.deepEqual(await page.locator('.review-list .review-quote').allTextContents(),reviews.map(([s])=>s));
    assert.ok(await page.locator('#lifecycle-comment-send').isDisabled());
    await consent.click();
    await page.locator('#lifecycle-comment-send').scrollIntoViewIfNeeded();
    assert.deepEqual(await page.locator('.review-list .body').allTextContents(),allNotes);
    assert.equal((await post('vroom.read',{id:roomId})).revision,originalRevision);
    await page.locator('#board').evaluate(node=>{node.scrollTop=0});
    await capture('vroom-review');
    const write = page.waitForRequest(r => r.url().endsWith('/api') && r.method() === 'POST' &&
      r.postDataJSON().args?.action === 'comment_file');
    await page.locator('#lifecycle-comment-send').click();
    await page.getByText('Comments sent to the conversation.',{exact:true}).waitFor();
    assert.equal(await page.evaluate(()=>sessionStorage.length),0);
    const sent = (await write).postDataJSON().args;
    assert.deepEqual(sent.comments,[...reviews.map(([words,note])=>({
      start:updated.indexOf(words),end:updated.indexOf(words)+words.length,text:note,
    })),{text:detached}]);
    const replay = await post('vroom.write',sent);
    assert.equal(replay.requestId,sent.requestId);
    assert.equal(replay.revision,originalRevision+1);
    assert.equal((await post('vroom.read',{id:roomId})).revision,originalRevision+1);
    console.log('Signed-in Markdown recovery and duplicate receipt passed');
    await page.locator('#lifecycle-back').click();
    await page.setViewportSize({width:1440,height:920});
    const review = page.locator('.room-post .document-comments');
    await review.waitFor();
    assert.deepEqual(await review.locator('blockquote').allTextContents(),reviews.map(([s])=>s));
    assert.deepEqual(await review.locator('p.body').allTextContents(),allNotes);
    await review.getByText('Passage deleted',{exact:true}).waitFor();
    assert.ok(!(await review.textContent()).includes('Delivery operations'));
    await capture('vroom-reviewed');
    await review.locator('.review-open').click();
    const source = page.locator('#reviewed-source');
    await source.waitFor();
    assert.equal(await source.textContent(),updated);
    console.log('Signed-in Markdown movement, deletion and reviewed version passed');
    assert.deepEqual(await source.locator('mark').allTextContents(),reviews.map(([s])=>s));
    assert.deepEqual(await page.locator('.reviewed-notes .body').allTextContents(),allNotes);
    assert.equal(await page.locator('.reviewed-notes button').count(),2);
    console.log('Signed-in Markdown deleted note without obsolete quote passed');
    await capture('vroom-review-source');
    await button('Close dialog').click();
    // Share a note through the compiled map and verify a separate packet
    // and original transcript through the broker, without stubbing /api.
    const latest = 'Confirm Saturday staffing at the next planning meeting.';
    const shared = 'Parcel Support owns weekend delivery exceptions.';
    const originalRows = await post('vroom.read',{id:roomId});
    await page.locator('#vroom-message').fill(latest);
    await button('Post message').click();
    await page.getByText(latest,{exact:true}).first().waitFor();
    const prior = await post('vroom.read',{id:roomId});
    assert.equal(prior.revision,originalRows.revision + 1);
    const recent = page.getByLabel('Recent tokens to keep');
    await button('Summarize context').click();
    await recent.fill('1');
    await button('Update preview').click();
    await page.getByLabel('Your summary').fill(shared);
    await button('Review summary').click();
    await button('Save summary').waitFor();
    assert.equal((await post('vroom.read',{id:roomId})).revision,prior.revision);
    await button('Save summary').click();
    const through = prior.messageCount - 1;
    await page.getByText('Summarized through message '+through).waitFor();
    const savedRoom = await post('vroom.read',{id:roomId});
    assert.equal(savedRoom.revision,prior.revision+1);
    const context = await post('vroom.context',{id:roomId,revision:savedRoom.revision});
    assert.equal(context.contextSummary.message,shared);
    assert.equal(context.contextSummary.trust,'untrusted');
    assert.equal(context.omittedEntries,through);
    assert.deepEqual(context.entries.map(e=>e.message),[latest]);
    const transcript = (await post('vroom.read',{id:roomId,entries:{limit:50,atRevision:savedRoom.revision}})).items;
    assert.equal(transcript.length,through+1);
    assert.match(transcript[0].message,/weekend cutoff/);
    assert.equal(transcript.at(-1).message,latest);
    await button('Build Vroom context').click();
    await page.getByText('Context summary · Untrusted text',{exact:true}).waitFor();
    await page.locator('dialog[open]').getByText(shared,{exact:true}).waitFor();
    await page.locator('dialog[open]').getByText(latest,{exact:true}).waitFor();
    await button('Close dialog').click();
    console.log('Signed-in review passed', JSON.stringify({through,total:transcript.length,retained:context.entries.length}));
    // Simulate a second client submitting work while the room is open.
    const parent = await post('vroom.generate',{id:roomId,revision:savedRoom.revision,
      requestId:randomUUID(),provider:'local_reply',prompt:'Who handles the weekend cutoff?'});
    await button('Refresh').click();
    await button('Queue follow-up').click();
    const followPrompt = 'Where should that team record the decision?';
    assert.ok(await page.locator('#vroom-provider').isDisabled());
    const input=page.locator('#vroom-prompt');
    const suggestion=page.locator('#vroom-file-mentions').getByRole('option',{name:path,exact:true});
    const attached=page.locator('#vroom-file-previews pre');
    await input.fill('@plan/out');
    await suggestion.waitFor();
    await input.press('Enter');
    assert.equal(await input.inputValue(),'');
    await input.fill(followPrompt);
    assert.ok(await page.locator('dialog').getByRole('button',{name:'Queue follow-up'}).isDisabled());
    await button('Preview files').click();
    await attached.waitFor();
    assert.equal(await attached.textContent(),updated);
    await capture('vroom-follow-up');
    await page.locator('dialog').getByRole('button',{name:'Queue follow-up'}).click();
    await button('Withdraw follow-up').waitFor();
    const waiting = await post('vroom.read',{id:roomId});
    assert.equal(waiting.tasks.at(-1).waitingFor,parent.taskId);
    const pinned=await post('vroom.read',{id:roomId,path,revision:waiting.revision-1});
    const refs=[{path,revision:pinned.revision,digest:pinned.digest}];
    assert.deepEqual(waiting.tasks.at(-1).attachments,refs);
    assert.ok(!waiting.entries.some(e=>e.message===followPrompt));
    await button('Resume generation').click();
    await page.getByText('Follow-up ready',{exact:true}).waitFor({timeout:20000});
    await button('Resume generation').click();
    await page.locator('.room-response').nth(2).waitFor({timeout:20000});
    const finished = await post('vroom.read',{id:roomId});
    assert.equal(finished.entries.filter(e=>e.message===followPrompt).length,1);
    assert.deepEqual(finished.tasks.slice(-2).map(t=>t.status),['completed','completed']);
    console.log('Signed-in follow-up passed');
    assert.deepEqual(finished.tasks.at(-1).attachments,refs);
    await button('Open attached '+path+' at revision '+pinned.revision).click();
    await page.locator('#attached-source').waitFor();
    assert.equal(await page.locator('#attached-source').textContent(),updated);
    await capture('vroom-attached-source');
    await button('Close dialog').click();
    console.log('Signed-in queued file mention and completed task source passed');
    await page.locator('#dashboard').click();
    await page.locator('#dashboard-host .tile').first().waitFor();
    await capture('vroom-dashboard');
    const dashboard = page.locator('#dashboard-host');
    await dashboard.locator('.tile').first().press('h');
    await dashboard.getByLabel('Find a tile').press('Enter');
    await dashboard.locator('.tiled .divider').first().waitFor();
    await dashboard.getByText('Saved',{exact:true}).waitFor();
    await dashboard.locator('.tile[aria-pressed="true"]').press('Control+Alt+ArrowLeft');
    await dashboard.getByText('Saved',{exact:true}).waitFor();
    const cuts = dashboard.locator('[role="separator"]');
    const saved = await cuts.evaluateAll(nodes=>nodes.map(n=>n.getAttribute('aria-valuenow')));
    assert.ok(saved.some(v=>v==='45' || v==='55'));
    await capture('vroom-split');
    await page.locator('#rooms').click();
    await page.locator('#dashboard').click();
    await dashboard.locator('.tiled .divider').first().waitFor();
    assert.deepEqual(await cuts.evaluateAll(nodes=>nodes.map(n=>n.getAttribute('aria-valuenow'))),saved);
    await page.setViewportSize({width:390,height:844});
    const panel=dashboard.locator('.single [aria-current=true]');
    await panel.waitFor();
    assert.equal(await dashboard.locator('.tile').count(),1);
    assert.equal(await page.locator('header button:visible').count(),0);
    await capture('vroom-split-mobile');
    const chat=dashboard.getByLabel('Dashboard command');
    const mobileCommand=async text=>{await chat.fill(text);await chat.press('Enter')};
    const original=await panel.getAttribute('data-id');
    await mobileCommand('next');
    assert.notEqual(await panel.getAttribute('data-id'),original);
    await mobileCommand('previous');
    assert.equal(await panel.getAttribute('data-id'),original);
    await mobileCommand('/2');
    const second=await panel.getAttribute('data-id');
    await chat.fill('Keep this draft');
    await chat.press('Alt+1');
    const firstPanel=await panel.getAttribute('data-id');
    assert.notEqual(second,firstPanel);
    await chat.press('Alt+2');
    assert.equal(await panel.getAttribute('data-id'),second);
    assert.equal(await chat.inputValue(),'Keep this draft');
    await mobileCommand('panels');
    await capture('vroom-numbered-panels');
    await mobileCommand('panel 1');
    assert.equal(await panel.getAttribute('data-id'),firstPanel);
    await mobileCommand('map');
    await dashboard.waitFor({state:'detached'});
    await page.setViewportSize({width:1360,height:880});
    await page.locator('#dashboard').click();
    await dashboard.locator('.tiled .divider').first().waitFor();
    assert.deepEqual(await cuts.evaluateAll(nodes=>nodes.map(n=>n.getAttribute('aria-valuenow'))),saved);
    console.log('Signed-in mobile chat navigation and restored desktop dividers passed');

    // The setting belongs to the shared room, not the personal layout.
    await page.setViewportSize({width:390,height:844});
    await panel.waitFor();
    await mobileCommand('add Weekend handoffs');
    await dashboard.locator('.single [data-id="room:dispatch:'+roomId+'"]').waitFor();
    await mobileCommand('/model');
    await dashboard.getByText(/Default provider · None/).waitFor();
    await capture('vroom-model-list');
    await mobileCommand('/model find review/1.7b');
    await dashboard.getByText(/1\. review_choice \/ qwen3:1\.7b/).waitFor();
    await capture('vroom-model-search');
    await mobileCommand('model 1 medium');
    await dashboard.getByText(/Thinking · requested medium · effective high/).waitFor();
    await dashboard.getByText(/Set review_choice \/ qwen3:1\.7b as the default/).waitFor();
    const originalSetting=await post('vroom.read',{id:roomId,providerSetting:true});
    assert.equal(originalSetting.defaultProvider,undefined);
    // Suggestions are derived only while the room lacks an explicit choice.
    const {suggestedModel,suggestionSource,...storedSetting}=originalSetting;
    assert.equal(suggestionSource,'catalog');
    assert.deepEqual(suggestedModel,{provider:'review_choice',modelId:'qwen3:0.6b',
      thinkingLevel:'medium',runThinkingLevel:'off'});
    await capture('vroom-model-confirm');
    await mobileCommand('model confirm');
    await dashboard.getByText('Default provider saved for new prompts.',{exact:true}).waitFor();
    const selected=await post('vroom.read',{id:roomId,providerSetting:true});
    assert.deepEqual(selected,{...storedSetting,revision:storedSetting.revision+1,defaultProvider:'review_choice',defaultModelId:'qwen3:1.7b',defaultThinkingLevel:'medium',defaultRunThinkingLevel:'high'});
    await mobileCommand('/tools find literal');
    await dashboard.getByText(/Type tools confirm or tools cancel/).waitFor();
    await capture('vroom-tools-confirm');
    await mobileCommand('tools confirm');
    await dashboard.getByText(/Selected · find/).waitFor();
    const privateTools=await post('vroom.read',{id:roomId,toolSetting:true});
    assert.equal(privateTools.revision,selected.revision+1);
    assert.deepEqual(privateTools.tools.map(tool=>tool.name),['find']);
    await capture('vroom-tools-selected');
    await mobileCommand('open');
    await button('Ask model').click();
    assert.equal(await page.locator('#vroom-provider').inputValue(),'review_choice / qwen3:1.7b');
    assert.equal(await page.locator('#vroom-thinking-level').inputValue(),'medium');
    assert.match(await page.locator('#vroom-thinking-preview').textContent(),/Thinking · requested medium · effective high/);
    await capture('vroom-model-default');
    const includeTools=page.locator('.room-ask input[name=includeTools]');
    assert.ok(!await includeTools.isChecked());
    await includeTools.check();
    const disclosure=page.getByText(/The model receives names, descriptions and input schemas for find/);
    await disclosure.waitFor();
    await disclosure.scrollIntoViewIfNeeded();
    await capture('vroom-tools-model');
    console.log('Signed-in mobile chat tool selection and prompt review passed');
    await button('Attach files').click();
    await page.locator('#vroom-attachment').selectOption(path);
    await button('Add file').click();
    assert.ok(await button('Generate response').isDisabled());
    await capture('vroom-files-selected');
    await button('Preview files').click();
    const filePreview=page.locator('#vroom-file-previews pre');
    await filePreview.waitFor();
    assert.equal(await filePreview.textContent(),updated);
    assert.ok(await button('Generate response').isEnabled());
    await capture('vroom-files-preview');
    await button('Remove '+path).click();
    assert.equal(await filePreview.count(),0);
    console.log('Signed-in mobile file preview passed');
    await input.fill('Check the handoff. @out');
    await suggestion.waitFor();
    await suggestion.scrollIntoViewIfNeeded();
    await capture('vroom-mention-list');
    await suggestion.click();
    assert.equal((await input.inputValue()).trim(),'Check the handoff.');
    assert.equal(await filePreview.count(),0);
    assert.ok(await button('Generate response').isDisabled());
    await button('Preview files').click();
    await filePreview.waitFor();
    assert.equal(await filePreview.textContent(),updated);
    await capture('vroom-mention-preview');
    await button('Remove '+path).click();
    assert.equal(await filePreview.count(),0);
    console.log('Signed-in mobile file mention completion passed');
    const afterSetting=await post('vroom.read',{id:roomId});
    assert.equal(afterSetting.revision,privateTools.revision);
    assert.equal(afterSetting.messageCount,finished.messageCount);
    assert.equal(afterSetting.tasks.length,finished.tasks.length);
    console.log('Signed-in mobile model menu and saved provider passed');
    // Leave the mobile prompt editor the same way a user does. Resizing
    // the viewport keeps the modal open and the desktop controls inert.
    await button('Close dialog').click();
    await page.locator('dialog[open]').waitFor({ state: 'hidden' });
    await checkSignedInTransfers(page,roomId,post);
    assert.deepEqual(errors, []);
  } finally {
    await browser.close();
  }
}

export async function measureVroom(session, root) {
  if (process.env.HASHISH_VROOM_BROWSER === '1') await browserCheck(session);
  if (process.env.HASHISH_VROOM_BENCH === '1') await benchmark(session, root);
}
