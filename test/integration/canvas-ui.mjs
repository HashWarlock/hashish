// Optional browser suite: node --test test/integration/canvas-ui.mjs
// Requires Playwright and its Chromium build, or CHROMIUM_PATH to a local browser.
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';
import test from 'node:test';

const { chromium } = createRequire(import.meta.url)('playwright');
const assets = new URL('../../hashish/internal/canvas/', import.meta.url);
const secret = '1'.repeat(64);
const origin = 'http://127.0.0.1:12345';
const digest = hex => 'sha256:' + hex.repeat(64);
const card = id => `.product-node[data-product="${id}"]`;
const dispatch = card('dispatch'), returns = card('returns');
let browser;
test.before(async () => { browser = await chromium.launch({ executablePath: process.env.CHROMIUM_PATH }); });
test.after(() => browser?.close());

// Intercept all requests. Exercise the actual embedded UI, with no listener,
// credential cache or writes to the operator's local product directories.
async function openMap(t, { editable = true, mobile = false, prepare } = {}) {
  const page = await browser.newPage(mobile ?
    { viewport: { width: 390, height: 844 }, isMobile: true, hasTouch: true } :
    { viewport: { width: 1360, height: 880 } });
  t.after(() => page.close());
  page.setDefaultTimeout(5000);
  const errors = [], writes = [];
  page.on('pageerror', error => errors.push(error.message));
  page.on('console', m => {
    if (m.type() === 'error' && /Content Security Policy/i.test(m.text())) errors.push(m.text());
  });
  t.after(() => assert.deepEqual(errors, []));
  const products = ['dispatch', 'returns'].map((id, i) => ({
    id, name: i ? 'Returns' : 'Dispatch', owner: 'Asha', description: 'Parcel service',
    catalogDigest: digest('a'), discussionDigest: digest('b'), user: digest('c'), comments: [],
    permissions: editable ? ['map.view', 'map.comment', 'map.layout'] : ['map.view'],
    // The product node need not be the first catalog record.
    nodes: [
      { id: 'component:queue', title: 'Queue', kind: 'component', hash: digest('d') },
      { id: 'product:' + id, title: id, kind: 'product', hash: digest(i ? 'e' : 'f') },
    ],
  }));
  const index = { root: digest('0'), total: 0, matched: 0, items: [] };
  prepare?.(products, index);
  const layout = { editable, connections: [], positions: [
    { id: 'dispatch', x: 0, y: 0 }, { id: 'returns', x: 450, y: 100 },
  ] };
  await page.route('**/*', async route => {
    const req = route.request(), url = new URL(req.url());
    if (url.origin !== origin) return route.abort();
    if (['/', '/app.js', '/freeform.js', '/app.css'].includes(url.pathname)) {
      return route.fulfill({
        path: fileURLToPath(new URL(url.pathname.slice(1) || 'index.html', assets)),
        headers: { 'Content-Security-Policy': "default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self'; img-src 'self'" },
      });
    }
    if (url.pathname !== '/api' || req.headers()['x-hashish-map'] !== secret) return route.abort();
    const request = req.postDataJSON(), { tool, args, product } = request;
    if (tool === 'map.view') return route.fulfill({ json: { products, index, layout } });
    writes.push(request);
    if (editable && tool === 'map.layout' && Object.keys(request).length === 2) {
      const { action, id, x, y, from, to } = args;
      if (action === 'move') layout.positions = layout.positions.map(p => p.id === id ? { id, x, y } : p);
      if (action === 'connect') layout.connections.push({ from, to });
      if (action === 'disconnect') layout.connections = [];
      return route.fulfill({ json: layout });
    }
    if (editable && tool === 'map.comment') {
      const p = products.find(p => p.id === product);
      p.comments.push({ ...args, status: 'pending', replyTo: '', actor: 'mapper@' + p.user, at: new Date().toISOString() });
      p.discussionDigest = digest('1');
      return route.fulfill({ json: { id: args.id, status: 'pending' } });
    }
    return route.fulfill({ status: 403, json: { error: 'Denied' } });
  });
  async function open() {
    // A fresh navigation needs the original secret, removed by the app on load.
    await page.goto('about:blank');
    await page.goto(origin + '/#' + secret);
    await page.locator(dispatch).waitFor();
    assert.equal(page.url(), origin + '/');
  }
  await open();
  return { page, writes, open };
}

async function center(locator) {
  const { x, y, width, height } = await locator.boundingBox();
  return { x: x + width / 2, y: y + height / 2 };
}

async function drag(page, from, to) {
  await page.mouse.move(from.x, from.y);
  await page.mouse.down();
  await page.mouse.move(to.x, to.y, { steps: 10 });
  await page.mouse.up();
}

test('dropping from the product tray places the existing node at the pointer', async t => {
  const { page, writes } = await openMap(t);
  await page.locator('.tray-toggle').click();
  const tray = page.locator('[data-item="dispatch"]');
  const middle = await center(page.locator('.viewport'));
  const dest = { x: middle.x - 120, y: middle.y + 180 };
  const moved = page.waitForResponse(origin + '/api');
  await drag(page, await center(tray), dest);
  await moved;
  await page.locator('.tray').waitFor({ state: 'hidden' });
  assert.equal(writes.length, 1);
  assert.equal(writes[0].args.id, 'dispatch');
  assert.equal(writes[0].args.action, 'move');
  const point = await center(page.locator(dispatch));
  assert.ok(Math.hypot(point.x - dest.x, point.y - dest.y) < 2);
});

