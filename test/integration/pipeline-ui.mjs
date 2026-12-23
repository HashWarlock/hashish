// Optional local export tests. Build bin/hashish, then install Playwright and
// its Chromium build or set CHROMIUM_PATH. No HTTP listener or sign-in needed.
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { createRequire } from 'node:module';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { fileURLToPath, pathToFileURL } from 'node:url';

const { chromium } = createRequire(import.meta.url)('playwright');
const repo = fileURLToPath(new URL('../../', import.meta.url));
const cli = join(repo, 'bin', process.platform === 'win32' ? 'hashish.exe' : 'hashish');
let browser;
test.before(async () => { browser = await chromium.launch({ executablePath: process.env.CHROMIUM_PATH }); });
test.after(() => browser?.close());

async function openExport(t, fixture, mobile = false) {
  const root = mkdtempSync(join(tmpdir(), 'hashish-board-'));
  const file = join(root, 'pipeline snapshot.html');
  const url = pathToFileURL(file).href;
  let context;
  t.after(async () => {
    await context?.close();
    rmSync(root, { recursive: true, force: true });
  });
  function pipeline(action, path, status) {
    const result = spawnSync(cli, ['pipeline', action, path, '--root', root],
      { encoding: 'utf8', timeout: 30000, maxBuffer: 8 * 1024 * 1024 });
    assert.ifError(result.error);
    assert.equal(result.status, status, result.stderr);
    return JSON.parse(result.stdout);
  }
  const snapshot = pipeline('run', join(repo, 'products', 'fixtures', fixture + '.json'), fixture === 'ready' ? 0 : 2);
  assert.equal(pipeline('export', file, 0).digest, snapshot.digest);
  context = await browser.newContext({
    offline: true, serviceWorkers: 'block', isMobile: mobile, hasTouch: mobile,
    viewport: mobile ? { width: 320, height: 810 } : { width: 1480, height: 980 },
  });
  context.setDefaultTimeout(5000);
  const errors = [];
  context.on('page', page => {
    page.on('pageerror', error => errors.push(error.message));
    page.on('websocket', () => errors.push('Unexpected WebSocket'));
  });
  await context.route('**/*', route => {
    if (route.request().url() === url) return route.continue();
    errors.push('Unexpected request for ' + route.request().resourceType());
    return route.abort();
  });
  t.after(() => assert.deepEqual(errors, []));
  let page = await context.newPage();
  try {
    await page.goto(url);
    assert.equal(page.url(), url);
  } catch (error) {
    // Managed Chromium installations may prohibit file URLs. Exercise the
    // exact same self-contained export in a blank, offline page in that case.
    if (!error.message.includes('ERR_BLOCKED_BY_ADMINISTRATOR')) throw error;
    t.diagnostic('This browser disallows file URLs. Rendering the exported HTML offline.');
    await page.close();
    page = await context.newPage();
    await page.setContent(readFileSync(file, 'utf8'));
  }
  await page.locator('#rows .service').first().waitFor();
  assert.equal(await page.locator('#audience').textContent(), 'Saved snapshot');
  assert.equal(await page.locator('#foot').textContent(), 'Run ' + snapshot.digest);
  assert.equal(await page.locator('#runs:visible, #move:visible, #reload:visible, .review').count(), 0);
  assert.deepEqual(await page.locator('#state option').allTextContents(), ['All statuses', 'Ready', 'Blocked']);
  for (const [id, key] of Object.entries({ services: 'services', ops: 'operations', ready: 'ready', blocked: 'blocked' })) {
    assert.equal(await page.locator('#' + id).textContent(), String(snapshot.delivery.summary[key]));
  }
  return {
    page, snapshot,
    rows: page.locator('#rows .service'),
    query: page.getByRole('searchbox', { name: 'Search services' }),
    status: page.getByLabel('Filter by readiness'),
    protocol: page.getByLabel('Filter by API type'),
  };
}

test('offline portfolio shows gate evidence, combines filters and downloads the complete snapshot', async t => {
  const { page, snapshot, rows, query, status, protocol } = await openExport(t, 'portfolio');
  assert.equal(await rows.count(), 10);
  assert.equal(await page.locator('#rows .blocked').count(), 3);
  await page.getByRole('button', { name: 'Billing', exact: true }).press('Enter');
  const billing = snapshot.delivery.services.find(s => s.id === 'billing');
  const security = billing.stages.find(s => s.id === 'security');
  assert.equal(await page.locator('#detail .issue span').textContent(), billing.issues[0].action);
  assert.equal(await page.locator('#detail details').count(), 6);
  const checks = page.locator('#detail details').filter({ hasText: /^Security/ });
  await checks.locator('summary').click();
  assert.ok((await checks.innerText()).includes(security.outputDigest));
  assert.ok((await checks.innerText()).includes(security.result.auth));
  if (process.env.HASHISH_PIPELINE_SCREENSHOTS) {
    await page.screenshot({ path: join(process.env.HASHISH_PIPELINE_SCREENSHOTS, 'pipeline-export.png'), fullPage: true });
  }
  await status.selectOption('Blocked');
  assert.deepEqual(await rows.allTextContents(), ['Billing', 'Fulfillment', 'Returns']);
  await protocol.selectOption('rest');
  assert.deepEqual(await rows.allTextContents(), ['Returns']);
  assert.equal(await page.locator('#detail h2').textContent(), 'Returns');
  assert.equal(await page.locator('#detail .issue').count(), 3);
  await query.fill('  KoNG  ');
  assert.equal(await rows.count(), 0);
  assert.equal(await page.locator('#detail details').count(), 0);
  await page.getByText('No services match these filters.').waitFor();
  await status.selectOption('Ready');
  await protocol.selectOption('');
  assert.deepEqual(await rows.allTextContents(), ['Orders']);
  assert.equal(await page.locator('#count').textContent(), '1 of 10 services');
  const download = page.waitForEvent('download');
  await page.getByRole('button', { name: 'Download JSON' }).click();
  const chunks = [];
  for await (const chunk of await (await download).createReadStream()) chunks.push(chunk);
  assert.deepEqual(JSON.parse(Buffer.concat(chunks).toString('utf8')), snapshot);
});

test('ready export supports touch navigation and keeps service details inside a narrow viewport', async t => {
  const { page, rows, query, status } = await openExport(t, 'ready', true);
  assert.equal(await page.locator('#rows .blocked').count(), 0);
  await status.selectOption('Blocked');
  assert.equal(await rows.count(), 0);
  await status.selectOption('Ready');
  await query.fill('Node.js');
  assert.deepEqual(await rows.allTextContents(), ['Checkout']);
  await query.clear();
  await page.getByRole('button', { name: 'Orders', exact: true }).tap();
  assert.equal(await page.locator('#detail h2').textContent(), 'Orders');
  await page.getByText('All exit checks passed').waitFor();
  for (const summary of await page.locator('#detail summary').all()) await summary.tap();
  await page.getByText('contracts/orders.openapi.yaml', { exact: true }).waitFor();
  await page.getByText('/orders/{id}/cancel', { exact: true }).waitFor();
  await page.getByText('203 run · 0 failed', { exact: true }).waitFor();
  assert.equal(await page.locator('#detail details[open]').count(), 6);
  for (const selector of ['html', '.scroll', '#detail']) {
    assert.ok(await page.locator(selector).evaluate(el => el.scrollWidth <= el.clientWidth), selector + ' overflows');
  }
});