test('drag, connect, reopen a shared layout, then remove the connection', async t => {
  const { page, writes, open } = await openMap(t);
  const main = page.locator(dispatch + ' .node-main');
  const start = await center(main);
  const moved = page.waitForResponse(origin + '/api');
  await drag(page, start, { x: start.x + 42, y: start.y + 60 });
  await moved;
  const [move] = writes;
  const { x, y } = move.args;
  assert.deepEqual(move, { tool: 'map.layout', args: { action: 'move', id: 'dispatch', x, y } });
  assert.ok(Number.isInteger(x) && x > 0 && Number.isInteger(y) && y > 0);
  await page.locator('main:not([inert])').waitFor();
  const other = page.locator(returns + ' .node-main');
  const connected = page.waitForResponse(origin + '/api');
  await drag(page, await center(page.locator(dispatch + ' .port').first()), await center(other));
  await connected;
  const edge = page.locator('path.edge-hit');
  await edge.waitFor();
  assert.deepEqual(writes[1].args, { action: 'connect', from: 'dispatch', to: 'returns' });
  await open();
  await edge.waitFor();
  // The camera may recenter on load. Compare relative offsets in the same scene.
  const a = await center(main), b = await center(other);
  const slope = (100 - y) / (450 - x);
  assert.ok(Math.abs((b.y - a.y) / (b.x - a.x) - slope) < 0.01);
  // Hit the actual line, away from its central button.
  const point = await edge.evaluate(path => {
    const { x, y } = path.getPointAtLength(path.getTotalLength() / 4).matrixTransform(path.getScreenCTM());
    return { x, y };
  });
  await page.mouse.click(point.x, point.y);
  await page.locator('.edge-remove').click();
  await edge.waitFor({ state: 'detached' });
  assert.deepEqual(writes.map(r => r.args.action), ['move', 'connect', 'disconnect']);
  assert.deepEqual([writes[2].args.from, writes[2].args.to].sort(), ['dispatch', 'returns']);
});

test('a denied move restores the last authorized position', async t => {
  const { page } = await openMap(t);
  const main = page.locator(dispatch + ' .node-main');
  const start = await center(main);
  const before = await center(page.locator(returns + ' .node-main'));
  await page.route(origin + '/api', route => route.request().postDataJSON().tool === 'map.layout'
    ? route.fulfill({ status: 403, json: { error: 'No layout access' } })
    : route.fallback());
  await drag(page, start, { x: start.x + 80, y: start.y - 30 });
  await page.getByText(/No layout access/).waitFor();
  // The error banner shifts both products by the same amount.
  const a = await center(main), b = await center(page.locator(returns + ' .node-main'));
  assert.equal(a.x - b.x, start.x - before.x);
  assert.equal(a.y - b.y, start.y - before.y);
});

test('cancel a drag, nudge a product and connect by selecting endpoints', async t => {
  const { page, writes } = await openMap(t);
  const main = page.locator(dispatch + ' .node-main');
  const start = await center(main);
  await page.mouse.move(start.x,start.y);
  await page.mouse.down();
  await page.mouse.move(start.x + 80,start.y + 20);
  await page.keyboard.press('Escape');
  await page.mouse.up();
  assert.deepEqual(await center(main),start);
  assert.equal(writes.length,0);
  const saved = page.waitForResponse(origin + '/api');
  await main.press('ArrowDown');
  await saved;
  await page.locator('main:not([inert])').waitFor();
  assert.deepEqual(writes[0].args,{ action:'move', id:'dispatch', x:0, y:10 });
  await page.getByRole('button',{name:'Connect',exact:true}).click();
  await main.click();
  await page.locator(returns + ' .node-main').click();
  await page.locator('.edge-mark').waitFor();
  assert.deepEqual(writes[1].args,{ action:'connect', from:'dispatch', to:'returns' });
  await page.locator('.edge-mark').click();
  await page.keyboard.press('Delete');
  await page.locator('.edge-mark').waitFor({ state:'detached' });
  assert.equal(writes[2].args.action,'disconnect');
});

test('touch interaction posts a comment against the tapped product and its revision', async t => {
  const { page, writes } = await openMap(t, { mobile: true });
  await page.locator(returns + ' .node-comments').tap();
  const message = 'Can <ops> review missed pickups?';
  await page.locator('#message').fill(message);
  await page.getByRole('button', { name: 'Post comment', exact: true }).tap();
  await page.getByText(message, { exact: true }).first().waitFor();
  assert.equal(writes.length, 1);
  const [{ tool, product, args }] = writes;
  assert.equal(tool, 'map.comment');
  assert.equal(product, 'returns');
  assert.equal(args.target, 'product:returns');
  assert.equal(args.hash, digest('e'));
  assert.equal(args.message, message);
  assert.match(args.id, /^[0-9a-f-]{36}$/);
  assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
});

test('view-only users can inspect discussions without editing the layout', async t => {
  const { page, writes } = await openMap(t, { editable: false });
  const main = page.locator(dispatch + ' .node-main');
  const start = await center(main);
  await drag(page, start, { x: start.x + 40, y: start.y + 30 });
  assert.equal(await page.locator('.port:visible:enabled').count(), 0);
  assert.equal(await page.locator('aside').isVisible(), false);
  await page.locator(returns + ' .node-comments').click();
  await page.getByText('No comments on this record yet.').waitFor();
  assert.equal(await page.locator('#message').count(), 0);
  assert.deepEqual(writes, []);

  // A revoked read must discard the open thread and canvas together.
  await page.route(origin + '/api', route => route.fulfill({ status: 403, json: { error: 'Revoked' } }));
  await page.locator('#refresh').click();
  await page.getByText(/Revoked/).waitFor();
  assert.equal(await page.locator('.product-node, #inspector > *').count(), 0);
});

function withDetails([product], index) {
  product.permissions.push('case.get', 'context.get');
  product.profile = { portfolio: 'Freight', lifecycle: 'Pilot', supportTeam: 'Parcel support' };
  product.capabilities = { agents: [{ name: 'mapper', skills: [
    { name: 'brief', tools: ['context.build'] }, { name: 'read', tools: ['context.get'] },
  ] }] };
  product.nodes.push(
    { id: 'chat:delivery', kind: 'chat', title: '#delivery', provider: 'Slack',
      url: 'https://example.org/channel/ops', hash: digest('7') },
    { id: 'designSpace:studio', kind: 'designSpace', title: 'Prototype', provider: 'Figma',
      url: 'javascript:alert(1)', hash: digest('8') },
    { id: 'document:sad', kind: 'document', title: 'Architecture', designRole: 'sad', hash: digest('1') },
    { id: 'trait:hosted', kind: 'trait', title: 'Managed runtime', rules: ['deployment'], hash: digest('2') },
    { id: 'rule:deployment', kind: 'rule', title: 'Describe the runtime.', hash: digest('3') },
  );
  index.matched = index.total = 1;
  index.items = [{ id: 'q', product: 'dispatch', title: 'Rotate support?', status: 'open',
    links: ['component:queue'], revision: digest('4'), observations: [], messageLog: [] }];
}

test('product details show scoped records, permitted skills, cases and revision-specific discussion', async t => {
  const { page, writes } = await openMap(t, { prepare: withDetails });
  await page.locator(dispatch + ' .node-main').click();
  const summary = name => page.locator('[data-section="' + name + '"] summary');
  await summary('profile').click();
  await page.getByText('Parcel support').waitFor();
  await summary('design').click();
  await page.getByText('Solution architecture').waitFor();
  assert.equal(await page.locator('[data-section="design"] a').count(), 0);
  await summary('standards').click();
  await page.getByText('Activates deployment').waitFor();
  await page.getByText('Describe the runtime.').waitFor();
  await summary('agents').click();
  await page.getByText('context.build').waitFor();
  assert.equal(await page.locator('.skill-matrix button').count(), 0);
  await summary('cases').click();
  await page.locator('.case-link').click();
  await page.getByText('Case log').waitFor();
  await page.getByText('All cases').click();
  await page.locator('#inspector .case').waitFor();
  await page.locator('#overview').click();
  await summary('chats').click();
  const link = page.locator('.space-link');
  assert.equal(await link.getAttribute('href'), 'https://example.org/channel/ops');
  assert.equal(await link.getAttribute('rel'), 'noopener noreferrer');
  await page.getByRole('button', { name: 'Discuss #delivery' }).click();
  await page.locator('#message').fill('Confirm the owner.');
  await page.getByText('Post comment', { exact:true }).click();
  await page.getByText('Confirm the owner.').waitFor();
  assert.equal(writes.length, 1);
  assert.equal(writes[0].product, 'dispatch');
  assert.equal(writes[0].args.target, 'chat:delivery');
  assert.equal(writes[0].args.hash, digest('7'));
  await page.locator('#close-panel').click();
  await page.locator(returns + ' .node-main').click();
  assert.equal(await summary('cases').count(), 0);
  assert.equal(await page.locator('#inspector a,.skill-matrix').count(), 0);
  await summary('chats').click();
  await page.getByText(/No chats linked in this product/).waitFor();
});

test('touch users can inspect a component, discuss it and return to the overview', async t => {
  const { page } = await openMap(t, { mobile: true, prepare: withDetails });
  await page.locator(dispatch + ' .node-main').tap();
  await page.locator('[data-section="components"] summary').tap();
  await page.getByRole('button', { name:'Discuss Queue' }).tap();
  assert.equal(await page.locator('#inspector select').inputValue(), 'component:queue');
  await page.locator('#overview').tap();
  await page.getByRole('button', { name:'Discuss Queue' }).waitFor();
  assert.ok(await page.locator('aside').evaluate(el => el.scrollWidth <= el.clientWidth));
});
