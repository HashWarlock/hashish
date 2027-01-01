// Run the browser suite with npm test --prefix test/integration.
// Requires Playwright and its Chromium build, or CHROMIUM_PATH to a local browser.
import assert from 'node:assert/strict';
import { createHash, randomUUID } from 'node:crypto';
import { createRequire } from 'node:module';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import test from 'node:test';
import {registerRoomAccessTests, screenReader} from './room-accessibility.mjs';
import {registerFileTransfers} from './lifecycle-transfers.mjs';
import {registerPageSlotTests} from './page-slots.mjs';
import {registerFacetTests} from './registered-facets.mjs';

const { chromium, firefox, webkit } = createRequire(import.meta.url)('playwright');
// Only the portable phone tests run in WebKit. Orca and the Chromium
// accessibility tree assertions require a Chromium connection.
const pageFirefox = !screenReader && process.env.HASHISH_PAGE_FIREFOX === '1';
const phoneWebKit = !screenReader && process.env.HASHISH_ROOM_WEBKIT === '1';
const assets = new URL('../../hashish/internal/canvas/', import.meta.url);
const secret = '1'.repeat(64);
const origin = 'http://127.0.0.1:12345';
const digest = hex => 'sha256:' + hex.repeat(64);
const card = id => `.product-node[data-product="${id}"]`;
const dispatch = card('dispatch'), returns = card('returns');
let browser;
test.before(async () => {
  browser = phoneWebKit ? await webkit.launch({executablePath:webkit.executablePath()}) :
    pageFirefox ? await firefox.launch({executablePath:firefox.executablePath()}) : await chromium.launch({
    executablePath: process.env.CHROMIUM_PATH,
    ...(screenReader ? {headless:false, slowMo:85, args:['--force-renderer-accessibility=complete']} : {})
  });
});
test.after(() => browser?.close());

// Intercept all requests. Exercise the actual embedded UI, with no listener,
// credential cache or writes to the operator's local product directories.
async function openMap(t, { editable = true, mobile = false, prepare, roomWorkers, personalDetail, presentation, facet } = {}) {
  const page = await browser.newPage(mobile ?
    { viewport: { width: 390, height: 844 }, isMobile: !pageFirefox, hasTouch: true } :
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
    { id: 'dispatch', x: 0, y: 0, revision: 1 }, { id: 'returns', x: 450, y: 100, revision: 1 },
  ] };
  const choices = facet ? [facet].flat() : [];
  let sessionKey = secret;
  await page.route('**/*', async route => {
    const req = route.request(), url = new URL(req.url());
    if (url.origin !== origin) return route.abort();
    if (url.pathname.startsWith('/facets/') && choices.length) {
      const facet=choices.find(f=>f.entry.url===url.pathname);
      assert.ok(facet);
      assert.equal(url.search,'');
      assert.equal(req.headers()['x-hashish-map'],undefined);
      facet.count++;
      if (facet.wait) await facet.wait;
      if (facet.fail) return route.abort();
      return route.fulfill({body:facet.script,contentType:'text/javascript'});
    }
    if (['/', '/app.js', '/freeform.js', '/vroom.js', '/app.css',
      '/dashboard.js', '/dashboard-native.js', '/dashboard.css'].includes(url.pathname)) {
      const bundle = {
        '/app.js':['apps.js','sheets.js','slots.js','facets.js','app.js'],
        '/dashboard.js':['tiling.js','dashboard.js'],
        '/dashboard-native.js':['tabs.js','tab-groups.js','dashboard-tabs.js','dashboard-native.js'],
        '/vroom.js':['session.js','mentions.js','files.js','transfers.js','prompt.js','composer.js','reviews.js','viewport.js','reader.js','vroom.js'],
      }[url.pathname];
      return route.fulfill({
        ...(bundle
          ? {body:bundle.map(name=>readFileSync(new URL(name,assets),'utf8')
              .replace('/*@approved*/[]',JSON.stringify(choices.map(f=>f.entry)))).join('\n'),contentType:'text/javascript'}
          : {path:fileURLToPath(new URL(url.pathname.slice(1) || 'index.html', assets))}),
        headers: { 'Content-Security-Policy': "default-src 'none'; script-src 'self' 'wasm-unsafe-eval'; style-src 'self'; connect-src 'self'; img-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'" },
      });
    }
    if (url.pathname !== '/api' || req.headers()['x-hashish-map'] !== sessionKey) return route.abort();
    const request = req.postDataJSON(), { tool, args, product } = request;
    if (tool === 'map.view') return route.fulfill({ json: { products, index, layout, roomWorkers, personalDetail, presentation } });
    writes.push(request);
    if (editable && tool === 'map.layout' && Object.keys(request).length === 2) {
      const { action, id, x, y, from, to } = args;
      const prior = action === 'move' ? layout.positions.find(p => p.id === id)
        : [...layout.connections,...(layout.removed || [])].find(e => [e.from,e.to].includes(from) && [e.from,e.to].includes(to));
      if (args.revision !== (prior?.revision ?? 0)) return route.fulfill({ status: 409, json: { error: 'Changed' } });
      const revision = args.revision + 1;
      if (action === 'move') layout.positions = layout.positions.map(p => p.id === id ? { id, x, y, revision } : p);
      if (action === 'connect') { layout.connections.push({ from, to, revision }); delete layout.removed; }
      if (action === 'disconnect') { layout.connections = []; layout.removed = [{from,to,revision}]; }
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
  async function open(key = secret) {
    // A fresh navigation needs the original secret, removed by the app on load.
    await page.goto('about:blank');
    sessionKey = key;
    await page.goto(origin + '/#' + key,choices.some(f=>f.wait) ? {waitUntil:'domcontentloaded'} : {});
    await page.locator(card(products[0].id)).waitFor();
    assert.equal(page.url(), origin + '/');
  }
  if (personalDetail) await page.clock.install();
  await open();
  return { page, writes, open, layout };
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
  assert.deepEqual(move, { tool: 'map.layout', args: { action: 'move', id: 'dispatch', x, y, revision: 1 } });
  assert.ok(Number.isInteger(x) && x > 0 && Number.isInteger(y) && y > 0);
  await page.locator('main:not([inert])').waitFor();
  const other = page.locator(returns + ' .node-main');
  const connected = page.waitForResponse(origin + '/api');
  await drag(page, await center(page.locator(dispatch + ' .port').first()), await center(other));
  await connected;
  const edge = page.locator('path.edge-hit');
  await edge.waitFor();
  assert.deepEqual(writes[1].args, { action: 'connect', from: 'dispatch', to: 'returns', revision: 0 });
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

test('a stale map gesture refreshes once and waits for an explicit retry', async t => {
  const { page, writes, layout, open } = await openMap(t);
  const main = page.locator(dispatch + ' .node-main');
  const other = page.locator(returns + ' .node-main');
  const ready = () => page.locator('main:not([inert])').waitFor();
  const connect = async () => {
    await page.getByRole('button',{name:'Connect',exact:true}).click();
    await other.click();
    await main.click();
  };
  // Another signed-in editor changed the card while the client was idle.
  Object.assign(layout.positions[0],{x:50,y:60,revision:2});
  await main.press('ArrowRight');
  await page.getByText(/This card changed in another session/).waitFor();
  assert.deepEqual(writes.map(r=>r.args.revision),[1]);
  assert.equal(await main.evaluate(el=>el===document.activeElement),true);
  await page.keyboard.press('ArrowDown');
  await ready();
  assert.deepEqual(writes[1].args,{action:'move',id:'dispatch',x:50,y:70,revision:2});
  // The same two endpoints were connected and disconnected while idle.
  layout.removed = [{from:'dispatch',to:'returns',revision:2}];
  await connect();
  await page.getByText(/This connection changed in another session/).waitFor();
  assert.deepEqual(writes.map(r=>r.args.revision),[1,2,0]);
  await connect();
  await page.locator('.edge-mark').waitFor();
  assert.equal(writes[3].args.revision,2);
  await open();
  layout.connections[0].revision = 5;
  await page.locator('.edge-mark').click();
  await page.keyboard.press('Delete');
  await page.getByText(/This connection changed in another session/).waitFor();
  await page.locator('.edge-mark').click();
  await page.keyboard.press('Delete');
  await page.locator('.edge-mark').waitFor({state:'detached'});
  assert.deepEqual(writes.map(r=>r.args.revision),[1,2,0,2,3,5]);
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
  assert.deepEqual(writes[0].args,{ action:'move', id:'dispatch', x:0, y:10, revision:1 });
  await page.getByRole('button',{name:'Connect',exact:true}).click();
  await main.click();
  await page.locator(returns + ' .node-main').click();
  await page.locator('.edge-mark').waitFor();
  assert.deepEqual(writes[1].args,{ action:'connect', from:'dispatch', to:'returns', revision:0 });
  await page.locator('.edge-mark').click();
  await page.keyboard.press('Delete');
  await page.locator('.edge-mark').waitFor({ state:'detached' });
  assert.equal(writes[2].args.action,'disconnect');
  assert.equal(writes[2].args.revision,1);
});

test('pending reply keeps its dialog through Escape and can be retried after refusal', async t => {
  const {page,writes}=await openMap(t);
  await page.locator(returns + ' .node-comments').click();
  await page.locator('#message').fill('Who reviews this?');
  await page.getByRole('button',{name:'Post comment',exact:true}).click();
  await page.getByRole('button',{name:'Reply',exact:true}).click();
  const dialog=page.locator('dialog[open]');
  await dialog.locator('[name=message]').fill('The product owner.');
  let resume;
  const gate=new Promise(resolve=>{resume=resolve});
  let calls=0;
  await page.route(origin+'/api',async route=>{
    const {tool,args}=route.request().postDataJSON();
    if(tool!=='map.comment'||!args.replyTo)return route.fallback();
    calls++;
    if(calls!==1)return route.fallback();
    await gate;
    await route.fulfill({status:409,json:{error:'Changed'}});
  });
  const send=dialog.getByRole('button',{name:'Post reply'});
  try{
    await send.click();
    await page.locator('dialog[open][inert]').waitFor();
    await page.keyboard.press('Escape');
    assert.equal(await dialog.count(),1);
    assert.equal(await dialog.evaluate(el=>el.dispatchEvent(new Event('cancel',{cancelable:true}))),false);
    await dialog.locator('#dismiss').dispatchEvent('click');
    assert.equal(await dialog.count(),1);
  }finally{resume()}
  await page.getByText('Changed',{exact:true}).first().waitFor();
  assert.equal(await dialog.locator('[name=message]').inputValue(),'The product owner.');
  await send.click();
  await dialog.waitFor({state:'hidden'});
  assert.equal(calls,2);
  assert.equal(writes.length,2);
  assert.equal(writes[1].args.replyTo,writes[0].args.id);
  await page.getByRole('button',{name:'Reply',exact:true}).first().click();
  await page.keyboard.press('Escape');
  await dialog.waitFor({state:'hidden'});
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

for (const mobile of [false,true]) {
  test('product page history, fallback and revoked access on '+(mobile ? 'phone' : 'desktop'),async t => {
    let product;
    const {page,writes} = await openMap(t,{mobile,prepare:products => {
      product = products[0];
      product.permissions.push('vroom.read');
      product.vrooms = [];
      product.pageComponents = [
        {plugin:'activity',title:'Activity',lines:['Private event detail']},
        {plugin:'release',title:'Release',lines:['Ready for review']},
        {plugin:'pi.context',title:'Context',lines:['Hidden data']},
      ];
    }});
    const press = target => mobile ? target.tap() : target.click();
    await press(page.locator(dispatch+' .node-main'));
    const host = page.locator('#inspector .product-pages');
    const launch = name => host.getByRole('button',{name:'Open page · '+name,exact:true});
    const chosen = name => host.locator('.page-focus').filter({hasText:name});
    const step = async direction => {
      const read = page.waitForResponse(r=>r.url()===origin+'/api' && r.request().postDataJSON().tool==='map.view');
      await page.evaluate(d=>history.go(d),direction);
      assert.equal((await read).status(),200);
      await page.waitForFunction(()=>!document.querySelector('main').inert);
    };
    const count = () => page.evaluate(()=>history.length);
    const before = await count();
    await press(launch('Activity'));
    await chosen('Activity').waitFor();
    assert.equal(await host.locator('.page-tile').allTextContents().then(v=>v.join()),'Release');
    assert.equal(await count(),before+1);
    assert.ok(await host.locator('.page-focus').evaluate(el=>el===document.activeElement));
    const token = await page.evaluate(()=>history.state);
    assert.deepEqual(Object.keys(token),['productPage']);
    assert.match(token.productPage,/^[0-9a-f-]{36}$/);
    assert.equal(page.url(),origin+'/');
    await press(host.locator('.page-tile'));
    await chosen('Release').waitFor();
    assert.equal(await count(),before+2);
    await step(-1);
    await chosen('Activity').waitFor();
    await step(1);
    await chosen('Release').waitFor();
    product.pageComponents.shift();
    await step(-1);
    const fallback = host.getByRole('button',{name:'Open default view'});
    await fallback.waitFor();
    assert.ok((await host.innerText()).includes("This app can't show Dispatch."));
    assert.doesNotMatch(await host.innerText(),/Private event|Hidden data|Activity/);
    if (mobile) assert.ok((await fallback.boundingBox()).height >= 48);
    const length = await count();
    await press(fallback);
    await launch('Release').waitFor();
    assert.equal(await count(),length);
    assert.equal(await page.evaluate(()=>history.state),null);
    assert.equal(await host.locator('.page-unavailable').count(),0);
    await press(launch('Release'));
    await chosen('Release').waitFor();
    product.permissions = ['map.view'];
    await page.locator('#refresh').click();
    await host.waitFor({state:'detached'});
    assert.doesNotMatch(await page.locator('#inspector').innerText(),/Ready for review|Hidden data/);
    assert.equal(await page.evaluate(()=>history.state),null);
    assert.equal(writes.length,0);
  });
}

test('product page history restores each inspector offset after a fresh authorized read',async t => {
  const {page,writes} = await openMap(t,{prepare:products => {
    const product = products[0];
    product.permissions.push('vroom.read');
    product.vrooms = [];
    product.pageComponents = ['Activity','Release'].map(title => ({
      plugin:title.toLowerCase(),title,lines:Array.from({length:80},(_,i) => title+' row '+i),
    }));
  }});
  await page.locator(dispatch+' .node-main').click();
  const host = page.locator('#inspector .product-pages');
  await host.locator('.page-launch').first().evaluate(el => el.click());
  await host.locator('.page-focus').filter({hasText:'Activity'}).waitFor();
  const move = y => page.locator('aside').evaluate((el,y) => {
    el.scrollTop = y;
    return el.scrollTop;
  },y);
  assert.equal(await move(835),835);
  await host.locator('.page-tile').evaluate(el => el.click());
  await host.locator('.page-focus').filter({hasText:'Release'}).waitFor();
  assert.equal(await move(357),357);
  for (const [direction,title,position] of [[-1,'Activity',835],[1,'Release',357]]) {
    const read = page.waitForResponse(r=>r.url()===origin+'/api' && r.request().postDataJSON().tool==='map.view');
    await page.evaluate(d=>history.go(d),direction);
    assert.equal((await read).status(),200);
    await host.locator('.page-focus').filter({hasText:title}).waitFor();
    assert.equal(await page.locator('aside').evaluate(el=>el.scrollTop),position);
    assert.ok(await host.locator('.page-focus').evaluate(el=>el===document.activeElement));
    assert.deepEqual(await page.evaluate(()=>Object.keys(history.state)),['productPage']);
    assert.equal(await page.evaluate(()=>sessionStorage.getItem('vroom.scroll')),null);
  }
  assert.equal(writes.length,0);
});

test('product page history cannot be replayed into another account or product',async t => {
  let account;
  const {page,writes} = await openMap(t,{prepare:products => {
    account=products[0];
    for (const p of products) {
      p.permissions.push('vroom.read');
      p.pageComponents=[{plugin:'activity',title:'Activity',lines:[p.name+' only']}];
    }
  }});
  await page.locator(dispatch+' .node-main').click();
  const launch=page.locator('#inspector .page-launch');
  await launch.click();
  const token=await page.evaluate(()=>history.state);
  await page.locator('#close-panel').click();
  await page.locator(returns+' .node-main').click();
  await launch.waitFor();
  assert.equal(await page.locator('#inspector .page-focus').count(),0);
  assert.doesNotMatch(await page.locator('#inspector').innerText(),/Dispatch only/);
  await page.locator('#close-panel').click();
  await page.locator(dispatch+' .node-main').click();
  await launch.click();
  account.user=digest('e');
  account.pageComponents=[{plugin:'activity',title:'Activity',lines:['New account']}];
  await page.locator('#refresh').click();
  // Switching identities retires the whole inspector before the next scope opens.
  await page.locator("aside").waitFor({state:"hidden"});
  assert.equal(await page.evaluate(()=>history.state),null);
  await page.locator(dispatch+" .node-main").click();
  await launch.waitFor();
  await page.evaluate(state=>window.dispatchEvent(new PopStateEvent('popstate',{state})),token);
  await page.waitForFunction(()=>!document.querySelector('main').inert);
  await launch.waitFor();
  assert.doesNotMatch(await page.locator('#inspector').innerText(),/Dispatch only/);
  assert.equal(await page.locator('#inspector .page-focus').count(),0);
  assert.equal(writes.length,0);
});

test('product page history searches only authorized alternative app titles',async t => {
  const {page,writes}=await openMap(t,{prepare:products=>{
    const product=products[0];
    product.permissions.push('vroom.read');
    product.pageComponents=['Overview','Café des Arts','Release Notes','Service ０２','Calendar','People','A test','Billing'].map(
      (title,i)=>({title,plugin:'demo.'+i,lines:['Private content '+i]}));
    product.pageComponents.push({plugin:'pi.context',title:'Forbidden title',lines:['Secret']});
  }});
  await page.locator(dispatch+' .node-main').click();
  await page.getByRole('button',{name:'Open page · Overview',exact:true}).click();
  const search=page.getByRole('searchbox',{name:'Search apps'});
  const shown=()=>page.locator('#inspector .page-tile:visible').allTextContents();
  await search.waitFor();
  assert.equal((await shown()).length,7);
  for(const [query,titles] of [['ar cafe',['Café des Arts']],['02 ser',['Service ０２']],['private',[]],['forbidden',[]],['relea',['Release Notes']]]) {
    await search.fill(query);
    assert.deepEqual(await shown(),titles);
  }
  await page.locator('#inspector .page-tile:visible').click();
  await page.locator('#inspector .page-focus').filter({hasText:'Release Notes'}).waitFor();
  assert.equal(await search.inputValue(),'');
  assert.doesNotMatch(await page.locator('.product-pages').innerText(),/Private content 1|Secret|Forbidden/);
  assert.equal(writes.length,0);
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

// Keep room transcripts out of map.view. The mock intentionally uses the
// same stale-write and lost-response paths as a second signed-in product user.
async function openVroom(t, mobile = false, providers = [], worker, personalDetail, presentation) {
  return roomFixture(t, {mobile,providers,worker,personalDetail,presentation});
}

registerRoomAccessTests(roomFixture);

async function roomFixture(t, {mobile,providers = [],worker,personalDetail,presentation,create}) {
  let product;
  const { page, open } = await openMap(t, { mobile, personalDetail, presentation, roomWorkers: worker ? true : undefined, prepare: products => {
    product = products[0];
    product.permissions.push('case.get','vroom.read','vroom.write','vroom.context','vroom.run','vroom.stats');
    if (providers.length) product.permissions.push('vroom.generate');
    product.providers = providers;
    product.capabilities = {agents:[{name:'mapper',skills:[]}]};
    product.vrooms = [];
  } });
  if (worker) await page.clock.install();
  const calls = [], rooms = new Map();
  const usage = {responses:0,inputTokens:0,outputTokens:0};
  const stats = {operations:[{action:'vroom.read',completed:12,failure:2,denied:0,p50Ms:3,p95Ms:10,p99Ms:11}]};
  const actor = 'mapper@' + product.user;
  const approved = ({provider,modelId,thinkingLevel,runThinkingLevel}) => product.providers.some(p => {
    if (p.name !== provider || (p.modelIds ? !p.modelIds.includes(modelId) : modelId !== undefined)) return false;
    if (!p.thinkingLevels) return thinkingLevel === undefined && runThinkingLevel === undefined;
    const offered = p.thinkingLevels[modelId], asked = thinkingNames.indexOf(thinkingLevel);
    return asked >= 0 && offered?.length &&
      runThinkingLevel === (offered.find(name => thinkingNames.indexOf(name) >= asked) || offered.at(-1));
  });
  function clearSleep(task) {
    delete task.wakeAt;
    delete task.waitForRelease;
    delete task.released;
  }
  const add = (room, args) => {
    const at = new Date().toISOString();
    room.updatedAt = at;
    room.revision++;
    if (args.title) room.title = args.title;
    if (['message','generate','respond'].includes(args.action) && args.message) room.messageCount++;
    if (args.action === 'archive') room.archived = true;
    if (args.action === 'restore') room.archived = false;
    if (['pin','unpin'].includes(args.action)) room.pins = room.pins.filter(pin => pin.target !== args.target);
    if (args.action === 'pin') room.pins.push({ target:args.target, hash:args.hash });
    if (args.action === 'reset') {
      room.pins = [];
      room.messageCount = args.message ? 1 : 0;
      room.resetRevision = room.revision;
    }
    if (args.action === 'abort') {
      const task = room.tasks.find(t => t.id === args.taskId);
      task.status = 'aborted';
      clearSleep(task);
      delete task.waitingFor;
    }
    room.activeTasks = room.tasks.filter(t => ['pending','running','sleeping'].includes(t.status)).length;
    room.pinCount = room.pins.length;
    room.entries.push({ ...args, actor, at, revision: room.revision });
    product.vrooms = [...rooms.values()].map(({entries, pins, tasks, defaultProvider, defaultModelId,
      defaultThinkingLevel, defaultRunThinkingLevel, providerUnavailable, suggestedModel, suggestionSource, promptCaches, ...summary}) => summary);
  };
  await page.route(origin + '/api', async route => {
    const request = route.request().postDataJSON();
    const { tool, args } = request;
    if (!tool.startsWith('vroom.')) return route.fallback();
    calls.push(request);
    const json = value => route.fulfill({json:value});
    const deny = () => route.fulfill({status:403,json:{error:'Vroom request declined'}});
    if (worker && tool === 'vroom.worker') {
      const result = await worker(args);
      return result ? json(result) : deny();
    }
    if (request.product !== product.id || !product.permissions.includes(tool)) return deny();
    if (tool === 'vroom.stats') return json({product:product.id,usage,
      usageByModel:{models:usage.responses ? [{provider:'worker.operations',model:'fixture-model',...usage}] : [],
        unattributed:{responses:0,inputTokens:0,outputTokens:0}},
      storage:{objects:1,commits:4,versions:12,liveBytes:1024,storedBytes:2048},...stats});
    if (['create','fork'].includes(args.action) && !rooms.has(args.id)) {
      rooms.set(args.id,{id:args.id, product:product.id, archived:false, pins:[], tasks:[],
        revision:0, messageCount:0, entries:[]});
    }
    const room = rooms.get(args.id);
    if (!room) return deny();
    if (tool === 'vroom.read' && args.providerSetting) {
      const {id,product,revision,archived,defaultProvider,defaultModelId,defaultThinkingLevel,defaultRunThinkingLevel,providerUnavailable,suggestedModel,suggestionSource,promptCaches} = room;
      const modelMatches=args.query===undefined ? undefined : room.modelMatches;
      return json({id,product,revision,archived,defaultProvider,defaultModelId,defaultThinkingLevel,defaultRunThinkingLevel,providerUnavailable,suggestedModel,suggestionSource,promptCaches,modelMatches});
    }
    if (tool === 'vroom.read') return json(room);
    if (tool === 'vroom.run') {
      const task = room.tasks.find(item => item.id === args.taskId);
      if (task.status === 'sleeping') {
        const now = await page.evaluate(() => Date.now());
        if (!task.released && (!task.wakeAt || now < task.wakeAt)) return deny();
        if (task.waitForRelease && !task.released) {
          clearSleep(task);
          Object.assign(task,{status:'failed',reason:'release_expired'});
          add(room,{action:'fail',status:task.status,taskId:task.id,reason:task.reason});
          return json(room);
        }
        const wake = task.released ? 'signal' : 'time';
        clearSleep(task);
        task.status = 'running';
        add(room,{action:'generate',role:'user',provider:task.provider,message:task.prompt,taskId:task.id,wake});
      }
      if (task.waitingFor) {
        if (!task.readyRevision) return deny();
        delete task.waitingFor;
        delete task.readyRevision;
        add(room,{action:'generate',provider:task.provider,message:task.prompt,taskId:task.id,afterTaskId:task.afterTaskId});
      }
      task.status = 'completed';
      task.attempt++;
      if (task.kind === 'generation') {
        task.result = {model:task.modelId || 'fixture-model',inputTokens:40,outputTokens:11};
        usage.responses++;
        usage.inputTokens += task.result.inputTokens;
        usage.outputTokens += task.result.outputTokens;
        add(room,{action:'respond',taskId:task.id,provider:task.provider,model:task.result.model,
          message:'<img src=x> Review alert ownership.'});
        if (task.prompt === 'Lost run') return route.abort();
        return json(room);
      }
      task.result = {digest:digest('b'),bytes:1200,evidenceCount:3,omitted:0};
      add(room,{action:'complete'});
      return json(room);
    }
    if (args.revision !== room.revision) return deny();
    if (tool === 'vroom.write' && args.action === 'set_compaction') {
      const {profile,provider,modelId,thinkingLevel,runThinkingLevel,...entry}=args;
      if (profile) Object.assign(room,{compactionProfile:profile,compactionProvider:provider});
      else { delete room.compactionProfile; delete room.compactionProvider; }
      add(room,entry);
      return json({product:product.id,id:room.id,revision:room.revision,action:args.action,requestId:args.requestId});
    }
    if (tool === 'vroom.write' && args.action === 'set_provider') {
      const {provider,modelId,thinkingLevel,runThinkingLevel,...entry}=args;
      const empty = [modelId,thinkingLevel,runThinkingLevel].every(v=>v===undefined);
      if (room.archived || (provider==='' ? !empty : !approved(args)) ||
          !['vroom.generate','vroom.run'].every(k=>product.permissions.includes(k))) return deny();
      delete room.providerUnavailable;
      if (provider) room.defaultProvider=provider;
      else delete room.defaultProvider;
      if (modelId!==undefined) room.defaultModelId=modelId;
      else delete room.defaultModelId;
      if (thinkingLevel!==undefined) Object.assign(room,{defaultThinkingLevel:thinkingLevel,defaultRunThinkingLevel:runThinkingLevel});
      else {
        delete room.defaultThinkingLevel;
        delete room.defaultRunThinkingLevel;
      }
      add(room,entry);
      return json({product:product.id,id:room.id,revision:room.revision,action:args.action,requestId:args.requestId});
    }
    if (tool === 'vroom.write' && args.action === 'release') {
      const task = room.tasks.find(item => item.id === args.taskId);
      if (task?.actor !== actor || task.status !== 'sleeping' || !task.waitForRelease || task.released ||
          !['vroom.generate','vroom.run'].every(k => product.permissions.includes(k)) ||
          !approved(task) ||
          task.wakeAt && task.wakeAt <= await page.evaluate(() => Date.now())) return deny();
      task.released = true;
      add(room,args);
      return json({id:room.id,revision:room.revision,requestId:args.requestId,taskId:task.id});
    }
    if (tool === 'vroom.generate') {
      if (!approved(args)) return deny();
      const {requestId,provider,modelId,thinkingLevel,runThinkingLevel,prompt,afterTaskId} = args;
      const task = {id:requestId,actor,kind:'generation',provider,prompt,status:'pending',attempt:0};
      if (modelId!==undefined) task.modelId=modelId;
      if (args.attachments) task.attachments=args.attachments;
      if (thinkingLevel!==undefined) Object.assign(task,{thinkingLevel,runThinkingLevel});
      const timing = {};
      if ('wakeAt' in args || 'waitForRelease' in args) {
        if (afterTaskId || ('waitForRelease' in args && args.waitForRelease !== true) ||
            ('wakeAt' in args && (!Number.isSafeInteger(args.wakeAt) || args.wakeAt <= await page.evaluate(() => Date.now())))) return deny();
        if (args.waitForRelease) timing.waitForRelease = true;
        if (args.wakeAt) timing.wakeAt = args.wakeAt;
        Object.assign(task,{status:'sleeping'},timing);
      }
      if (afterTaskId) {
        const previous = room.tasks.find(t => t.id === afterTaskId);
        if (previous?.actor !== actor || previous.provider !== provider || previous.modelId !== modelId ||
            previous.thinkingLevel !== thinkingLevel || previous.runThinkingLevel !== runThinkingLevel ||
            !['pending','running'].includes(previous.status) || room.tasks.some(t => t.waitingFor === afterTaskId)) return deny();
        Object.assign(task,{afterTaskId,waitingFor:afterTaskId});
      }
      room.tasks.push(task);
      add(room,task.status === 'sleeping' ? {action:'hold',provider,requestId,taskId:requestId,...timing} :
        afterTaskId ? {action:'queue',provider,requestId,taskId:requestId,afterTaskId} :
        {action:'generate',provider,message:prompt,requestId,taskId:requestId});
      if (prompt === 'Lost receipt') return route.abort();
      return json({id:room.id,revision:room.revision,requestId,taskId:requestId,afterTaskId});
    }
    if (tool === 'vroom.context') return json({id:room.id,product:room.product,revision:room.revision,
      entries:room.entries.filter(e => e.action === 'message'),evidence:[{title:'Queue',snippet:'Bounded queue'}],
      rules:[],bytes:700,digest:digest('a'),omitted:0,stale:[]});
    if (args.action === 'compact') room.compactedThrough = 2;
    if (args.action === 'submit') room.tasks.push({id:args.requestId,actor,target:args.target,status:'pending',attempt:0});
    add(room,args);
    if (args.message === 'Lost response') return route.abort();
    return json({id:room.id,revision:room.revision,requestId:args.requestId,taskId:args.requestId});
  });
  const btn = name => page.getByRole('button',{name,exact:true});
  const card = page.locator(dispatch + ' .node-main');
  if (create) await create(page,card,btn);
  else {
    await card.click();
    await btn('New Vroom').click();
    await page.getByLabel('Vroom title').fill('Queue reliability');
    await btn('Create Vroom').click();
  }
  await page.locator('.vroom-workspace').waitFor();
  const room = [...rooms.values()][0];
  assert.equal(calls[0].product,'dispatch');
  assert.equal(calls[0].args.revision,0);
  assert.match(room.id,/^[0-9a-f-]{36}$/);
  return { page, open, product, room, rooms, calls, btn, add, stats };
}

// Personal layout requests share the map's authenticated session. Keep
// just the saved preference values in the mock, independent of map.view.
async function dashboardPreferences(page) {
  const requests = [];
  const state = { revision:0, theme:'paper', tiles:[] };
  await page.route(origin + '/api', async route => {
    const req = route.request(), request = req.postDataJSON();
    if (!request.tool.startsWith('dashboard.')) return route.fallback();
    requests.push(request);
    const deny = error => route.fulfill({status:403,json:{error}});
    if (req.method() !== 'POST' || req.headers()['x-hashish-map'] !== secret ||
        Object.keys(request).length !== 2) return deny('Dashboard access denied');
    if (request.tool === 'dashboard.read') return route.fulfill({json:state});
    if (request.tool !== 'dashboard.save') return deny('Invalid tool');
    if (request.args.revision !== state.revision) return deny('Dashboard revision conflict');
    Object.assign(state,request.args,{revision:state.revision + 1});
    return route.fulfill({json:state});
  });
  const tile = id => page.locator('#dashboard-host .tile[data-id="' + id + '"]');
  return {requests,state,tile};
}

test('dashboard saves only personal layout fields and reopens a real room on demand', async t => {
  const {page,room,calls,btn} = await openVroom(t);
  const {requests,state,tile} = await dashboardPreferences(page);
  const id = 'room:dispatch:' + room.id;
  const before = calls.length;
  await btn('Dashboard').click();
  await tile(id).waitFor();
  assert.equal(await page.locator('main > aside:visible,#filters:visible,footer:visible').count(),0);
  assert.deepEqual(requests,[{tool:'dashboard.read',args:{}}]);
  assert.equal(calls.length,before);
  assert.equal(await btn('Panes').getAttribute('aria-pressed'),'true');
  await btn('Grid').click();
  await page.getByText('Saved',{exact:true}).waitFor();
  // Check the policy and disclosure without requesting a microphone or
  // starting browser speech recognition. Browser support is optional.
  const voice = await page.evaluate(() => ({
    secure:window.isSecureContext, allowed:document.featurePolicy?.allowsFeature('microphone'),
    supported:Boolean(window.SpeechRecognition || window.webkitSpeechRecognition),
  }));
  assert.equal(voice.secure,true);
  assert.notEqual(voice.allowed,false);
  if (voice.supported) {
    await btn('Voice input').click();
    await btn('Listen once').waitFor();
    await btn('Close').click();
  }
  const command = page.getByLabel('Dashboard command');
  await command.fill('Only in this open conversation');
  await command.press('Enter');
  await command.press('Escape');
  await tile(id).click();
  await btn('Large').click();
  await page.getByText('Saved',{exact:true}).waitFor();
  assert.equal(state.revision,2);
  assert.deepEqual(state.tiles.find(t => t.id === id),{id,size:'large'});
  assert.deepEqual(requests.at(-1),{tool:'dashboard.save',args:{revision:1,theme:'paper',
    tiles:state.tiles.map(({id,size}) => ({id,size}))}});
  assert.ok(!JSON.stringify(requests).includes(room.title));
  assert.ok(!JSON.stringify(requests).includes('Only in this'));
  await tile(id).press('Enter');
  await btn('Open Vroom').click();
  await page.locator('#vroom-message').waitFor();
  assert.deepEqual(calls.at(-1),{tool:'vroom.read',product:'dispatch',args:{id:room.id}});
  await btn('Dashboard').click();
  await tile(id).waitFor();
  assert.equal(await btn('Grid').getAttribute('aria-pressed'),'true');
  assert.ok(await tile(id).evaluate(el => el.classList.contains('large')));
  assert.equal(await page.getByText('Only in this open conversation').count(),0);
  await tile('product:returns').click();
  await tile('product:returns').press('Enter');
  await btn('Open product').click();
  await page.locator('#summary').getByText('Returns',{exact:true}).waitFor();
  assert.equal(await page.locator('#dashboard-host').count(),0);
});

test('dashboard names matching metrics by product in panes, details and Grid', async t => {
  const {page} = await openMap(t);
  const {state} = await dashboardPreferences(page);
  state.tiles = [
    {id:'metric:dispatch:components',size:'wide',pane:'y50a'},
    {id:'metric:returns:components',size:'wide',pane:'y50b'},
  ];
  await page.locator('#dashboard').click();
  const product = name => page.getByRole('button',{name:'Components · '+name+', 1 component',exact:true});
  await product('Dispatch').waitFor();
  await product('Dispatch').press('ArrowDown');
  assert.equal(await product('Returns').getAttribute('aria-pressed'),'true');
  await product('Returns').press('Enter');
  await page.getByRole('dialog',{name:'Components · Returns',exact:true}).waitFor();
  await page.keyboard.press('Escape');
  await page.getByRole('button',{name:'Grid',exact:true}).click();
  await page.locator('#dashboard-host .tiles:not(.tiled)').waitFor();
  for (const name of ['Dispatch','Returns']) await product(name).waitFor();
});

test('dashboard announces blocked pane moves and resizes without opening chat or saving', async t => {
  const {page} = await openMap(t);
  const {state,tile,requests} = await dashboardPreferences(page);
  state.tiles = [
    {id:'product:dispatch',size:'wide',pane:'y90a'},
    {id:'product:returns',size:'wide',pane:'y90b'},
  ];
  await page.locator('#dashboard').click();
  const first = tile('product:dispatch');
  const feedback = page.locator('#dashboard-host .pane-feedback[role=status]');
  const chat = page.getByRole('button',{name:'Vroom chat',exact:true});
  const draft = page.getByLabel('Dashboard command');
  await draft.fill('Unsent draft');
  await first.click();
  const bar = await draft.boundingBox();
  for (const [key,text] of [
    ['ArrowLeft','No tile in that direction.'],
    ['Control+Alt+ArrowRight','No divider on that axis.'],
    ['Control+Alt+ArrowDown','Divider limit reached.'],
  ]) {
    await first.press(key);
    assert.ok(await feedback.isVisible());
    assert.equal(await feedback.textContent(),text);
    assert.equal(await chat.getAttribute('aria-expanded'),'false');
    assert.ok(await first.evaluate(el=>el.matches(':focus')));
    assert.deepEqual(await draft.boundingBox(),bar);
  }
  await first.press('ArrowDown');
  assert.equal(await feedback.textContent(),'');
  const second = tile('product:returns');
  assert.equal(await second.getAttribute('aria-pressed'),'true');
  await second.press('ArrowRight');
  await chat.click();
  assert.equal(await feedback.textContent(),'');
  await page.getByRole('log',{name:'Dashboard conversation'}).getByText('No divider on that axis.').waitFor();
  assert.equal(await draft.inputValue(),'Unsent draft');
  assert.deepEqual(requests,[{tool:'dashboard.read',args:{}}]);
});

test('dashboard metrics follow map grants, refresh visible counts and discard revoked rooms', async t => {
  let products;
  const {page} = await openMap(t,{prepare:(items,index) => {
    products = items;
    withDetails(items,index);
    withVroomDirectory(items);
    items[1].permissions = ['map.view'];
  }});
  const {tile,requests,state} = await dashboardPreferences(page);
  const btn = name => page.getByRole('button',{name,exact:true});
  await btn('Dashboard').click();
  await tile('room:dispatch:8147-abcd').waitFor();
  assert.equal(await tile('metric:dispatch:cases').locator('strong').first().textContent(),'1');
  await btn('Add tile').click();
  const library = page.locator('#dashboard-host .choices');
  await page.getByLabel('Find a tile').fill('metric:dispatch:');
  const names = ['Cases','Components','Connectors','Standards','Agents','Skills','Tools','Vrooms'];
  assert.deepEqual(await library.locator('strong').allTextContents(),names);
  await page.getByLabel('Find a tile').fill('metric:returns:');
  assert.deepEqual(await library.locator('strong').allTextContents(),names.filter(n => !['Cases','Vrooms'].includes(n)));
  await page.getByLabel('Find a tile').fill('room:');
  assert.deepEqual(await library.locator('strong').allTextContents(),['Missed alerts']);
  await page.getByLabel('Find a tile').fill('metric:dispatch:tools');
  await library.getByRole('button').click();
  await tile('metric:dispatch:tools').waitFor();
  assert.equal(await tile('metric:dispatch:tools').locator('strong').first().textContent(),'2');
  await page.getByText('Saved',{exact:true}).waitFor();
  assert.ok(state.tiles.every(t => typeof t.pane === 'string'));
  products[0].vrooms[0].messageCount = 11;
  products[0].vrooms[0].revision++;
  await btn('Refresh').click();
  await tile('room:dispatch:8147-abcd').getByText('11',{exact:true}).waitFor();
  assert.equal(requests.filter(r => r.tool === 'dashboard.read').length,1);
  products[0].permissions = ['map.view'];
  state.tiles = [{id:'product:returns',size:'wide'}];
  await page.evaluate(() => document.dispatchEvent(new Event('visibilitychange')));
  await tile('room:dispatch:8147-abcd').waitFor({state:'detached'});
  await tile('product:returns').waitFor();
  await btn('Add tile').click();
  const available = await library.locator('strong').allTextContents();
  for (const name of ['Cases','Vrooms','Missed alerts','Queue review','Queue delays']) assert.ok(!available.includes(name));
  await btn('Close').click();
  await btn('Back to map').click();
  await page.locator(dispatch).waitFor();
});

test('mobile dashboard reconciles a stale revision and opens a scoped metric', async t => {
  const {page} = await openMap(t,{mobile:true,prepare:withDetails});
  const {state,tile,requests} = await dashboardPreferences(page);
  await page.setViewportSize({width:320,height:810});
  await page.locator('#dashboard').tap();
  const input = page.getByLabel('Dashboard command');
  const send = async text => { await input.fill(text); await input.press('Enter') };
  await page.locator('#dashboard-host .tiles.single .tile').waitFor();
  assert.equal(await page.locator('header button:visible').count(),0);
  await send('select components');
  await page.getByText('Include the product name before the panel name.').waitFor();
  await send('select Dispatch Components');
  const parts = tile('metric:dispatch:components');
  await parts.waitFor();
  state.revision = 2;
  state.theme = 'grove';
  state.tiles = [{id:'metric:dispatch:components',size:'wide'}];
  await send('grid');
  await page.getByText(/latest layout is shown/).waitFor();
  await page.locator('#dashboard-host .frame[data-theme=grove]').waitFor();
  assert.equal(await page.locator('#dashboard-host .grid-mode').getAttribute('aria-pressed'),'true');
  assert.deepEqual(requests.map(r => r.tool),['dashboard.read','dashboard.save','dashboard.read']);
  for (const selector of ['html','#board']) {
    assert.ok(await page.locator(selector).evaluate(el => el.scrollWidth <= el.clientWidth),selector + ' overflows');
  }
  await send('open');
  await page.locator('[data-section=components][open]').waitFor();
  await page.getByRole('button',{name:'Discuss Queue'}).waitFor();
});

test('create, use, archive, reopen and restore a product Vroom', async t => {
  const { page, open, room, calls, btn } = await openVroom(t);
  assert.equal(await page.locator('.room-worker').count(),0);
  assert.equal(await btn('Ask model').count(),0);
  await page.locator('#vroom-message').fill('Who owns <queue> alerts?');
  await btn('Post message').click();
  await page.locator('.room-post').waitFor();
  assert.equal(await page.locator('.room-post .body').innerText(),'Who owns <queue> alerts?');
  await page.locator('#vroom-record').selectOption('component:queue');
  await btn('Pin record').click();
  await btn('Unpin Queue').waitFor();
  const pin = calls.find(c => c.args.action === 'pin');
  assert.equal(pin.args.hash,digest('d'));
  assert.equal(pin.args.revision,2);
  assert.equal(calls.filter(c => c.tool === 'vroom.context').length,0);
  await btn('Build Vroom context').click();
  await page.getByText('Untrusted room messages').waitFor();
  assert.deepEqual(calls.at(-1).args,{id:room.id,revision:3});
  await btn('Close dialog').click();
  await btn('Run context check').click();
  await page.getByText(/3 records · 0 omitted/).waitFor();
  assert.equal(calls.find(c => c.tool === 'vroom.run').args.taskId,calls.find(c => c.args.action === 'submit').args.requestId);
  await btn('Metrics').click();
  await page.getByText(/1024 live bytes/).waitFor();
  assert.deepEqual(await page.locator('.room-usage dd').allTextContents(),['0','0','0']);
  assert.deepEqual(await page.locator('.room-metrics tbody td').allTextContents(),['12','2','0','3','10','11']);
  await btn('Close dialog').click();
  await btn('Unpin Queue').click();
  await page.getByText('Pinned records · 0').waitFor();
  await page.locator('.vroom-settings summary').click();
  await btn('Archive').click();
  await btn('Archive Vroom').click();
  await page.getByText('This Vroom is archived.').waitFor();
  assert.equal(await btn('Summarize context').count(),0);
  assert.equal(await page.locator('#vroom-message').count(),0);
  await open();
  await btn('Vrooms').click();
  await page.locator('.room-index summary').click();
  await page.locator('[data-room]').click();
  await page.locator('.room-post').waitFor();
  await page.locator('.vroom-settings summary').click();
  await btn('Restore').click();
  await btn('Restore Vroom').click();
  await page.locator('#vroom-message').waitFor();
  await btn('Back to map').click();
  await page.locator('.room-preview [data-room]').waitFor();
  await btn('Close panel').click();
  await page.locator(returns + ' .node-main').click();
  assert.equal(await page.locator('.room-preview').count(),0);
  assert.ok(calls.every(c => c.product === 'dispatch'));
  assert.ok(!calls.some(c => c.tool === 'vroom.worker'));
});

test('mobile Vroom metrics separate task phases, first worker text and first saved preview', async t => {
  const {page,btn,calls,stats} = await openVroom(t,true);
  await page.setViewportSize({width:320,height:810});
  stats.streams = [
    {provider:'local_reply',outcome:'completed',attempts:4,withText:3,deltas:7,
      firstText:{p50Ms:0},firstDelta:{p50Ms:18},firstPreview:{p50Ms:130}},
    {provider:'review_choice',outcome:'interrupted',attempts:1,withText:1,deltas:2,
      firstText:{p50Ms:19},firstDelta:{p50Ms:20}},
    {provider:'review_choice',outcome:'failed',attempts:2,withText:0,deltas:0},
  ];
  stats.phases = ['done','sleeping','faulted','aborted','next=request','next=check'].map((outcome,i) => ({
    task:i === 5 ? 'vroom.context' : 'pi.generation',phase:i === 5 ? 'check' : 'request',outcome,
    count:10+i,p50Ms:i,p95Ms:100+i,p99Ms:500+i,
  }));
  stats.operations.push(
    {action:'vroom.first_delta',completed:7,failure:0,denied:0,p50Ms:18,p95Ms:63,p99Ms:70},
    {action:'vroom.first_preview',completed:4,failure:0,denied:0,p50Ms:30,p95Ms:82,p99Ms:93});
  await btn('Metrics').tap();
  const dialog = page.locator('dialog');
  const streams = dialog.getByRole('table',{name:'Your provider streams'});
  await streams.waitFor();
  assert.deepEqual(await streams.locator('tbody tr').evaluateAll(rows=>rows.map(r=>[...r.cells].map(c=>c.textContent))),[
    ['local_reply','completed','4','3','7'],
    ['review_choice','interrupted','1','1','2'],
    ['review_choice','failed','2','0','0'],
  ]);
  const timings = dialog.getByRole('table',{name:'Time to first text'});
  assert.deepEqual(await timings.locator('tbody tr').evaluateAll(rows=>rows.map(r=>[...r.cells].map(c=>c.textContent))),[
    ['local_reply','completed','0','18','130'],
    ['review_choice','interrupted','19','20','—'],
    ['review_choice','failed','—','—','—'],
  ]);
  const fits = grid => grid.evaluate(el=>el.parentElement.scrollWidth <= el.parentElement.clientWidth);
  for (const grid of [streams,timings]) {
    assert.ok(!await fits(grid));
    assert.ok(await grid.evaluate(el=>[...el.rows].every(r=>[...r.cells].every(c=>
      c.offsetHeight <= parseFloat(getComputedStyle(c).lineHeight) + 14))));
  }
  const table = dialog.getByRole('table',{name:'Your task phases'});
  await table.waitFor();
  assert.deepEqual(calls.filter(c => c.tool === 'vroom.stats'),[{tool:'vroom.stats',product:'dispatch',args:{}}]);
  assert.deepEqual(await table.locator('thead th').allTextContents(),['Task','Phase','Outcome','Count','p50','p95','p99']);
  assert.deepEqual(await table.locator('tbody tr').evaluateAll(rows => rows.map(r => [...r.cells].map(c => c.textContent))),
    ['Completed','Waiting','Failed','Aborted','Next request','Next check'].map((label,i) => [
      i === 5 ? 'Context' : 'Generation',i === 5 ? 'Check' : 'Request',label,
      String(10+i),String(i),String(100+i),String(500+i),
    ]));
  const ops = dialog.getByRole('table',{name:'Your operations'});
  assert.deepEqual(await ops.locator('tbody th').allTextContents(),['read','First worker text','First saved preview']);
  assert.deepEqual(await ops.locator('tbody tr').nth(1).locator('td').allTextContents(),['7','0','0','18','63','70']);
  assert.deepEqual(await ops.locator('tbody tr').nth(2).locator('td').allTextContents(),['4','0','0','30','82','93']);
  await dialog.getByText(/validated streaming output.*local storage/).waitFor();
  assert.ok(await dialog.evaluate(el => el.scrollWidth <= el.clientWidth));
  assert.ok(await table.evaluate(el => {
    const parent = el.parentElement;
    parent.scrollLeft = parent.scrollWidth;
    return parent.scrollLeft > 0 && el.getBoundingClientRect().right <= parent.getBoundingClientRect().right + 1;
  }));
  await page.setViewportSize({width:1440,height:1100});
  for (const grid of [streams,timings]) assert.ok(await fits(grid));
});

test('Vroom metrics handle older hosts, empty phases and streams without saved previews', async t => {
  const {page,btn,stats} = await openVroom(t);
  await btn('Metrics').click();
  await page.locator('.room-operations').waitFor();
  assert.equal(await page.getByText('Your task phases',{exact:true}).count(),0);
  assert.equal(await page.locator('.room-streams').count(),0);
  await btn('Close dialog').click();
  stats.phases = [];
  stats.operations.push({action:'vroom.first_delta',completed:1,failure:0,denied:0,p50Ms:0,p95Ms:0,p99Ms:0});
  await btn('Metrics').click();
  await page.getByText('No task phases recorded yet.').waitFor();
  assert.equal(await page.locator('.room-phases').count(),0);
  await page.getByText('First worker text',{exact:true}).waitFor();
  assert.equal(await page.getByText(/First saved preview/).count(),0);
});

// The host chooses the boundary. A summary review only displays its covered
// messages, even when the Vroom has older, inherited and retained messages.
async function openSummary(t,{noCut = false,deny = false,badScope = false,mobile = true,
    providers = [],draftProviders,worker} = {}) {
  const fixture = await openVroom(t,mobile,providers,worker);
  const {page,room,product,add,btn,calls} = fixture;
  const previous = draftProviders ? 'Operations owns queue alerts.' : '<img src=x onerror=alert(1)> Prior decision';
  const covered = draftProviders ? 'Check delivery retries before the next release.' : '<script>alert(1)</script> ' + 'a'.repeat(360);
  const retained = 'Retained message outside the selection';
  add(room,{action:'message',message:'Original details'});
  room.compactedThrough = 1;
  add(room,{action:'compact',message:previous});
  add(room,{action:'message',message:covered});
  add(room,{action:'message',message:retained});
  const previews = [], plan = {};
  await page.route(origin + '/api',async route => {
    const request = route.request().postDataJSON(), {tool,args} = request;
    if (tool !== 'vroom.context') return route.fallback();
    previews.push(request);
    const base = {id:room.id,product:product.id,revision:room.revision};
    if (!('keepRecentTokens' in args)) {
      const saved = room.entries.findLast(e => e.action === 'compact');
      return route.fulfill({json:{...base,entries:[{message:retained}],evidence:[],rules:[],
        bytes:500,digest:digest('a'),omitted:0,stale:[],contextSummary:{trust:'untrusted',
          message:saved.message,revision:saved.revision,sourceId:room.id,through:room.compactedThrough}}});
    }
    if (deny) return route.fulfill({status:403,json:{error:'Summary access denied'}});
    const empty = noCut && args.keepRecentTokens === 256;
    if (plan.wait) await plan.wait;
    return route.fulfill({json:{...base,id:badScope ? 'another-room' : room.id,draftProviders,
      keepRecentTokens:args.keepRecentTokens,total:3,through:empty ? 1 : 2,previousThrough:1,
      hash:digest(empty ? 'c' : 'b'),previousSummary:previous,estimatedTokens:empty ? 185 : 486,retainedTokens:empty ? 185 : 271,
      entries:empty ? [] : [{id:2,sourceId:room.id,revision:4,role:'user',message:covered}],...plan.change}});
  });
  await btn('Refresh').click();
  await page.getByText('Summarized through message 1').waitFor();
  const writes = () => calls.filter(call => call.args.action === 'compact');
  const confirm = async () => {
    await btn('Summarize context').tap();
    await page.getByLabel('Your summary').fill('Decision recorded.');
    await btn('Review summary').tap();
    await btn('Save summary').waitFor();
  };
  return {...fixture,previews,previous,covered,retained,writes,confirm,plan};
}

test('phone context summary previews are inert, editable and explicitly shared at the reviewed revision',async t => {
  const {page,room,calls,btn,previews,previous,covered,retained,writes} = await openSummary(t);
  const dialog = page.getByRole('dialog');
  await btn('Summarize context').tap();
  const author = page.getByLabel('Your summary');
  await author.waitFor();
  assert.ok(await dialog.evaluate(d=>d.contains(document.activeElement)));
  const revision = room.revision;
  assert.deepEqual(previews,[{tool:'vroom.context',product:room.product,args:{id:room.id,revision,keepRecentTokens:256}}]);
  assert.deepEqual(await dialog.locator('.body').allTextContents(),[previous,covered]);
  assert.ok(!(await dialog.textContent()).includes(retained));
  assert.equal(await dialog.locator('script,img').count(),0);
  await dialog.getByText(/Shared with product readers/).waitFor();
  assert.ok(await dialog.evaluate(d=>d.scrollWidth<=d.clientWidth && d.getBoundingClientRect().right<=innerWidth &&
    d.querySelector('.message-page').scrollWidth<=d.querySelector('.message-page').clientWidth));
  for (const invalid of ['   ','📍'.repeat(257)]) {
    await author.fill(invalid);
    assert.equal(await author.evaluate(a=>a.validity.valid),false);
  }
  await author.fill('📍'.repeat(256));
  assert.equal(await author.evaluate(a=>a.validity.valid),true);
  const message = '<img src=x> Route alerts to operations.';
  await author.fill(message);
  await btn('Review summary').tap();
  await btn('Edit summary').tap();
  assert.equal(await author.inputValue(),message);
  await btn('Review summary').tap();
  assert.equal(await dialog.locator('.body').innerText(),message);
  assert.equal(await dialog.locator('img').count(),0);
  assert.deepEqual(writes(),[]);
  await btn('Save summary').tap();
  await page.getByText('Summarized through message 2').waitFor();
  const [write] = writes();
  assert.equal(writes().length,1);
  assert.match(write.args.requestId,/^[0-9a-f-]{36}$/);
  assert.deepEqual(write,{tool:'vroom.write',product:room.product,args:{id:room.id,revision,
    requestId:write.args.requestId,action:'compact',message,keepRecentTokens:256,hash:digest('b')}});
  await btn('Build Vroom context').tap();
  await dialog.getByText('Context summary · Untrusted text').waitFor();
  assert.deepEqual(await dialog.locator('.body').allTextContents(),[message,retained]);
  assert.equal(await dialog.locator('img,script').count(),0);
  assert.deepEqual(previews.at(-1).args,{id:room.id,revision:room.revision});
  assert.ok(calls.every(call=>!['vroom.generate','vroom.run'].includes(call.tool)));
});

test('phone context summary with no eligible messages requires a new preview for a valid token budget',async t => {
  const {page,room,btn,previews,writes} = await openSummary(t,{noCut:true});
  await btn('Summarize context').tap();
  await page.getByText(/Keep fewer recent tokens/).waitFor();
  assert.equal(await page.getByLabel('Your summary').count(),0);
  assert.equal(await btn('Save summary').count(),0);
  const budget = page.getByLabel('Recent tokens to keep');
  for (const value of ['0','20001','1.5','']) {
    await budget.fill(value);
    assert.equal(await budget.evaluate(b=>b.validity.valid),false);
  }
  await budget.fill('20000');
  assert.equal(await budget.evaluate(b=>b.validity.valid),true);
  await budget.fill('1');
  await btn('Update preview').tap();
  const author = page.getByLabel('Your summary');
  await author.fill('Operations owns the queue.');
  assert.equal(previews.length,2);
  assert.deepEqual(previews[1].args,{id:room.id,revision:room.revision,keepRecentTokens:1});
  await budget.fill('256');
  assert.equal(await btn('Review summary').count(),0);
  await budget.fill('1');
  await btn('Review summary').tap();
  assert.deepEqual(writes(),[]);
  await btn('Save summary').tap();
  await page.getByText('Summarized through message 2').waitFor();
  assert.equal(writes()[0].args.keepRecentTokens,1);
  assert.equal(writes()[0].args.hash,digest('b'));
});

test('context summary rejects a stale revision, stale controls, changed identity and lost grants',async t => {
  const {page,product,room,add,btn,confirm,writes} = await openSummary(t);
  await confirm();
  const old = await btn('Save summary').elementHandle();
  add(room,{action:'message',message:'Later update'});
  await btn('Save summary').tap();
  await page.getByText('Later update').waitFor();
  await confirm();
  await old.evaluate(button=>button.click());
  assert.deepEqual(writes(),[]);
  product.user = digest('8');
  await btn('Save summary').tap();
  await page.locator('#identity').filter({hasText:/888888888/}).waitFor({state:'attached'});
  assert.deepEqual(writes(),[]);
  await confirm();
  product.permissions = product.permissions.filter(p=>p!=='vroom.write');
  await btn('Save summary').tap();
  await page.getByText('Read-only access').waitFor();
  assert.equal(await btn('Summarize context').count(),0);
  assert.equal(await page.locator('dialog[open],.context-review').count(),0);
  assert.deepEqual(writes(),[]);
});

test('context summary cancellation and disabling the context plugin discard the review without writes',async t => {
  const {page,product,btn,confirm,writes,calls} = await openSummary(t);
  await btn('Summarize context').tap();
  await page.getByLabel('Your summary').fill('Discard this draft.');
  await btn('Close dialog').tap();
  await page.locator('.context-review').waitFor({state:'detached'});
  await confirm();
  const old = await btn('Save summary').elementHandle();
  product.plugins = pluginInventory(product,1,['pi.context']);
  await page.evaluate(()=>refresh(active,true));
  await page.locator('.context-review').waitFor({state:'detached'});
  assert.equal(await btn('Summarize context').count(),0);
  await old.evaluate(button=>button.click());
  assert.deepEqual(writes(),[]);
  assert.deepEqual(calls.filter(c=>c.tool==='vroom.write').map(c=>c.args.action),['create']);
});

test('context summary rejects mismatched preview scope and host refusals',async t => {
  for (const options of [{badScope:true},{deny:true}]) {
    const {page,btn,writes} = await openSummary(t,options);
    await btn('Summarize context').tap();
    await page.locator('#notice').filter({hasText:options.deny ? /access denied/ : /access changed/}).waitFor();
    assert.equal(await page.locator('dialog[open],.context-review').count(),0);
    assert.deepEqual(writes(),[]);
  }
});

test('stale revisions preserve drafts, ambiguous writes reconcile, revocation discards private data', async t => {
  const { page, product, room, add, btn } = await openVroom(t,true);
  const input = page.locator('#vroom-message');
  await input.fill('Keep my draft');
  add(room,{action:'message',message:'A concurrent edit'});
  await btn('Post message').tap();
  await page.getByText('A concurrent edit').waitFor();
  assert.equal(await input.inputValue(),'Keep my draft');
  await input.fill('Lost response');
  await btn('Post message').tap();
  await page.getByText('Lost response',{exact:true}).waitFor();
  assert.equal(await input.inputValue(),'');
  assert.equal(room.messageCount,2);
  assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth &&
    document.querySelector('#board').scrollWidth <= innerWidth));
  await btn('Build Vroom context').tap();
  await page.getByText('Untrusted room messages').waitFor();
  product.permissions = ['map.view'];
  product.vrooms = [];
  await page.evaluate(() => document.dispatchEvent(new Event('visibilitychange')));
  await page.locator(dispatch).waitFor();
  assert.equal(await page.locator('.vroom-workspace, #content > *, .room-preview').count(),0);
  assert.equal(await btn('Vrooms').count(),0);
});

test('Vroom checks require the submitting actor and active checks block archiving', async t => {
  const {page,product,room,add,btn,calls} = await openVroom(t);
  const task = {id:'queue-check',actor:'mapper@' + product.user,target:'component:queue',attempt:1};
  room.tasks.push({...task,status:'running',leaseUntil:Date.now()-1000},
    {...task,id:'other-check',actor:'curator@' + product.user,status:'pending'},
    {...task,id:'abort-me',status:'running',leaseUntil:Date.now()+60000});
  add(room,{action:'submit'});
  await btn('Refresh').click();
  await btn('Resume check').waitFor();
  assert.equal(await btn('Abort check').count(),2);
  await page.locator('.vroom-settings summary').click();
  await page.getByText(/Finish or abort/).waitFor();
  assert.equal(await btn('Summarize context').count(),0);
  assert.equal(await btn('Archive').count(),0);
  await btn('Resume check').click();
  await page.getByText(/completed · Attempt 2/).waitFor();
  assert.equal(calls.find(c => c.tool === 'vroom.run').args.taskId,task.id);
  await btn('Abort check').click();
  await page.getByText(/aborted · Attempt 1/).waitFor();
  assert.equal(calls.find(c => c.args.action === 'abort').args.taskId,'abort-me');
  product.permissions = ['map.view','vroom.read'];
  await btn('Refresh').click();
  await page.getByText('Read-only access').waitFor();
  assert.equal(await page.locator('#vroom-message, #vroom-record, .vroom-settings').count(),0);
  assert.equal(await btn('Build Vroom context').count(),0);
  assert.equal(await btn('Summarize context').count(),0);
  assert.equal(await btn('Metrics').count(),0);
});

test('Vroom fork uses the selected source revision and isolates edits', async t => {
  const {page,room,btn,calls} = await openVroom(t);
  const manage = page.locator('.vroom-settings summary');
  await manage.click();
  await btn('Fork').click();
  await btn('Fork Vroom').click();
  await page.getByRole('heading',{name:'Copy of Queue reliability'}).waitFor();
  const fork = calls.find(c => c.args.action === 'fork').args;
  assert.equal(fork.sourceId,room.id);
  assert.equal(fork.sourceRevision,room.revision);
  assert.equal(fork.revision,0);
  assert.notEqual(fork.id,room.id);
  await manage.click();
  await btn('Rename').click();
  await page.getByLabel('Vroom title').fill('Retry policy');
  await btn('Rename Vroom').click();
  await page.getByRole('heading',{name:'Retry policy'}).waitFor();
  await manage.click();
  await btn('Reset context').click();
  await page.locator('dialog').getByRole('button',{name:'Reset context'}).click();
  await page.getByText('Started a new context').waitFor();
  const reset = calls.find(c => c.args.action === 'reset').args;
  assert.equal(reset.id,fork.id);
  assert.ok(!('message' in reset));
  assert.equal(room.revision,1);
});

test('Reset context reviews a shared continuation note and sends a single revision on mobile', async t => {
  const {page,room,btn,calls} = await openVroom(t,true);
  const manage = page.locator('.vroom-settings summary');
  const note = page.getByLabel('Continuation note (optional)');
  const confirm = page.locator('dialog').getByRole('button',{name:'Reset context'});
  const resets = () => calls.filter(c => c.args.action === 'reset');
  await manage.click();
  await btn('Reset context').click();
  await note.fill('Draft that should be discarded');
  await page.keyboard.press('Escape');
  await btn('Reset context').click();
  assert.equal(await note.inputValue(),'');
  assert.equal(await note.evaluate(el => el === document.activeElement),true);
  for (const invalid of ['   ','é'.repeat(2049)]) {
    await note.fill(invalid);
    await confirm.click();
    assert.match(await page.locator('#problem').textContent(),/4,096 bytes/);
    assert.equal(resets().length,0);
  }
  const message = 'Check <release> every Friday.\nOwner · Product team';
  const revision = room.revision;
  await note.fill('  ' + message + '  ');
  await confirm.click();
  await page.getByText('Started a new context with this note').waitFor();
  const row = page.locator('.room-post').filter({hasText:'Owner · Product team'});
  assert.equal(await row.count(),1);
  assert.match(await row.textContent(),/Check <release>/);
  assert.equal(resets().length,1);
  assert.equal(resets()[0].args.revision,revision);
  assert.equal(resets()[0].args.message,message);
  assert.equal(room.revision,revision+1);
  assert.equal(room.messageCount,1);
  assert.equal(room.resetRevision,room.revision);
});

const thinkingNames = ['off','minimal','low','medium','high','xhigh','max'];
const modelProviders = [
  {name:'worker.summary',description:'Summarize approved product context.'},
  {name:'worker.operations',description:'Review operations evidence.'},
];

async function openPressure(t,{mobile=false,status='background',thinking=false,busy=false,automatic=false,search=false,profiles=false}={}) {
  const compaction = {contextWindow:1200,reserveTokens:200,keepRecentTokens:124,backgroundTokens:200};
  const provider = {...modelProviders[1],compaction,maxToolCalls:1,...(thinking ?
    {modelIds:['review/queue'],thinkingLevels:{'review/queue':['low','high']}} : {})};
  if (profiles) provider.compactionPolicies=['','brief','manual'].map(profile=>({
    modelId:'',profile,enabled:profile!=='manual',reserveTokens:profile==='brief'?300:200,
    keepRecentTokens:124,backgroundTokens:200}));
  if (automatic) provider.allowAutoCompact = true;
  if (search) Object.assign(provider,{maxToolCalls:2,allowToolSearch:true});
  const fixture = await openSummary(t,{mobile,providers:[provider],draftProviders:automatic ? [provider] : []});
  const {page,room,product,add,calls,btn} = fixture;
  const checks = [], reply = {status};
  const prompt = page.locator('#vroom-prompt'), panel = page.locator('.context-pressure');
  const generate = () => calls.filter(c=>c.tool==='vroom.generate');
  await page.route(origin+'/api',async route=>{
    const request = route.request().postDataJSON();
    if (request.tool==='vroom.read' && request.args.toolSetting) {
      return route.fulfill({json:{id:room.id,revision:room.revision,tools:[{name:'queue'}],catalogReads:['queue'],
        ...(search ? {toolSearch:{names:['lookup'],digest:digest('e')}} : {})}});
    }
    if (request.tool!=='vroom.context' || !('prompt' in request.args)) return route.fallback();
    checks.push(request);
    const estimatedTokens = reply.status==='blocking' ? 1087 : reply.status==='background' ? 877 : 767;
    const receipt = {product:room.product,id:room.id,revision:room.revision,provider:provider.name,...compaction,
      status:reply.status,estimatedTokens,promptTokens:18,historyTokens:estimatedTokens-18,
      previousThrough:room.compactedThrough,through:2,total:room.messageCount,...reply.change};
    if (reply.wait) await reply.wait;
    if (reply.deny) return route.fulfill({status:403,json:{error:'Private diagnostic'}});
    await route.fulfill({json:receipt});
  });
  if (busy) {
    const task = {id:randomUUID(),kind:'generation',actor:'mapper@'+product.user,provider:provider.name,
      prompt:'Pending task',status:'pending',attempt:0};
    room.tasks.push(task);
    add(room,{action:'generate',taskId:task.id,message:task.prompt,provider:provider.name});
    await btn('Refresh').click();
  }
  await btn(busy ? 'Queue follow-up' : 'Ask model').click();
  await prompt.fill('Who owns the release review?');
  const send = page.getByRole('dialog').getByRole('button',{name:busy ? 'Queue follow-up' : 'Generate response',exact:true});
  return {...fixture,prompt,panel,send,reply,checks,generate,compaction,
    review:btn('Review older messages'),anyway:btn('Send anyway')};
}

test('room budget changes require a separate save and a matching model offer',async t=>{
  const {page,btn,room,calls,prompt,send,generate,reply}=await openPressure(t,{profiles:true,mobile:true});
  const menu=page.getByLabel('Room context budget');
  const revision=room.revision;
  await menu.selectOption('brief');
  assert.match(await page.getByRole('dialog').innerText(),/Reserve 300 tokens/);
  await send.click();
  assert.equal(generate().length,0);
  await btn('Save room budget').click();
  await page.getByRole('dialog').waitFor({state:'hidden'});
  await btn('Ask model').click();
  assert.equal(await menu.inputValue(),'brief');
  const writes=calls.filter(c=>c.args.action==='set_compaction');
  assert.equal(writes.length,1);
  assert.deepEqual(writes[0].args,{action:'set_compaction',id:room.id,revision,requestId:writes[0].args.requestId,
    profile:'brief',provider:'worker.operations'});
  await prompt.fill('Can we approve this release?');
  reply.change={profile:'brief',modelId:'other',enabled:true,reserveTokens:300};
  await send.click();
  await page.getByText(/Context check unavailable/).waitFor();
  assert.equal(generate().length,0);
  reply.change.modelId='';
  await send.click();
  await btn('Send anyway').waitFor();
  await menu.selectOption('');
  await btn('Clear room budget').click();
  await page.getByRole('dialog').waitFor({state:'hidden'});
  assert.equal(room.compactionProfile,undefined);
  assert.equal(generate().length,0);
});

test('context pressure sends the exact model pair without tool consent and proceeds when no cut is available',async t=>{
  const {page,room,checks,reply,send,generate} = await openPressure(t,{thinking:true,status:'ready'});
  const revision = room.revision;
  reply.change = {through:1,estimatedTokens:1100,historyTokens:1082};
  await page.getByLabel('Include selected tools for this prompt').check();
  await page.getByLabel('Allow one catalog read for this prompt').check();
  assert.deepEqual(checks,[]);
  await send.click();
  await page.locator('.room-response').waitFor();
  const args = {id:room.id,revision,provider:'worker.operations',prompt:'Who owns the release review?',
    modelId:'review/queue',thinkingLevel:'medium',runThinkingLevel:'high'};
  assert.deepEqual(checks,[{tool:'vroom.context',product:room.product,args}]);
  assert.deepEqual(generate().map(c=>c.args),[{...args,requestId:room.tasks[0].id,includeTools:true,allowToolCalls:true}]);
});

test('catalog recovery consent resets on edit and stays out of the pressure check',async t=>{
  const {page,checks,send,generate,prompt} = await openPressure(t,{status:'ready',automatic:true});
  await page.getByLabel('Include selected tools for this prompt').check();
  const reads = page.getByLabel('Allow one catalog read for this prompt');
  const retain = page.getByLabel('Keep results in private room history for recovery');
  await reads.check();
  assert.equal(await retain.isChecked(),false);
  await retain.check();
  await prompt.fill('Review the directory.');
  assert.equal(await retain.isVisible(),false);
  await reads.check();
  assert.equal(await retain.isChecked(),false);
  await retain.check();
  await send.click();
  await page.locator('.room-response').waitFor();
  assert.equal(checks.length,1);
  assert.ok(!('retainToolResults' in checks[0].args));
  assert.equal(generate().length,1);
  assert.equal(generate()[0].args.retainToolResults,true);
});

for (const inline of [false,true]) test((inline?'inline prompt':'plain prompt')+
  ' context pressure excludes reviewed attachments until the generation request',async t=>{
  const compaction = {contextWindow:1200,reserveTokens:200,keepRecentTokens:124,backgroundTokens:200};
  const provider = {...modelProviders[0],compaction};
  const {page,room,btn,prompt,load,pick,review,refs,submit,packets,generate} = await filePrompt(t,false,[provider]);
  const checks = [], {id,revision} = room;
  await page.route(origin+'/api',async route=>{
    const request = route.request().postDataJSON();
    if (request.tool!=='vroom.context' || !('prompt' in request.args)) return route.fallback();
    checks.push(request.args);
    return route.fulfill({json:{id,revision,product:room.product,provider:provider.name,...compaction,
      status:'ready',historyTokens:0,promptTokens:4,estimatedTokens:4,total:0,through:0,previousThrough:0}});
  });
  await btn('Ask model').click();
  await prompt.fill('Review files.');
  await load();
  await pick(0);
  if (inline) await btn('Edit inline').click();
  await review();
  const attachments = refs(0);
  assert.equal(packets.length,1);
  assert.deepEqual(checks,[]);
  await submit.click();
  await page.locator('.room-response').waitFor();
  assert.deepEqual(checks,[{id,revision,provider:provider.name,prompt:inline?'Review files. @plan/goal.md':'Review files.'}]);
  assert.deepEqual(generate(),[{...checks[0],requestId:room.tasks[0].id,attachments}]);
});

test('phone context pressure offers review or one explicit send with a preserved draft',async t=>{
  const {page,room,panel,send,review,anyway,checks,generate,previews,writes,btn} = await openPressure(t,{mobile:true,automatic:true});
  const revision = room.revision;
  await send.tap();
  await review.waitFor();
  await anyway.waitFor();
  assert.equal(await btn('Review automatic summary').count(),0);
  await panel.getByText('877 estimated tokens · 1,000 available').waitFor();
  assert.ok(await panel.evaluate(el=>el.scrollWidth<=el.clientWidth && el.closest('dialog').scrollWidth<=el.closest('dialog').clientWidth));
  assert.equal(await send.isVisible(),false);
  await page.locator('.room-ask').evaluate(el=>el.requestSubmit());
  await wakeCapture(page,'Phone-context-pressure');
  assert.deepEqual(checks,[{tool:'vroom.context',product:room.product,args:{
    id:room.id,revision,provider:'worker.operations',prompt:'Who owns the release review?'}}]);
  assert.deepEqual([generate(),previews,writes()],[[],[],[]]);
  await anyway.tap();
  await page.locator('.room-response').waitFor();
  assert.deepEqual(generate().map(c=>c.args),[{...checks[0].args,requestId:room.tasks[0].id}]);
  assert.deepEqual(writes(),[]);
});

test('blocking context pressure opens the retained budget in review without sending or publishing',async t=>{
  const {page,btn,panel,prompt,send,review,anyway,checks,generate,previews,writes,compaction} =
    await openPressure(t,{status:'blocking'});
  await send.click();
  await panel.getByText('Context review required').waitFor();
  assert.equal(await anyway.count(),0);
  assert.equal(await btn('Review automatic summary').count(),0);
  const old = await review.elementHandle();
  await review.click();
  await page.getByLabel('Your summary').waitFor();
  assert.equal(await page.getByLabel('Recent tokens to keep').inputValue(),String(compaction.keepRecentTokens));
  assert.deepEqual(previews.map(c=>c.args),[{id:checks[0].args.id,revision:checks[0].args.revision,keepRecentTokens:124}]);
  await page.getByLabel('Your summary').fill('Operations will review the queue.');
  await btn('Review summary').click();
  await btn('Save summary').waitFor();
  assert.deepEqual([generate(),writes()],[[],[]]);
  await btn('Save summary').click();
  await page.getByText('Summarized through message 2').waitFor();
  await btn('Ask model').click();
  assert.equal(await prompt.inputValue(),'Who owns the release review?');
  await old.evaluate(el=>el.click());
  assert.equal(previews.length,1);
  assert.equal(writes().length,1);
  assert.deepEqual(generate(),[]);
});

test('context pressure rejects malformed counts, changed limits, other rooms and host diagnostics',async t=>{
  const {page,prompt,send,checks,generate,reply,panel} = await openPressure(t,{status:'ready'});
  for (const change of [{id:randomUUID()},{product:'returns'},{provider:'unknown'},{revision:2},
      {historyTokens:-1},{promptTokens:'18'},{estimatedTokens:766},{keepRecentTokens:125},
      {previousThrough:0},{total:4},{through:3},{status:'background',through:1},
      {status:'other'},{text:'Private diagnostic'},null]) {
    reply.change = change;
    reply.deny = !change;
    await prompt.fill('Check '+checks.length);
    await send.click();
    await page.locator('#problem').filter({hasText:/Context check unavailable/}).waitFor();
    assert.equal(await panel.count(),0);
    assert.ok(!(await page.getByRole('dialog').textContent()).includes('Private diagnostic'));
    assert.deepEqual(generate(),[]);
  }
});

test('context pressure ignores late replies, changed options and detached send controls',async t=>{
  const {page,btn,prompt,panel,send,anyway,reply,checks,generate} = await openPressure(t);
  const gate = Promise.withResolvers();
  reply.wait = gate.promise;
  const checking = page.waitForRequest(r=>r.method()==='POST' && r.postDataJSON().tool==='vroom.context');
  await send.click();
  await checking;
  try {
    await prompt.fill('Edited during review');
    await panel.waitFor({state:'detached'});
  } finally { gate.resolve() }
  reply.wait = null;
  await send.click();
  const old = await anyway.elementHandle();
  await page.getByText('Hold',{exact:true}).click();
  await panel.waitFor({state:'detached'});
  await old.evaluate(b=>b.click());
  assert.deepEqual(generate(),[]);
  await btn('Hold prompt').click();
  await anyway.click();
  await page.locator('.room-ask').waitFor({state:'detached'});
  assert.equal(checks.length,3);
  assert.equal(checks[2].args.prompt,'Edited during review');
  assert.ok(!('waitForRelease' in checks[2].args));
  assert.deepEqual(generate().map(c=>c.args),[{...checks[2].args,requestId:generate()[0].args.requestId,waitForRelease:true}]);
});

test('context pressure holds a scheduled prompt until the selected time is rechecked',async t=>{
  const {page,btn,checks,anyway,generate} = await openPressure(t);
  const {local,at} = await wakeClock(page);
  await page.getByText('Schedule',{exact:true}).click();
  await page.locator('#vroom-wake-at').fill(local);
  await btn('Schedule prompt').click();
  await anyway.waitFor();
  assert.ok(!('wakeAt' in checks[0].args));
  await page.clock.fastForward(60001);
  await anyway.click();
  await btn('Schedule prompt').waitFor();
  assert.ok(await page.evaluate(()=>Date.now())>at);
  assert.deepEqual(generate(),[]);
});

test('context pressure checks queued follow-ups without offering review during active tasks',async t=>{
  const {page,room,prompt,panel,send,checks,review,anyway,generate,reply,btn} = await openPressure(t,{busy:true,status:'blocking',automatic:true});
  await send.click();
  await panel.getByText(/after pending turns finish/).waitFor();
  assert.equal(await review.count(),0);
  assert.equal(await btn('Review automatic summary').count(),0);
  assert.equal(await anyway.count(),0);
  assert.deepEqual(generate(),[]);
  reply.status = 'background';
  await prompt.fill('Shorter question');
  await send.click();
  await anyway.waitFor();
  assert.equal(await review.count(),0);
  await anyway.click();
  await page.locator('.room-ask').waitFor({state:'detached'});
  assert.equal(checks.length,2);
  assert.ok(!('afterTaskId' in checks[1].args));
  assert.deepEqual(generate().map(c=>c.args),[{...checks[1].args,requestId:room.tasks[1].id,afterTaskId:room.tasks[0].id}]);
});

test('context pressure rechecks live grants and provider limits before continuing',async t=>{
  const {page,btn,product,prompt,send,anyway,review,checks,generate,previews} = await openPressure(t);
  await send.click();
  await anyway.waitFor();
  product.providers[0].compaction.reserveTokens++;
  await anyway.click();
  await page.locator('.room-ask').waitFor({state:'detached'});
  await btn('Ask model').click();
  assert.equal(await prompt.inputValue(),'Who owns the release review?');
  await send.click();
  await review.waitFor();
  product.permissions = product.permissions.filter(k=>k!=='vroom.context');
  await review.click();
  await page.locator('.room-ask').waitFor({state:'detached'});
  await btn('Ask model').click();
  await prompt.fill('Do not forward without context access');
  await send.click();
  await page.getByText(/Review the provider and context access/).waitFor();
  assert.equal(checks.length,2);
  assert.deepEqual([generate(),previews],[[],[]]);
});

async function openAutoSummary(t,options={}) {
  const fixture = await openPressure(t,{status:'blocking',automatic:true,...options});
  const {page,room,product,calls,add,btn,send} = fixture;
  const result = {};
  await page.route(origin+'/api',async route=>{
    const request = route.request().postDataJSON(), {tool,args} = request;
    if (tool!=='vroom.generate' || !args.autoCompact) return route.fallback();
    calls.push(request);
    const {requestId,prompt,provider,modelId,thinkingLevel,runThinkingLevel} = args;
    if (result.lostBefore) return route.abort();
    if (result.wait) await result.wait;
    room.compactedThrough = 2;
    add(room,{action:'compact',requestId:randomUUID(),automatic:true,provider,message:'Operations owns release alerts.'});
    room.tasks.push({id:requestId,actor:'mapper@'+product.user,kind:'generation',status:'pending',attempt:0,
      prompt,provider,modelId,thinkingLevel,runThinkingLevel});
    add(room,{action:'generate',requestId,taskId:requestId,provider,message:prompt});
    if (result.lostAfter) return route.abort();
    return route.fulfill({json:{id:room.id,product:product.id,action:'generate',requestId,
      taskId:requestId,revision:room.revision,...result.change}});
  });
  const automatic = btn('Review automatic summary'), approve = btn('Summarize and send'), back = btn('Back to prompt');
  const panel = page.locator('.auto-summary');
  const preview = async () => {
    await send.click();
    await automatic.click();
    await approve.waitFor();
  };
  return {...fixture,automatic,approve,back,reviewPanel:panel,preview,result};
}

test('phone automatic summary shows the reviewed prefix and original prompt before explicit publication',async t=>{
  const {page,room,prompt,previous,covered,retained,preview,approve,back,reviewPanel,
    checks,previews,writes,generate,calls} = await openAutoSummary(t,{mobile:true});
  const revision = room.revision, text = await prompt.inputValue();
  await preview();
  assert.deepEqual(await reviewPanel.locator('.body').allTextContents(),[previous,covered,text]);
  assert.ok(!(await reviewPanel.textContent()).includes(retained));
  await reviewPanel.getByText('worker.operations').waitFor();
  await reviewPanel.getByText(/Two model calls may be billed.*without your edits/).waitFor();
  assert.ok(await reviewPanel.evaluate(el=>el.scrollWidth<=el.clientWidth && el.closest('dialog').scrollWidth<=el.closest('dialog').clientWidth));
  assert.deepEqual(previews.map(c=>c.args),[{id:room.id,revision,keepRecentTokens:124}]);
  assert.deepEqual([generate(),writes()],[[],[]]);
  assert.equal(checks.length,1);
  assert.equal(calls.filter(c=>c.args.action==='draft_summary').length,0);
  await wakeCapture(page,'Phone-auto-summary');
  const stale = await approve.elementHandle();
  await back.tap();
  assert.equal(await prompt.inputValue(),text);
  await stale.evaluate(b=>b.click());
  assert.deepEqual(generate(),[]);
  assert.equal(room.revision,revision);
  await preview();
  await approve.tap();
  await page.locator('.room-response').waitFor();
  assert.deepEqual(generate().map(c=>c.args),[{id:room.id,revision,provider:'worker.operations',prompt:text,
    requestId:room.tasks[0].id,autoCompact:{hash:digest('b'),share:true}}]);
  assert.deepEqual(room.entries.slice(-3).map(e=>e.action),['compact','generate','respond']);
  await page.getByText('Saved a model-written context summary').waitFor();
  assert.deepEqual(writes(),[]);
  assert.deepEqual(calls.filter(c=>c.tool==='vroom.run').map(c=>c.args),[{id:room.id,taskId:room.tasks[0].id}]);
});

test('automatic summary binds the model and both thinking levels, treats text as inert and submits once',async t=>{
  const {page,room,prompt,preview,approve,plan,reviewPanel,checks,previews,generate} = await openAutoSummary(t,{thinking:true});
  const text = '<img src=x> Who owns this release?';
  await prompt.fill(text);
  plan.change = {previousSummary:'<script>alert(1)</script> Prior release.'};
  await preview();
  await reviewPanel.getByText(/worker.operations \/ review\/queue.*requested medium.*effective high/).waitFor();
  assert.equal(await reviewPanel.locator('script,img').count(),0);
  assert.equal(await reviewPanel.locator('.body').first().textContent(),plan.change.previousSummary);
  const requestId = await page.evaluate(()=>vrooms.drafts.get(vrooms.draftKey(vrooms.current,'generate')).requestId);
  await approve.evaluate(b=>{b.click();b.click()});
  await page.locator('.room-response').waitFor();
  assert.equal(room.tasks[0].id,requestId);
  assert.deepEqual(checks,[checks[0],checks[0]]);
  assert.deepEqual(previews,[previews[0],previews[0]]);
  assert.deepEqual(generate().map(c=>c.args),[{...checks[0].args,prompt:text,requestId,modelId:'review/queue',
    thinkingLevel:'medium',runThinkingLevel:'high',autoCompact:{hash:digest('b'),share:true}}]);
});

test('automatic summary is unavailable for tool permissions, scheduled and held prompts',async t=>{
  const {page,btn,automatic,review,send,checks,previews,generate} = await openAutoSummary(t,{search:true});
  await btn('Review available tools').click();
  await page.getByLabel('Allow tool search for this prompt').check();
  await send.click();
  await review.waitFor();
  assert.equal(await automatic.count(),0);
  const include = page.getByLabel('Include selected tools for this prompt');
  await include.check();
  await page.getByLabel('Allow catalog reads for this prompt').check();
  await send.click();
  await review.waitFor();
  assert.equal(await automatic.count(),0);
  await include.uncheck();
  await page.getByText('Hold',{exact:true}).click();
  await btn('Hold prompt').click();
  await review.waitFor();
  assert.equal(await automatic.count(),0);
  const {local} = await wakeClock(page);
  await page.getByText('Schedule',{exact:true}).click();
  await page.locator('#vroom-wake-at').fill(local);
  await btn('Schedule prompt').click();
  await review.waitFor();
  assert.equal(await automatic.count(),0);
  assert.equal(checks.length,4);
  assert.deepEqual([generate(),previews],[[],[]]);
});

test('automatic summary excludes even a reviewed attachment',async t=>{
  const compaction = {contextWindow:1200,reserveTokens:200,keepRecentTokens:124,backgroundTokens:200};
  const provider = {...modelProviders[0],compaction,allowAutoCompact:true};
  const {page,room,btn,prompt,load,pick,review,submit,generate,add,refresh} = await filePrompt(t,false,[provider]);
  for (const message of ['Older note','Recent note']) add(room,{action:'message',message});
  await refresh();
  await page.route(origin+'/api',async route=>{
    const request = route.request().postDataJSON();
    if (request.tool!=='vroom.context' || !('prompt' in request.args)) return route.fallback();
    return route.fulfill({json:{id:room.id,revision:room.revision,product:room.product,provider:provider.name,...compaction,
      status:'blocking',historyTokens:1087,promptTokens:4,estimatedTokens:1091,total:2,through:1,previousThrough:0}});
  });
  await btn('Ask model').click();
  await prompt.fill('Review files.');
  await load();
  await pick(0);
  await review();
  await submit.click();
  await btn('Review older messages').waitFor();
  assert.equal(await btn('Review automatic summary').count(),0);
  assert.deepEqual(generate(),[]);
});

test('automatic summary refuses invalid scope, selection, hash, provider and unreviewable messages',async t=>{
  const {page,send,automatic,approve,plan,generate,product,room} = await openAutoSummary(t);
  const bad = [{revision:room.revision+1},{product:'other'},{id:randomUUID()},{hash:'bad'},{through:1},
    {previousThrough:0},{total:4},{keepRecentTokens:1},{draftProviders:[]},
    {draftProviders:[{...product.providers[0],allowAutoCompact:false}]},
    {entries:[{id:2,revision:2,role:'tool',message:'Do not send'}]}];
  for (const change of bad) {
    plan.change = change;
    await send.click();
    await automatic.click();
    await page.locator('#problem').filter({hasText:/Context check unavailable/}).waitFor();
    assert.equal(await approve.count(),0);
    assert.deepEqual(generate(),[]);
  }
});

test('automatic summary rechecks text, pressure and grants before sharing and never falls back to a plain send',async t=>{
  const {page,plan,reply,preview,approve,generate,product,prompt} = await openAutoSummary(t);
  for (const change of [{hash:digest('c')},{previousSummary:'Different prior note'},null]) {
    await preview();
    if (change) plan.change = change;
    else reply.status = 'ready';
    await approve.click();
    await page.locator('#problem').filter({hasText:/Context check unavailable/}).waitFor();
    assert.equal(await prompt.inputValue(),'Who owns the release review?');
    assert.deepEqual(generate(),[]);
    plan.change = null;
    reply.status = 'blocking';
  }
  await preview();
  product.permissions = product.permissions.filter(name=>name!=='vroom.write');
  await approve.click();
  await page.locator('dialog[open]').waitFor({state:'detached'});
  assert.deepEqual(generate(),[]);
});

test('automatic summary cancels a pending final review on Back and rejects late delivery',async t=>{
  const {page,plan,prompt,preview,approve,back,generate,send,automatic} = await openAutoSummary(t);
  await preview();
  const gate = Promise.withResolvers();
  plan.wait = gate.promise;
  const checking = page.waitForRequest(r=>r.method()==='POST' && r.postDataJSON().args.keepRecentTokens===124);
  try {
    await approve.click();
    await checking;
    await back.click();
    await prompt.fill('Changed while the confirmation was pending');
  } finally { gate.resolve() }
  await send.click();
  await automatic.waitFor();
  assert.deepEqual(generate(),[]);
});

test('automatic summary retries only the exact confirmed request after a lost response',async t=>{
  const {page,preview,approve,generate,result,send,reply,plan} = await openAutoSummary(t);
  result.lostBefore = true;
  await preview();
  await approve.click();
  await page.getByText(/Review the current revision before retrying/).waitFor();
  reply.status = 'ready';
  await send.click();
  await page.getByText(/Check the previous automatic summary request/).waitFor();
  assert.equal(generate().length,1);
  reply.status = 'blocking';
  await preview();
  assert.equal(generate().length,1);
  await approve.click();
  await page.getByText(/Review the current revision before retrying/).waitFor();
  assert.deepEqual(generate(),[generate()[0],generate()[0]]);
  result.lostBefore = false;
  plan.change = {hash:digest('d')};
  await preview();
  await approve.click();
  await page.locator('.room-response').waitFor();
  assert.equal(generate().length,3);
  assert.notEqual(generate()[2].args.requestId,generate()[0].args.requestId);
  assert.deepEqual(generate()[2].args.autoCompact,{hash:digest('d'),share:true});
});

test('automatic summary reconciles lost or inconsistent receipts without a duplicate dispatch',async t=>{
  for (const response of [{lostAfter:true},{change:{revision:1}},{change:{requestId:randomUUID()}}]) {
    const {page,btn,calls,preview,approve,generate,result} = await openAutoSummary(t);
    Object.assign(result,response);
    await preview();
    await approve.click();
    await btn('Resume generation').waitFor();
    assert.equal(calls.filter(c=>c.tool==='vroom.run').length,0);
    assert.equal(generate().length,1);
    await btn('Resume generation').click();
    await page.locator('.room-response').waitFor();
    assert.equal(calls.filter(c=>c.tool==='vroom.run').length,1);
    assert.equal(generate().length,1);
  }
});

async function openOverflow(t,{mobile=false,thinking=false,supervised=false,files=false,timed=false,reads=false}={}) {
  const provider = {...modelProviders[1],allowAutoCompact:true,
    compaction:{contextWindow:1200,reserveTokens:200,keepRecentTokens:10,backgroundTokens:200},
    ...(thinking ? {modelIds:['review/queue'],thinkingLevels:{'review/queue':['low','high']}} : {})};
  const worker = supervised ? ({id,action})=>action === 'release' ? {released:true} : workerState(id) : undefined;
  const fixture = await openSummary(t,{providers:[provider],draftProviders:[],mobile,worker});
  const {page,room,product,previous,covered,plan,add,calls,btn} = fixture;
  const task = {id:randomUUID(),kind:'generation',actor:'mapper@'+product.user,status:'failed',
    attempt:1,reason:'context_overflow',overflowReview:true,inputRevision:room.revision,provider:provider.name,
    prompt:'Who owns the release review?',...(thinking ?
      {modelId:'review/queue',thinkingLevel:'medium',runThinkingLevel:'high'} : {})};
  if (reads) Object.assign(task,{includeTools:true,allowToolCalls:true,retainToolResults:true});
  if (files) task.attachments=[{path:'plan/checks.md',revision:task.inputRevision,digest:digest('e')}];
  room.tasks.push(task);
  if (timed) {
    add(room,{action:'hold',taskId:task.id,requestId:task.id,wakeAt:1740000000000});
    add(room,{action:'generate',taskId:task.id,provider:task.provider,message:task.prompt,requestId:randomUUID(),
      wake:'time',activatedAt:1740000000001});
  } else {
    add(room,{action:'generate',taskId:task.id,provider:task.provider,message:task.prompt,requestId:task.id});
    add(room,{action:'claim',taskId:task.id,status:'running'});
  }
  if (reads) for(const action of ['tool_intent','tool_result']) add(room,{taskId:task.id,action,status:'running'});
  room.sessionStatus = 'failed';
  room.failureCode = task.reason;
  add(room,{action:'fail',taskId:task.id,status:'failed',reason:task.reason});
  const {id,revision} = room, result = {};
  const checks = [], generation = ()=>calls.filter(c=>c.tool==='vroom.generate');
  const runs = ()=>calls.filter(c=>c.tool==='vroom.run');
  await page.route(origin+'/api',async route=>{
    const call = route.request().postDataJSON(), {tool,args} = call;
    if (tool==='vroom.context' && 'overflowTaskId' in args) {
      checks.push(call);
      if (plan.wait) await plan.wait;
      if (plan.deny) return route.fulfill({status:403,json:{error:'Private host diagnostic'}});
      return route.fulfill({json:{id,product:product.id,revision,total:4,through:2,previousThrough:1,
        keepRecentTokens:18,hash:digest('b'),previousSummary:previous,estimatedTokens:41,retainedTokens:19,
        entries:[{id:2,sourceId:id,revision:4,role:'user',message:covered}],...plan.change}});
    }
    if (tool!=='vroom.generate' || !args.autoCompact?.overflowTaskId) return route.fallback();
    calls.push(call);
    if (result.lostBefore) return route.abort();
    if (result.deny) return route.fulfill({status:403,json:{error:'Private model diagnostic'}});
    room.compactedThrough = 2;
    add(room,{action:'compact',requestId:randomUUID(),automatic:true,message:'Operations owns release alerts.'});
    task.status = 'pending';
    delete task.reason;
    delete task.overflowReview;
    room.sessionStatus = 'working';
    delete room.failureCode;
    add(room,{action:'resume',requestId:args.requestId,taskId:task.id});
    if (result.lostAfter) return route.abort();
    return route.fulfill({json:{id,product:product.id,action:'generate',requestId:args.requestId,
      taskId:task.id,revision:room.revision,...result.change}});
  });
  const review = btn('Review overflow recovery'), approve = btn('Summarize and resume'), back = btn('Back to Vroom');
  const panel = page.locator('.auto-summary');
  await btn('Refresh').click();
  await review.waitFor();
  const preview = async ()=>{ await review.click(); await approve.waitFor() };
  return {...fixture,task,provider,checks,generation,runs,result,review,approve,back,panel,preview,revision};
}

test('phone overflow recovery reviews the exact text, resumes once and preserves both composers',async t=>{
  const {page,btn,room,task,review,approve,back,panel,checks,previous,covered,retained,revision,
    generation,runs,writes,previews} = await openOverflow(t,{mobile:true});
  await page.locator('.room-task').getByText(/Context limit exceeded/).waitFor();
  await page.locator('.room-event').getByText('Context limit exceeded').waitFor();
  const message = page.locator('#vroom-message'), prompt = page.locator('#vroom-prompt');
  await message.fill('Separate message');
  await btn('Ask model').tap();
  await prompt.fill('Unrelated new question');
  await btn('Close dialog').tap();
  await review.tap();
  await approve.waitFor();
  assert.deepEqual(await panel.locator('.body').allTextContents(),[previous,covered,task.prompt]);
  assert.ok(!(await panel.textContent()).includes(retained));
  await panel.getByText('Original prompt · Already shared').waitFor();
  await panel.getByText(/Two model calls may be billed.*without your edits/).waitFor();
  await panel.getByText(task.provider).waitFor();
  assert.ok(await panel.evaluate(el=>el.scrollWidth<=el.clientWidth && el.closest('dialog').scrollWidth<=el.closest('dialog').clientWidth));
  const check = {tool:'vroom.context',product:room.product,args:{id:room.id,revision,overflowTaskId:task.id}};
  assert.deepEqual(checks,[check]);
  assert.deepEqual([generation(),runs(),writes(),previews],[[],[],[],[]]);
  await wakeCapture(page,'Phone-overflow-recovery');
  const detached = await approve.elementHandle();
  await back.tap();
  await detached.evaluate(b=>b.click());
  assert.deepEqual(generation(),[]);
  await review.tap();
  await approve.tap();
  await page.locator('.room-response').waitFor();
  assert.deepEqual(checks,[check,check,check]);
  const requestId = generation()[0].args.requestId;
  assert.match(requestId,/^[a-f0-9-]{36}$/);
  assert.notEqual(requestId,task.id);
  assert.deepEqual(generation().map(c=>c.args),[{id:room.id,revision,provider:task.provider,prompt:task.prompt,
    requestId,autoCompact:{hash:digest('b'),share:true,overflowTaskId:task.id}}]);
  assert.deepEqual(runs().map(c=>c.args),[{id:room.id,taskId:task.id}]);
  assert.deepEqual(room.entries.slice(-3).map(e=>e.action),['compact','resume','respond']);
  assert.equal(room.tasks.length,1);
  assert.equal(room.entries.filter(e=>e.message===task.prompt).length,1);
  await page.getByText('Resumed generation after context review').waitFor();
  assert.equal(await review.count(),0);
  assert.equal(await message.inputValue(),'Separate message');
  await btn('Ask model').tap();
  assert.equal(await prompt.inputValue(),'Unrelated new question');
});

for (const mobile of [false,true]) test((mobile?'mobile':'desktop')+' overflow recovery displays frozen files and sends only the task key',async t=>{
  const {page,task,panel,approve,preview,generation,runs} = await openOverflow(t,{mobile,files:true,timed:mobile});
  await preview();
  const visible=await panel.textContent();
  assert.ok(visible.includes('plan/checks.md') && visible.includes('Revision '+task.inputRevision));
  assert.match(visible,/summary excludes them/);
  assert.ok(await panel.evaluate(el=>el.scrollWidth<=el.clientWidth));
  await approve.click();
  await page.locator('.room-response').waitFor();
  assert.equal(generation().length,1);
  assert.equal(generation()[0].args.autoCompact.overflowTaskId,task.id);
  assert.ok(!('attachments' in generation()[0].args));
  assert.equal(runs().length,1);
});

test('phone overflow recovery references saved catalog reads without sending private data',async t=>{
  const {page,task,panel,preview,approve,generation} = await openOverflow(t,{mobile:true,reads:true});
  await preview();
  assert.match(await panel.textContent(),/summary excludes catalog results/);
  await approve.click();
  await page.locator('.room-response').waitFor();
  const [request] = generation();
  assert.equal(request.args.autoCompact.overflowTaskId,task.id);
  assert.doesNotMatch(JSON.stringify(request),/retainToolResults|toolOutputs|allowToolCalls|includeTools/);
});

test('overflow recovery binds the original approved model and both thinking levels on double click',async t=>{
  const {page,task,panel,preview,approve,generation,runs} = await openOverflow(t,{thinking:true});
  await preview();
  await panel.getByText(/worker.operations \/ review\/queue.*requested medium.*effective high/).waitFor();
  await approve.evaluate(b=>{b.click();b.click()});
  await page.locator('.room-response').waitFor();
  assert.equal(generation().length,1);
  const {modelId,thinkingLevel,runThinkingLevel} = generation()[0].args;
  assert.deepEqual([modelId,thinkingLevel,runThinkingLevel],[task.modelId,task.thinkingLevel,task.runThinkingLevel]);
  assert.equal(runs().length,1);
});

test('overflow recovery requires the last failure, direct turn, ownership, idle room and live provider',async t=>{
  const {page,review,checks,generation} = await openOverflow(t,{thinking:true});
  for (const change of [
    {task:{actor:'other'}},{task:{status:'pending'}},{task:{overflowReview:false}},{task:{reason:'model_error'}},
    {task:{runThinkingLevel:'low'}},{task:{includeTools:true}},{task:{attachments:[]}},{task:{afterTaskId:randomUUID()}},
    {task:{attachments:[{path:'plan/other.md',revision:100000,digest:digest('a')}]}},
    {task:{attachments:[{path:'../other',revision:1,digest:digest('a')}]}},

    {task:{maxPolls:2}},{task:{overflowInputRevision:1}},{task:{resumeRequestId:randomUUID()}},
    {room:{activeTasks:1}},{room:{archived:true}},{last:{taskId:randomUUID()}},{last:{action:'rename'}},
    {original:{message:'Changed'}},{original:{requestId:randomUUID()}},{original:{inherited:true}},{original:{wake:'time'}},
    {provider:{allowAutoCompact:false}},{provider:{compaction:null}},{provider:{modelIds:['another']}},
    {deny:'vroom.run'},{deny:'vroom.generate'},{deny:'vroom.context'},{deny:'vroom.write'},
  ]) {
    const shown = await page.evaluate(change=>{
      const p = product, r = vrooms.current;
      const room = structuredClone(r), original = room.entries.find(e=>e.action==='generate');
      Object.assign(room.tasks[0],change.task);
      Object.assign(room,change.room);
      Object.assign(room.entries.at(-1),change.last);
      Object.assign(original,change.original);
      product = structuredClone(p);
      Object.assign(product.providers[0],change.provider);
      if (change.deny) product.permissions = product.permissions.filter(name=>name!==change.deny);
      try { return vrooms.checks(room,true).textContent.includes('Review overflow recovery') }
      finally { product = p }
    },change);
    assert.equal(shown,false,JSON.stringify(change));
  }
  assert.ok(await review.isVisible());
  assert.deepEqual([checks,generation()],[[],[]]);
});

test('overflow recovery rejects invalid plans and any cut covering the prompt or its retained predecessor',async t=>{
  const {page,room,task,plan,review,approve,checks,generation,covered,retained} = await openOverflow(t);
  const entries = [{id:2,sourceId:room.id,revision:4,role:'user',message:covered},
    {id:3,sourceId:room.id,revision:5,role:'user',message:retained}];
  for (const change of [{hash:'invalid'},{revision:1},{product:'other'},{id:randomUUID()},{previousThrough:0},
    {previousSummary:'Changed'},{total:3},{keepRecentTokens:10},{draftProviders:[]},{entries:[]},
    {entries:[{...entries[0],message:'Changed'}]},{entries,through:3},
    {entries:[...entries,{id:4,sourceId:room.id,revision:6,role:'user',message:task.prompt}],through:4}]) {
    plan.change = change;
    const before = checks.length;
    await review.click();
    await page.locator('dialog[open]').waitFor({state:'detached'});
    await review.waitFor();
    assert.equal(checks.length,before+1);
    assert.equal(await approve.count(),0);
  }
  assert.deepEqual(generation(),[]);
});

test('overflow recovery rechecks the prompt, plan, provider and grants before dispatch',async t=>{
  const {page,preview,approve,plan,provider,room,task,product,generation,runs} = await openOverflow(t);
  const unavailable = async ()=>{
    await approve.click();
    await page.locator('dialog[open]').waitFor({state:'detached'});
    await page.getByText(/Recovery unavailable/).waitFor();
    assert.deepEqual([generation(),runs()],[[],[]]);
  };
  await preview();
  plan.change = {hash:digest('c')};
  await unavailable();
  plan.change = null;
  await preview();
  plan.deny = true;
  await unavailable();
  assert.ok(!(await page.locator('body').textContent()).includes('Private host diagnostic'));
  plan.deny = false;
  await preview();
  task.prompt = room.entries.find(e=>e.action==='generate').message = 'Edited elsewhere';
  await unavailable();
  await preview();
  provider.compaction.reserveTokens++;
  await unavailable();
  await preview();
  product.permissions = product.permissions.filter(k=>k!=='vroom.context');
  await unavailable();
});

test('overflow recovery ignores late plan replies and cancelled final checks',async t=>{
  const {page,btn,review,approve,back,plan,preview,generation,runs} = await openOverflow(t);
  for (const confirm of [false,true]) {
    if (confirm) await preview();
    const gate = Promise.withResolvers();
    plan.wait = gate.promise;
    const read = page.waitForRequest(r=>r.method()==='POST' && r.postDataJSON().args.overflowTaskId);
    try {
      await (confirm ? approve : review).click();
      await read;
      await (confirm ? back : btn('Close dialog')).click();
    } finally { gate.resolve() }
    plan.wait = null;
    await review.waitFor();
  }
  await btn('Ask model').click();
  await page.locator('#vroom-prompt').waitFor();
  assert.deepEqual([generation(),runs()],[[],[]]);
});

test('overflow recovery retries the identical reviewed request after an ambiguous failure',async t=>{
  const {page,preview,approve,plan,generation,runs,result} = await openOverflow(t);
  result.lostBefore = true;
  for (const attempt of [1,2]) {
    await preview();
    assert.equal(generation().length,attempt-1);
    await approve.click();
    await approve.waitFor({state:'detached'});
    await page.getByText(/Recovery could not be confirmed/).waitFor();
    assert.equal(generation().length,attempt);
    assert.deepEqual(runs(),[]);
  }
  assert.deepEqual(generation()[0],generation()[1]);
  result.lostBefore = false;
  plan.change = {hash:digest('d')};
  await preview();
  await approve.click();
  await page.locator('.room-response').waitFor();
  assert.notEqual(generation()[2].args.requestId,generation()[0].args.requestId);
  assert.equal(runs().length,1);
});

test('overflow recovery reconciles a lost or mismatched receipt without running another task',async t=>{
  const {page,btn,preview,approve,review,result,generation,runs,task} = await openOverflow(t);
  result.deny = true;
  await preview();
  await approve.click();
  await page.getByText(/Recovery could not be confirmed/).waitFor();
  assert.ok(!(await page.locator('body').textContent()).includes('Private model diagnostic'));
  result.deny = false;
  result.change = {taskId:randomUUID()};
  await preview();
  await approve.click();
  await btn('Resume generation').waitFor();
  assert.equal(await review.count(),0);
  assert.deepEqual(runs(),[]);
  assert.equal(generation().length,2);
  await btn('Resume generation').click();
  await page.locator('.room-response').waitFor();
  assert.deepEqual(runs().map(c=>c.args.taskId),[task.id]);
});

test('supervised overflow recovery leaves the resumed turn to the worker after transport loss',async t=>{
  const {btn,preview,approve,review,result,generation,runs,task} = await openOverflow(t,{supervised:true});
  result.lostAfter = true;
  await preview();
  await approve.click();
  await btn('Abort generation').waitFor();
  assert.equal(await btn('Resume generation').count(),0);
  assert.equal(await review.count(),0);
  assert.equal(task.status,'pending');
  assert.deepEqual(runs(),[]);
  assert.equal(generation().length,1);
});

async function openSummaryDraft(t,{mobile = false,plain = false,draftRetry} = {}) {
  const provider = plain ? modelProviders[0] : {...modelProviders[0],modelIds:['review/v2:fast'],
    thinkingLevels:{'review/v2:fast':['off','high']}};
  const offer = {...provider,draftRetry};
  const fixture = await openSummary(t,{mobile,providers:[provider,modelProviders[1]],draftProviders:[offer]});
  const {page,btn} = fixture;
  const drafts = [], reply = {text:'Operations owns alerts. Verify retries before release.'};
  await page.route(origin+'/api',async route => {
    const request = route.request().postDataJSON();
    if (!['draft_summary','cancel_summary'].includes(request.args.action)) return route.fallback();
    drafts.push(request);
    const {id,revision,hash,requestId,provider,modelId} = request.args;
    const receipt = {product:request.product,id,revision,hash,requestId,through:2,provider,
      ...(reply.outcome || {model:modelId || 'queue-model',text:reply.text}),...reply.change};
    if (reply.wait) await reply.wait;
    if (reply.lost) return route.abort();
    await route.fulfill({json:receipt});
  });
  const panel = page.locator('.summary-draft'), picker = panel.getByLabel('Draft provider');
  const author = page.getByLabel('Your summary'), focus = panel.getByLabel(/Focus \(optional/);
  const openDraft = async () => {
    await btn('Summarize context').click();
    await panel.locator('summary').click();
    assert.equal(await picker.locator('option').count(),2);
    assert.ok(await btn('Send text for draft').isDisabled());
    await picker.selectOption({index:1});
  };
  await openDraft();
  return {...fixture,drafts,reply,panel,author,focus,picker,offer,openDraft,send:btn('Send text for draft')};
}

test('desktop context summary sends only approved draft settings and shares only reviewed edits',async t => {
  const {page,room,btn,calls,author,focus,send,panel,drafts,reply,writes} = await openSummaryDraft(t);
  const level = panel.getByLabel('Thinking level');
  assert.deepEqual(await level.locator('option').allTextContents(),['off','high']);
  await level.selectOption('high');
  const revision = room.revision;
  await author.fill('My unsaved work');
  await focus.fill('📍'.repeat(64)+'a');
  await send.click();
  assert.equal(await focus.evaluate(el=>el.validity.valid),false);
  await focus.fill('📍'.repeat(64));
  await focus.press('Enter');
  assert.equal(drafts.length,0);
  reply.text = '<img src=x onerror=alert(1)> Private model response';
  await send.click();
  const use = btn('Replace my text with draft');
  await use.waitFor();
  assert.equal(await panel.locator('.body').textContent(),reply.text);
  assert.equal(await panel.locator('img').count(),0);
  assert.equal(await author.inputValue(),'My unsaved work');
  assert.equal(room.revision,revision);
  const requestId = drafts[0].args.requestId;
  assert.match(requestId,/^[0-9a-f-]{36}$/);
  assert.deepEqual(drafts,[{tool:'vroom.write',product:room.product,args:{id:room.id,revision,requestId,
    action:'draft_summary',hash:digest('b'),keepRecentTokens:256,provider:'worker.summary',
    modelId:'review/v2:fast',thinkingLevel:'high',focus:'📍'.repeat(64)}}]);
  assert.deepEqual(writes(),[]);
  await use.click();
  assert.equal(await author.inputValue(),reply.text);
  assert.equal(await btn('Save summary').count(),0);
  const message = 'Reviewed. Operations will verify retries before release.';
  await author.fill(message);
  await btn('Review summary').click();
  assert.equal(await page.getByRole('dialog').locator('.body').textContent(),message);
  assert.deepEqual(writes(),[]);
  await btn('Save summary').click();
  await page.getByText('Summarized through message 2').waitFor();
  assert.deepEqual(writes().map(c=>c.args),[{id:room.id,revision,requestId:writes()[0].args.requestId,
    action:'compact',message,keepRecentTokens:256,hash:digest('b')}]);
  assert.notEqual(writes()[0].args.requestId,requestId);
  assert.ok(calls.every(call=>!['vroom.generate','vroom.run'].includes(call.tool)));
});

test('keyboard product details focuses New Vroom or Overview, with Escape returning to the same card',async t=>{
  const {page}=await openMap(t,{prepare:products=>{
    for (const p of products) {p.permissions.push('vroom.read');p.vrooms=[]}
    products[0].permissions.push('vroom.write');
  }});
  for (const [card,key,selector] of [[dispatch,'Space','#inspector .new-vroom'],[returns,'Enter','#overview']]) {
    const button=page.locator(card+' .node-main');
    await button.focus();
    await page.keyboard.press(key);
    assert.ok(await page.locator(selector).evaluate(el=>document.activeElement===el));
    assert.equal(await page.locator('#inspector .new-vroom').count(),Number(card===dispatch));
    await page.keyboard.press('Escape');
    assert.ok(await button.evaluate(el=>document.activeElement===el));
    assert.ok(await page.locator('aside').isHidden());
  }
});

test('keyboard creation focuses the composer for the confirmed room without changing pointer behavior',async t=>{
  const {page,room,btn,product,calls}=await openVroom(t);
  const input=page.locator('#vroom-message');
  const active=()=>input.evaluate(el=>el===document.activeElement);
  assert.equal(await active(),false);
  await input.fill('Keep this room draft.');
  await btn('Back to map').click();
  await page.keyboard.press('Enter');
  await btn('New Vroom').waitFor();
  await page.keyboard.press('Enter');
  await page.getByLabel('Vroom title').waitFor();
  await page.keyboard.type('Keyboard review');
  await page.keyboard.press('Enter');
  await page.getByRole('heading',{name:'Keyboard review'}).waitFor();
  assert.equal(await active(),true);
  assert.equal(await input.inputValue(),'');
  const created=calls.filter(r=>r.args.action==='create').at(-1);
  assert.deepEqual(Object.keys(created.args).sort(),['action','id','requestId','revision','title']);
  assert.notEqual(created.args.id,room.id);
  assert.equal(created.product,product.id);
  await btn('Back to map').click();
  await page.locator('#inspector .room-link[data-room="'+room.id+'"]').click();
  assert.equal(await input.inputValue(),'Keep this room draft.');
});

test('compact command completion on a phone inserts text locally and respects edit scope',async t=>{
  const {page,btn,product,previews,calls}=await openSummary(t);
  const input=page.locator('#vroom-message'), insert=btn('Insert /compact');
  for (const value of ['/', '/co','/cmpt']) {
    await input.fill(value);
    assert.ok(await insert.isVisible());
    await input.press('Escape');
    assert.ok(await insert.isHidden());
    assert.equal(await input.inputValue(),value);
  }
  for (const value of [' /co','Check /co','/compact now','/other']) {
    await input.fill(value);
    assert.ok(await insert.isHidden());
  }
  await input.fill('/com');
  await insert.tap();
  assert.equal(await input.inputValue(),'/compact ');
  assert.ok(await input.evaluate(el=>el===document.activeElement));
  assert.deepEqual(previews,[]);
  await input.fill('/co');
  product.permissions=product.permissions.filter(p=>p!=='vroom.context');
  await btn('Refresh').tap();
  await btn('Summarize context').waitFor({state:'detached'});
  assert.ok(await insert.isHidden());
  assert.equal(calls.filter(c=>c.args.action==='message').length,0);
});

test('compact command carries focus into the first eligible cut and clears it on edits',async t=>{
  const {page,btn,previews,calls}=await openSummary(t,{noCut:true,providers:[modelProviders[0]],draftProviders:[modelProviders[0]]});
  const input=page.locator('#vroom-message'), budget=page.getByLabel('Recent tokens to keep');
  await input.fill('/compact Check delayed orders');
  await btn('Review context').tap();
  await page.getByText(/No older messages to summarize/).waitFor();
  await budget.fill('3');
  await btn('Update preview').tap();
  const focus=page.getByLabel(/Focus \(optional/);
  await focus.waitFor();
  assert.equal(await focus.inputValue(),'Check delayed orders');
  await budget.fill('2');
  await btn('Update preview').tap();
  await page.locator('.summary-draft summary').tap();
  assert.equal(await focus.inputValue(),'');
  assert.deepEqual(previews.map(p=>p.args.keepRecentTokens),[256,3,2]);
  assert.ok(!JSON.stringify([previews,calls]).includes('Check delayed orders'));
});

test('compact command opens a manual review from the composer and shares only an explicitly saved note',async t=>{
  const {page,btn,previews,room,calls,writes}=await openSummary(t,{mobile:false});
  const input=page.locator('#vroom-message');
  await input.fill('/compact');
  await btn('Review context').click();
  const author=page.getByLabel('Your summary');
  await author.waitFor();
  assert.equal(await input.inputValue(),'');
  assert.equal(await author.inputValue(),'');
  assert.deepEqual(previews.map(p=>p.args),[{id:room.id,revision:room.revision,keepRecentTokens:256}]);
  assert.deepEqual(writes(),[]);
  await author.fill('Retain the dispatch decision.');
  await btn('Review summary').click();
  assert.deepEqual(writes(),[]);
  await btn('Save summary').click();
  await page.getByText('Summarized through message 2').waitFor();
  assert.equal(writes().length,1);
  assert.equal(writes()[0].args.message,'Retain the dispatch decision.');
  assert.ok(!JSON.stringify(calls).includes('/compact'));
});

test('compact command keeps phone focus private until explicit draft approval and never auto-shares',async t=>{
  const {page,btn,previews,calls,writes,focus,author,picker,drafts,send}=await openSummaryDraft(t,{mobile:true});
  await btn('Close dialog').tap();
  const input=page.locator('#vroom-message');
  const focusText='Check SLA 42! 📦';
  await input.fill('/compact   '+focusText+'  ');
  await input.press('Control+Enter');
  await focus.waitFor();
  assert.equal(await focus.inputValue(),focusText);
  assert.equal(await picker.inputValue(),'');
  assert.ok(await send.isDisabled());
  assert.equal(await author.inputValue(),'');
  assert.ok(!JSON.stringify([calls,previews,drafts]).includes(focusText));
  assert.equal(await page.locator('dialog pre').getByText(focusText).count(),0);
  assert.equal(await page.evaluate(text=>JSON.stringify([localStorage,sessionStorage]).includes(text),focusText),false);
  await picker.selectOption({index:1});
  await send.tap();
  await btn('Use draft').waitFor();
  assert.deepEqual(drafts.map(c=>c.args.focus),[focusText]);
  assert.equal(await author.inputValue(),'');
  await btn('Close dialog').tap();
  assert.deepEqual(writes(),[]);
  assert.ok(!JSON.stringify(calls).includes(focusText));
});

test('compact command blocks invalid private focus and preserves ordinary messages with similar names',async t=>{
  const {page,previews,calls,btn}=await openSummary(t,{mobile:false});
  const input=page.locator('#vroom-message');
  assert.equal(await input.getAttribute('autocomplete'),'off');
  assert.equal(await input.getAttribute('spellcheck'),'false');
  for(const text of ['/compact A\nB','/compact A\tB','/compact '+'📦'.repeat(65),'  /compact secret','/COMPACT secret',
      '\u200b/compact secret','/compact\u200b secret','/com\u2060pact secret','/compact\u200bsecret',
      '\u200e  /COMPACT\u2069 secret','／ｃｏｍｐａｃｔ secret']){
    await input.fill(text);
    await input.press('Control+Enter');
    assert.equal(await input.inputValue(),text);
    assert.ok(await page.locator('#notice').isVisible());
    assert.ok(!(await page.getByRole('dialog').isVisible()));
  }
  assert.deepEqual(previews,[]);
  assert.equal(calls.filter(c=>c.args.action==='message').length,0);
  await input.fill('/compactly written');
  await btn('Post message').click();
  await page.locator('.room-post .body').filter({hasText:'/compactly written'}).waitFor();
  assert.deepEqual(calls.filter(c=>c.args.action==='message').map(c=>c.args.message),['/compactly written']);
});

test('compact command preserves the local input on a declined preview and does not retry as a post',async t=>{
  const {page,previews,calls}=await openSummary(t,{deny:true});
  const input=page.locator('#vroom-message');
  await input.fill('/compact keep private');
  await input.press('Control+Enter');
  await page.getByText('Summary access denied',{exact:true}).waitFor();
  assert.equal(await input.inputValue(),'/compact keep private');
  assert.equal(previews.length,1);
  assert.ok(!JSON.stringify([calls,previews]).includes('keep private'));
});

test('compact command cannot publish instructions when summarization is unavailable',async t=>{
  const {page,room,add,calls,btn,previews}=await openSummary(t);
  room.tasks.push({id:randomUUID(),status:'pending',kind:'generation',attempt:0});
  add(room,{action:'message',message:'Task started.'});
  await btn('Refresh').click();
  await page.getByText('Task started.',{exact:true}).waitFor();
  await page.locator('#vroom-message').fill('/compact private');
  await btn('Review context').tap();
  await page.getByText('Context review is unavailable for this Vroom.').waitFor();
  assert.deepEqual(previews,[]);
  assert.ok(!JSON.stringify(calls).includes('/compact'));
});

async function compactTile(t) {
  const f=await openSummaryDraft(t,{mobile:true});
  const {page,btn,room}=f;
  await btn('Close dialog').tap();
  await page.locator('#vroom-message').fill('Existing room draft.');
  const layout=await dashboardPreferences(page);
  await btn('Dashboard').tap();
  const host=page.locator('#dashboard-host');
  const input=host.getByLabel('Dashboard command');
  const enter=async text=>{await input.fill(text);await input.press('Enter')};
  await host.locator('.tile').first().waitFor();
  const select=async()=>{
    await enter('select Queue reliability');
    await layout.tile('room:dispatch:'+room.id).waitFor();
  };
  return {...f,host,input,enter,select};
}

test('compact command in mobile dashboard respects selection and leaves the existing room draft untouched',async t=>{
  const {page,host,enter,select,focus,btn,previews,calls,drafts}=await compactTile(t);
  const text='Customer SLA decisions';
  await enter('/compact '+text);
  await host.getByText('Select an idle Vroom with context review access.').waitFor();
  assert.ok(!(await host.locator('.log').textContent()).includes(text));
  await select();
  await enter('/com\u200bpact '+text);
  await host.getByText('Retype /compact in lowercase at the start of the line.').waitFor();
  assert.ok(!(await host.locator('.log').textContent()).includes(text));
  assert.ok(!JSON.stringify([previews,calls,drafts]).includes(text));
  await enter('/compact '+text);
  await focus.waitFor();
  assert.equal(await focus.inputValue(),text);
  assert.equal(await page.locator('#vroom-message').inputValue(),'Existing room draft.');
  assert.ok(!JSON.stringify([previews,calls,drafts]).includes(text));
  assert.equal(drafts.length,0);
  await btn('Close dialog').tap();
  assert.equal(await page.locator('#vroom-message').inputValue(),'Existing room draft.');
});

test('compact command discards a stale tile selection before opening a review',async t=>{
  const {page,room,add,previews,enter,select,calls,drafts}=await compactTile(t);
  await select();
  const prior=previews.length;
  add(room,{action:'message',message:'New information.'});
  await enter('/compact Pending customer actions');
  await page.getByText('The Vroom or your access changed. Review the room before using /compact.').waitFor();
  assert.equal(previews.length,prior);
  assert.ok(!JSON.stringify([previews,calls,drafts]).includes('Pending customer actions'));
  assert.ok(!(await page.getByRole('dialog').isVisible()));
});

test('phone context summary retries an ambiguous draft privately and clears it on dismissal',async t => {
  const {page,btn,room,author,panel,drafts,reply,send,writes,openDraft} = await openSummaryDraft(t,{mobile:true,plain:true});
  reply.lost = true;
  assert.equal(await panel.getByLabel('Thinking level').isVisible(),false);
  await send.tap();
  await btn('Retry draft').waitFor();
  reply.lost = false;
  await btn('Retry draft').tap();
  await btn('Use draft').waitFor();
  assert.deepEqual(drafts.map(d=>d.args),Array(2).fill({action:'draft_summary',provider:'worker.summary',
    id:room.id,revision:room.revision,hash:digest('b'),keepRecentTokens:256,requestId:drafts[0].args.requestId}));
  assert.equal(await author.inputValue(),'');
  assert.ok(await panel.evaluate(el=>el.scrollWidth<=el.clientWidth && el.closest('dialog').scrollWidth<=el.closest('dialog').clientWidth));
  await page.getByRole('heading',{name:'Messages to summarize · 1'}).evaluate(el=>{
    el.scrollIntoView({block:'start'});
    el.closest('dialog').scrollTop -= 8;
  });
  await wakeCapture(page,'Phone-summary-draft');
  await btn('Use draft').tap();
  assert.equal(await author.inputValue(),reply.text);
  await btn('Close dialog').tap();
  await openDraft();
  assert.equal(await author.inputValue(),'');
  assert.equal(await panel.locator('.body').count(),0);
  assert.equal(await page.evaluate(text=>JSON.stringify([localStorage,sessionStorage]).includes(text),reply.text),false);
  assert.equal(drafts.length,2);
  assert.deepEqual(writes(),[]);
});

test('context summary requires a matching provider offer and current run and generation grants',async t => {
  const offer = [modelProviders[0]];
  const {page,btn,product,writes} = await openSummary(t,{providers:modelProviders,draftProviders:offer});
  const permissions = product.permissions;
  for (const grant of ['vroom.run','vroom.generate','']) {
    product.permissions = permissions.filter(p=>p!==grant);
    if (!grant) offer[0] = {...modelProviders[0],modelIds:['unapproved-model']};
    await btn('Refresh').tap();
    await btn('Summarize context').tap();
    await page.getByLabel('Your summary').waitFor();
    assert.equal(await page.locator('.summary-draft').count(),0);
    await btn('Close dialog').tap();
  }
  assert.deepEqual(writes(),[]);
});

test('context summary refuses mismatched or invalid draft receipts and never leaks rejected text',async t => {
  const {page,btn,author,focus,send,panel,reply,drafts,writes} = await openSummaryDraft(t);
  reply.text = 'Rejected private response';
  for (const change of [{id:randomUUID()},{revision:42},{product:'returns'},{requestId:randomUUID()},
       {hash:digest('e')},{through:1},{provider:'worker.operations'},{model:'other'},{text:' '},
       {text:'📍'.repeat(257)},{text:'contains\x01control'}]) {
    reply.change = change;
    await focus.fill('Request '+drafts.length);
    await send.click();
    await btn('Retry draft').waitFor();
    assert.equal(await panel.locator('.body').count(),0);
    assert.equal(await author.inputValue(),'');
    assert.ok(!(await page.getByRole('dialog').textContent()).includes(reply.text));
  }
  assert.equal(new Set(drafts.map(d=>d.args.requestId)).size,drafts.length);
  assert.deepEqual(writes(),[]);
});

test('context summary clears the model choice on budget change and checks provider access before sending',async t => {
  const {page,product,author,picker,send,panel,drafts,writes} = await openSummaryDraft(t);
  await author.fill('Keep this work');
  const budget = page.getByLabel('Recent tokens to keep');
  await budget.fill('1');
  await budget.fill('256');
  await panel.locator('summary').click();
  assert.equal(await picker.inputValue(),'');
  assert.ok(await send.isDisabled());
  assert.equal(await author.inputValue(),'Keep this work');
  await picker.selectOption({index:1});
  product.providers = [modelProviders[1]];
  await send.click();
  await panel.waitFor({state:'detached'});
  assert.equal(drafts.length,0);
  assert.deepEqual(writes(),[]);
});

test('context summary discards a late draft on dismissal or revoked generation access',async t => {
  const {page,product,btn,panel,reply,send,drafts,writes,openDraft} = await openSummaryDraft(t);
  for (const revoke of [false,true]) {
    let release;
    reply.wait = new Promise(resolve=>{release=resolve});
    const sent = page.waitForRequest(r=>r.method()==='POST' && r.postDataJSON().args.action==='draft_summary');
    await send.click();
    await sent;
    try {
      assert.ok(await send.isDisabled());
      if (revoke) product.permissions = product.permissions.filter(p=>p!=='vroom.generate');
      else {
        await btn('Close dialog').click();
        await openDraft();
      }
    } finally { release() }
    if (revoke) await panel.waitFor({state:'detached'});
    assert.ok(!(await page.locator('body').textContent()).includes(reply.text));
  }
  assert.equal(drafts.length,2);
  assert.deepEqual(writes(),[]);
});

async function openSummaryRetry(t,{mobile=false,plain=true,maxRetries=3}={}) {
  const draftRetry = {maxRetries,baseDelayMs:2000,maxAgentDelayMs:3000};
  const fixture = await openSummaryDraft(t,{mobile,plain,draftRetry});
  const {page,panel,btn,reply} = fixture;
  const {at} = await wakeClock(page);
  const start = at-60000;
  const wait = (attempt=1,from=start,reason='transient')=>({status:'retry',attempt,maxRetries,
    retry:{from,at:from+(attempt===1 ? 2000 : 3000),reason}});
  reply.outcome = wait();
  const consent = panel.getByRole('checkbox',{name:/Retry automatically/});
  assert.equal(await consent.isChecked(),false);
  await panel.getByText('Retry automatically while this panel is open. Up to '+(maxRetries+1)+' attempts. Each may incur charges.').waitFor();
  return {...fixture,consent,cancel:btn('Cancel retry'),start,wait};
}

test('phone context summary retries only opted requests at approved deadlines with the same UUID',async t => {
  const {page,room,btn,send,cancel,panel,author,focus,consent,reply,drafts,writes,wait,start} =
    await openSummaryRetry(t,{mobile:true});
  const revision = room.revision;
  await focus.fill('Release risks');
  await consent.check();
  assert.equal(drafts.length,0);
  await send.tap();
  await cancel.waitFor();
  assert.ok(await send.isHidden());
  assert.ok(await panel.evaluate(el=>el.scrollWidth<=el.clientWidth && el.closest('dialog').scrollWidth<=el.closest('dialog').clientWidth));
  await page.getByRole('heading',{name:'Messages to summarize · 1'}).evaluate(el=>{
    el.scrollIntoView({block:'start'});
    el.closest('dialog').scrollTop -= 8;
  });
  await wakeCapture(page,'Phone-summary-retry');
  await page.clock.fastForward(1999);
  assert.equal(drafts.length,1);
  reply.outcome = wait(2,start+2000,'interrupted');
  await page.clock.fastForward(1);
  await panel.getByText(/Attempt 2 of 4 paused/).waitFor();
  await page.clock.fastForward(2999);
  assert.equal(drafts.length,2);
  reply.outcome = undefined;
  await page.clock.fastForward(1);
  await btn('Use draft').waitFor();
  assert.deepEqual(drafts,Array(3).fill({tool:'vroom.write',product:room.product,args:{
    action:'draft_summary',id:room.id,revision,requestId:drafts[0].args.requestId,hash:digest('b'),
    keepRecentTokens:256,provider:'worker.summary',focus:'Release risks',allowDraftRetry:true}}));
  assert.equal(await author.inputValue(),'');
  assert.equal(await cancel.count(),0);
  assert.equal(await page.evaluate(()=>JSON.stringify([localStorage,sessionStorage]).includes('Release risks')),false);
  await page.clock.fastForward(10000);
  assert.equal(drafts.length,3);
  assert.equal(room.revision,revision);
  assert.deepEqual(writes(),[]);
});

test('context summary honors a provider wait without starting a fresh request',async t => {
  const {page,btn,send,cancel,consent,reply,drafts,start,wait} = await openSummaryRetry(t);
  const receipt = wait();
  receipt.retry = {...receipt.retry,at:start+2750,retryAfterMs:2750};
  reply.outcome = receipt;
  await consent.check();
  await send.click();
  await cancel.waitFor();
  await page.clock.fastForward(2749);
  assert.equal(drafts.length,1);
  reply.outcome = undefined;
  await page.clock.fastForward(1);
  await btn('Use draft').waitFor();
  assert.deepEqual(drafts,[drafts[0],drafts[0]]);
});

test('context summary cancellation reuses the opted request and cannot become a draft after a lost reply',async t => {
  const {page,author,send,consent,focus,cancel,panel,reply,drafts,writes,btn} = await openSummaryRetry(t,{plain:false});
  await author.fill('Keep my work');
  await focus.fill('Operations');
  await panel.getByLabel('Thinking level').selectOption('high');
  await consent.check();
  await send.click();
  const stale = await cancel.elementHandle();
  reply.lost = true;
  await cancel.click();
  const again = btn('Retry cancellation');
  await again.waitFor();
  await page.clock.fastForward(5000);
  assert.equal(drafts.length,2);
  reply.lost = false;
  reply.outcome = {status:'cancelled',text:'Private details'};
  await again.click();
  await panel.getByText(/Could not confirm cancellation/).waitFor();
  assert.ok(!(await panel.textContent()).includes('Private details'));
  reply.outcome = {status:'cancelled'};
  await again.click();
  await panel.getByText(/Retry cancelled/).waitFor();
  const first = drafts[0].args;
  assert.equal(first.allowDraftRetry,true);
  assert.equal(first.modelId,'review/v2:fast');
  assert.equal(first.thinkingLevel,'high');
  assert.deepEqual(drafts.slice(1).map(r=>r.args),Array(3).fill({...first,action:'cancel_summary'}));
  assert.equal(await consent.isChecked(),false);
  assert.equal(await author.inputValue(),'Keep my work');
  await stale.evaluate(b=>b.click());
  await page.clock.fastForward(10000);
  assert.equal(drafts.length,4);
  reply.outcome = undefined;
  await send.click();
  await btn('Replace my text with draft').waitFor();
  assert.notEqual(drafts.at(-1).args.requestId,first.requestId);
  assert.ok(!('allowDraftRetry' in drafts.at(-1).args));
  assert.deepEqual(writes(),[]);
});

test('context summary rejects unexpected waiting receipts and malformed retry offers',async t => {
  const {page,offer,send,panel,cancel,btn,drafts} = await openSummaryRetry(t);
  await send.click();
  await btn('Retry draft').waitFor();
  assert.ok(!('allowDraftRetry' in drafts[0].args));
  assert.equal(await cancel.count(),0);
  await page.clock.fastForward(5000);
  assert.equal(drafts.length,1);
  const policy = offer.draftRetry;
  for (const bad of [{maxRetries:9},{maxRetries:0},{baseDelayMs:0},{baseDelayMs:1.1},
       {maxAgentDelayMs:600001},{maxAgentDelayMs:null},{extra:true}]) {
    await btn('Close dialog').click();
    offer.draftRetry = {...policy,...bad};
    await btn('Summarize context').click();
    await page.getByLabel('Your summary').waitFor();
    assert.equal(await panel.count(),0);
  }
  assert.equal(drafts.length,1);
});

test('context summary refuses tampered retry metadata, stale timestamps and provider diagnostics',async t => {
  const {page,panel,btn,focus,reply,consent,send,cancel,drafts,start,wait} = await openSummaryRetry(t);
  const {retry} = wait();
  for (const change of [{requestId:randomUUID()},{hash:digest('e')},{through:3},{provider:'worker.other'},
      {attempt:2},{maxRetries:4},{attempt:1.5},{code:'private diagnostic'},{text:'private diagnostic'},
      {retry:{...retry,reason:'private diagnostic'}},{retry:{...retry,code:'private diagnostic'}},
      {retry:{...retry,at:start+2001}},{retry:{...retry,at:String(retry.at)}},
      {retry:{...retry,retryAfterMs:2000}},
      {retry:{...retry,retryAfterMs:2500}},
      {retry:{...retry,retryAfterMs:2500,at:start+2500,reason:'interrupted'}},
      {retry:{...retry,retryAfterMs:3001,at:start+3001}},
      {retry:{...retry,retryAfterMs:'2500',at:start+2500}},
      {retry:{...retry,retryAfterMs:4294969796,at:start+2500}},
      {retry:{from:start-4000,at:start-2000,reason:'transient'}},wait(1,start+5000)]) {
    reply.change = change;
    await focus.fill('Draft '+drafts.length);
    await consent.check();
    await send.click();
    await btn('Retry draft').waitFor();
    assert.equal(await cancel.count(),0);
    assert.ok(!(await page.getByRole('dialog').textContent()).includes('private diagnostic'));
    assert.equal(await panel.locator('.body').count(),0);
  }
  const count = drafts.length;
  await page.clock.fastForward(10000);
  assert.equal(drafts.length,count);
});

test('context summary accepts a just-due receipt once and stops at a repeated or exhausted attempt',async t => {
  const {page,btn,consent,send,cancel,reply,drafts,start,wait,focus} = await openSummaryRetry(t,{maxRetries:1});
  reply.outcome = wait(1,start-2200);
  await consent.check();
  await send.click();
  await cancel.waitFor();
  await page.clock.fastForward(999);
  assert.equal(drafts.length,1);
  reply.outcome = wait(1,start+1000);
  await page.clock.fastForward(1);
  await btn('Retry draft').waitFor();
  assert.deepEqual(drafts[0],drafts[1]);
  await focus.fill('Different request');
  await consent.check();
  await send.click();
  await cancel.waitFor();
  reply.outcome = wait(2,start+3000);
  await page.clock.fastForward(2000);
  await btn('Retry draft').waitFor();
  await page.clock.fastForward(10000);
  assert.equal(drafts.length,4);
  assert.deepEqual(drafts[2],drafts[3]);
  assert.notEqual(drafts[0].args.requestId,drafts[2].args.requestId);
});

test('context summary stops pending retries when focus, level, consent, panel or dialog changes',async t => {
  const {page,btn,consent,panel,picker,send,cancel,reply,drafts,wait,focus,writes} = await openSummaryRetry(t,{plain:false});
  const level = panel.getByLabel('Thinking level');
  for (const change of [()=>focus.fill('New focus'),()=>level.selectOption('high'),()=>consent.uncheck(),
      ()=>panel.locator('summary').click(),()=>btn('Close dialog').click()]) {
    reply.outcome = wait(1,await page.evaluate(()=>Date.now()));
    await consent.check();
    await send.click();
    await cancel.waitFor();
    const n = drafts.length;
    await change();
    await cancel.waitFor({state:'detached'});
    await page.clock.fastForward(5000);
    assert.equal(drafts.length,n);
    if (await panel.count()) {
      if (!await panel.evaluate(el=>el.open)) {
        await panel.locator('summary').click();
        await picker.selectOption({index:1});
      }
      assert.equal(await consent.isChecked(),false);
    }
  }
  assert.equal(drafts.length,5);
  assert.deepEqual(writes(),[]);
});

test('context summary revalidates the retry offer and drops a late reply after revocation',async t => {
  const {page,product,offer,openDraft,panel,send,consent,cancel,reply,wait,drafts,writes} = await openSummaryRetry(t);
  await consent.check();
  await send.click();
  await cancel.waitFor();
  offer.draftRetry.maxRetries = 2;
  await page.clock.fastForward(2000);
  await panel.waitFor({state:'detached'});
  assert.equal(drafts.length,1);
  offer.draftRetry.maxRetries = 3;
  await openDraft();
  reply.outcome = wait(1,await page.evaluate(()=>Date.now()));
  await consent.check();
  await send.click();
  await cancel.waitFor();
  let release;
  reply.wait = new Promise(resolve=>{release=resolve});
  reply.outcome = undefined;
  const started = page.waitForRequest(r=>r.method()==='POST' && r.postDataJSON().args.action==='draft_summary');
  try {
    await page.clock.fastForward(2000);
    await started;
    product.permissions = product.permissions.filter(p=>p!=='vroom.run');
  } finally { release() }
  await panel.waitFor({state:'detached'});
  assert.ok(!(await page.locator('body').textContent()).includes(reply.text));
  assert.equal(drafts.length,3);
  assert.deepEqual(writes(),[]);
});

test('context summary requires an explicit retry if access checks outlast the wake window',async t => {
  const {page,btn,consent,send,cancel,reply,drafts,writes} = await openSummaryRetry(t);
  await consent.check();
  await send.click();
  await cancel.waitFor();
  let release;
  const held = new Promise(resolve=>{release=resolve});
  await page.route(origin+'/api',async route=>{
    if (route.request().postDataJSON().tool === 'vroom.context') await held;
    await route.fallback();
  });
  const checking = page.waitForRequest(r=>r.method()==='POST' && r.postDataJSON().tool==='vroom.context');
  try {
    await page.clock.fastForward(2000);
    await checking;
    await page.clock.fastForward(1001);
  } finally { release() }
  await btn('Retry draft').waitFor();
  assert.equal(drafts.length,1);
  reply.outcome = undefined;
  await btn('Retry draft').click();
  await btn('Use draft').waitFor();
  assert.deepEqual(drafts,[drafts[0],drafts[0]]);
  assert.deepEqual(writes(),[]);
});

// A key delivered while confirming text can have isComposing=false in
// WebKit. Dispatch it as a keyboard event so Chromium exercises the same
// field and document handlers. Real presses below also check native editing.
async function dispatchRoomKey(field,options) {
  return field.evaluate((el,{consumed,...options}) => {
    const event = new KeyboardEvent('keydown',{
      bubbles:true,cancelable:true,key:'Enter',keyCode:13,...options,
    });
    if (consumed) event.preventDefault();
    el.dispatchEvent(event);
    return event.defaultPrevented;
  },options);
}

test('composer reserves input-method keys and posts exactly once per explicit shortcut', async t => {
  const {page,calls,room} = await openVroom(t,false,modelProviders);
  const input = page.locator('#vroom-message');
  const posts = () => calls.filter(c => c.args.action === 'message').map(c => c.args.message);
  await input.fill('入力');
  for (const held of [{ctrlKey:true},{metaKey:true}]) {
    for (const options of [{keyCode:229,isComposing:false},{isComposing:true},{consumed:true},{repeat:true}]) {
      assert.equal(await dispatchRoomKey(input,{...held,...options}),!!(options.consumed || options.repeat));
    }
  }
  assert.equal(await input.inputValue(),'入力');
  assert.deepEqual(posts(),[]);
  await input.press('Enter');
  assert.equal(await input.inputValue(),'入力\n');
  await input.pressSequentially('Ready');
  await input.press('Control+Enter');
  await page.locator('.room-post').waitFor();
  assert.deepEqual(posts(),['入力\nReady']);
  assert.equal(await input.inputValue(),'');
  await input.fill('Second message');
  await input.press('Meta+Enter');
  await page.locator('.room-post').nth(1).waitFor();
  assert.deepEqual(posts(),['入力\nReady','Second message']);
  assert.equal(room.messageCount,2);
  assert.ok(!calls.some(c => c.tool === 'vroom.generate' || c.tool === 'vroom.run'));
});

// The host's one-entry watch is only a change signal. Keep probe payloads
// separate from the authoritative map summaries and full transcript reads.
async function openFollowRoom(t,mobile=false) {
  const fixture=await openVroom(t,mobile);
  const {page,room,btn,calls}=fixture;
  await wakeClock(page);
  const probes=[], reads=[];
  const button=btn('Follow room');
  const watch=({tool,args})=>tool==='vroom.read' && 'since' in args;
  const signal='Probe-only message. Do not display.';
  const reply={change:false};
  await page.route(origin+'/api',async route=>{
    const request=route.request().postDataJSON();
    if (!watch(request)) {
      if (request.tool==='map.view' || request.tool==='vroom.read') reads.push(request);
      return route.fallback();
    }
    probes.push(request);
    const {id,since}=request.args;
    const entries=reply.change?[{revision:since+1,action:'message',message:signal}]:[];
    if (reply.deny) return route.fulfill({status:403,json:{error:signal}});
    return route.fulfill({json:{id,since,product:request.product,entries,...reply.override}});
  });
  const expected=since=>({tool:'vroom.read',product:room.product,args:{id:room.id,since,limit:1}});
  const waitFor=async (match,act)=>{
    const response=page.waitForResponse(r=>r.url()===origin+'/api' && match(r.request().postDataJSON()));
    await act();
    await (await response).finished();
    await page.evaluate(()=>document.readyState);
  };
  const probe=act=>waitFor(watch,act);
  const reconcile=act=>waitFor(r=>r.tool==='map.view',act);
  const toggle=()=>mobile?button.tap():button.click();
  const pressed=async value=>assert.equal(await button.getAttribute('aria-pressed'),String(value));
  const untouched=async ()=>{
    assert.ok(!calls.some(c=>c.tool==='vroom.write' && c.args.action!=='create' ||
      ['vroom.generate','vroom.run','vroom.worker'].includes(c.tool)));
    assert.ok(!(await page.locator('body').textContent()).includes(signal));
  };
  return {...fixture,button,toggle,pressed,reply,expected,probes,reads,probe,reconcile,untouched};
}

test('Follow room probes only on opt-in and catches up from the authorized transcript without losing a selection',async t=>{
  const {page,room,add,toggle,pressed,reply,expected,probes,reads,probe,untouched}=await openFollowRoom(t);
  await pressed(false);
  await page.clock.runFor(4000);
  assert.deepEqual(probes,[]);
  const base=room.revision;
  await probe(toggle);
  await pressed(true);
  assert.deepEqual(probes,[expected(base)]);
  const input=page.locator('#vroom-message');
  await input.fill('Private draft');
  await input.evaluate(el=>el.setSelectionRange(2,7,'backward'));
  await page.clock.runFor(1999);
  assert.equal(probes.length,1);
  assert.deepEqual(reads,[]);
  reply.change=true;
  for (const message of ['Update one','Update two']) add(room,{action:'message',message});
  await probe(()=>page.clock.runFor(1));
  const rows=page.locator('.room-post .body');
  await rows.nth(1).waitFor();
  assert.deepEqual(await rows.allTextContents(),['Update one','Update two']);
  assert.deepEqual(reads,[{tool:'map.view',args:{uiLanguages:await page.evaluate(()=>[...navigator.languages])}},{tool:'vroom.read',product:room.product,args:{id:room.id}}]);
  assert.deepEqual(await input.evaluate(el=>[el.value,el===document.activeElement,
    el.selectionStart,el.selectionEnd,el.selectionDirection]),['Private draft',true,2,7,'backward']);
  await pressed(true);
  reply.change=false;
  await probe(()=>page.clock.runFor(2000));
  assert.deepEqual(probes,[expected(base),expected(base),expected(base+2)]);
  assert.equal(reads.length,2);
  await toggle();
  await pressed(false);
  await page.clock.runFor(4500);
  assert.equal(probes.length,3);
  await untouched();
});

test('Follow room on a phone suspends probes inside a dialog and in a hidden tab',async t=>{
  const {page,btn,toggle,pressed,probes,probe,reconcile,untouched}=await openFollowRoom(t,true);
  await page.setViewportSize({width:320,height:810});
  await probe(toggle);
  await pressed(true);
  assert.ok(await page.locator('#board').evaluate(el=>el.scrollWidth<=el.clientWidth));
  await btn('Build Vroom context').tap();
  await page.getByRole('dialog',{name:'Vroom context'}).waitFor();
  await page.clock.runFor(4500);
  assert.equal(probes.length,1);
  const hidden=value=>page.evaluate(value=>{
    Object.defineProperty(document,'hidden',{configurable:true,value});
    document.dispatchEvent(new Event('visibilitychange'));
  },value);
  await hidden(true);
  await btn('Close dialog').tap();
  await page.clock.runFor(4500);
  assert.equal(probes.length,1);
  await reconcile(()=>hidden(false));
  await probe(()=>page.clock.runFor(2500));
  await pressed(true);
  assert.ok(probes.length>=2);
  await toggle();
  await untouched();
});

async function holdFollowReply(page) {
  // Hold an already decoded reply, so an abort alone cannot mask a late
  // completion reaching a different view. The original HTTP call still runs.
  await page.evaluate(()=>{
    const original=request, gate=Promise.withResolvers();
    window.releaseProbe=gate.resolve;
    request=async (...args)=>{
      const result=await original(...args);
      if (args[0]==='vroom.read' && 'since' in args[1]) await gate.promise;
      return result;
    };
  });
}

test('Follow room schedules the next probe two seconds after a slow response finishes',async t=>{
  const {page,probe,toggle,probes,reads,untouched}=await openFollowRoom(t);
  await holdFollowReply(page);
  await probe(toggle);
  await page.clock.runFor(5500);
  assert.equal(probes.length,1);
  await page.evaluate(()=>window.releaseProbe());
  await page.clock.runFor(1999);
  assert.equal(probes.length,1);
  await probe(()=>page.clock.runFor(1));
  assert.equal(probes.length,2);
  assert.deepEqual(reads,[]);
  await toggle();
  await untouched();
});

for (const exit of ['off','switch']) test('Follow room ignores a delayed probe after '+exit+' and never overlaps reads',async t=>{
  const {page,room,btn,reply,probe,toggle,pressed,probes,reads,untouched}=await openFollowRoom(t);
  reply.change=true;
  await holdFollowReply(page);
  await probe(toggle);
  await page.clock.runFor(5500);
  assert.equal(probes.length,1);
  if (exit==='off') await toggle();
  else {
    await btn('Back to map').click();
    await btn('New Vroom').click();
    await page.getByLabel('Vroom title').fill('Second room');
    await btn('Create Vroom').click();
    await page.getByRole('heading',{name:'Second room'}).waitFor();
    assert.notEqual(await page.locator('.vroom-workspace').getAttribute('data-room'),room.id);
  }
  await pressed(false);
  const count=reads.length;
  await page.evaluate(()=>window.releaseProbe());
  await page.clock.runFor(4500);
  await pressed(false);
  assert.equal(probes.length,1);
  assert.equal(reads.length,count);
  await untouched();
});

test('Follow room stops and reconciles malformed watch envelopes before another opt-in',async t=>{
  const {page,room,toggle,pressed,probes,reads,reply,reconcile,untouched}=await openFollowRoom(t);
  const next={revision:room.revision+1};
  for (const override of [{product:'returns'},{id:randomUUID()},{since:room.revision+1},
    {entries:[{revision:room.revision+2}]},{entries:[next,next]},{entries:null}]) {
    reply.override=override;
    const count=probes.length;
    await reconcile(toggle);
    await pressed(false);
    await page.clock.runFor(2500);
    assert.equal(probes.length,count+1);
    assert.equal(reads.filter(r=>r.tool==='map.view').length,count+1);
  }
  await untouched();
});

test('Follow room discards revoked room access after a denied probe',async t=>{
  const {page,product,btn,reply,toggle,probe,probes,reads,untouched}=await openFollowRoom(t);
  await probe(toggle);
  await page.locator('#vroom-message').fill('Local unsent message');
  product.permissions=['map.view'];
  product.vrooms=[];
  reply.deny=true;
  await page.clock.runFor(2000);
  await page.locator(dispatch).waitFor();
  assert.equal(await btn('Follow room').count(),0);
  assert.equal(await page.locator('.vroom-workspace, #vroom-message, .room-preview').count(),0);
  await page.clock.runFor(4500);
  assert.equal(probes.length,2);
  assert.deepEqual(reads,[{tool:'map.view',args:{uiLanguages:await page.evaluate(()=>[...navigator.languages])}}]);
  await untouched();
});

test('Follow room stops when the authorized snapshot marks the room archived',async t=>{
  const {page,btn,add,room,reply,toggle,probe,probes,untouched}=await openFollowRoom(t);
  await probe(toggle);
  add(room,{action:'archive'});
  reply.change=true;
  await page.clock.runFor(2000);
  await page.getByText('This Vroom is archived.').waitFor();
  assert.equal(await btn('Follow room').count(),0);
  await page.clock.runFor(4500);
  assert.equal(probes.length,2);
  await untouched();
});

function workerState(id,status='running',generation=1) {
  return {kind:'state',id,status,generation,idle:status === 'running',holds:1};
}

async function openWorkerRoom(t,answer = ({id}) => workerState(id)) {
  const fixture = await openVroom(t,false,[modelProviders[0]],args =>
    args.action === 'release' ? {released:true} : answer(args));
  const {page,calls} = fixture;
  const requests = () => calls.filter(r => r.tool === 'vroom.worker');
  const status = state => page.locator('.room-worker-status[role=status]').filter({hasText:'Worker ' + state}).waitFor();
  const until = action => page.waitForResponse(res => {
    if (res.url() !== origin + '/api') return false;
    const request = res.request().postDataJSON();
    return request.tool === 'vroom.worker' && request.args.action === action;
  });
  return {...fixture,requests,status,until};
}

test('supervised room follows a replacement on the same view after a dropped link', async t => {
  const answers = [['running',1],['reconnecting',1],['running',2]];
  const {page,requests,status,until,btn} = await openWorkerRoom(t,({id}) => workerState(id,...answers.shift()));
  await status('running');
  const first = requests()[0].args.view;
  const dropped = until('renew');
  await page.clock.fastForward(10000);
  await dropped;
  await status('reconnecting');
  assert.equal(await btn('Retry worker').isVisible(),false);
  const restored = until('renew');
  await page.clock.fastForward(2000);
  await restored;
  await status('running');
  assert.deepEqual(requests().map(r => r.args.action),['attach','renew','renew']);
  assert.ok(requests().every(r => r.args.view === first));
  assert.deepEqual(answers,[]);
});

test('supervised room renews one view and releases on hide, page exit and navigation', async t => {
  const {page,room,requests,status,until,btn} = await openWorkerRoom(t);
  await status('running');
  const {view} = requests()[0].args;
  assert.match(view,/^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/);
  const message = (action,key=view) => ({tool:'vroom.worker',product:'dispatch',args:{id:room.id,view:key,action}});
  const renewed = until('renew');
  await page.clock.fastForward(10000);
  await renewed;
  assert.deepEqual(requests(),[message('attach'),message('renew')]);
  const visibility = hidden => page.evaluate(hidden => {
    Object.defineProperty(document,'hidden',{configurable:true,value:hidden});
    document.dispatchEvent(new Event('visibilitychange'));
  },hidden);
  const released = until('release');
  await visibility(true);
  await released;
  await page.clock.fastForward(40000);
  assert.deepEqual(requests().slice(2),[message('release')]);
  const reopened = until('attach');
  await visibility(false);
  await reopened;
  await status('running');
  const next = requests().at(-1).args.view;
  assert.notEqual(next,view);
  const left = until('release');
  await btn('Back to map').click();
  await left;
  assert.deepEqual(requests().slice(3),[message('attach',next),message('release',next)]);
  await page.locator('.room-preview [data-room]').click();
  await status('running');
  const third = requests().at(-1).args.view;
  assert.ok(![view,next].includes(third));
  const closed = until('release');
  await page.evaluate(() => window.dispatchEvent(new PageTransitionEvent('pagehide')));
  await closed;
  assert.deepEqual(requests().slice(5),[message('attach',third),message('release',third)]);
});

test('supervised room releases on archive or revoked permission and never attaches to a read-only view', async t => {
  const {page,product,requests,status,until,btn} = await openWorkerRoom(t);
  await status('running');
  const archived = until('release');
  await page.locator('.vroom-settings summary').click();
  await btn('Archive').click();
  await btn('Archive Vroom').click();
  await archived;
  await page.getByText('This Vroom is archived.').waitFor();
  assert.equal(await page.locator('.room-worker').count(),0);
  await page.locator('.vroom-settings summary').click();
  await btn('Restore').click();
  await btn('Restore Vroom').click();
  await status('running');
  const revoked = until('release');
  product.permissions = ['map.view','vroom.read'];
  await page.evaluate(() => refresh(active,true));
  await revoked;
  await page.getByText('Read-only access').waitFor();
  await page.clock.fastForward(15000);
  assert.equal(await page.locator('.room-worker').count(),0);
  assert.deepEqual(requests().map(r => r.args.action),['attach','release','attach','release']);
});

test('supervised room reconnects, recovers an expired view and retries failed workers only by request', async t => {
  let denied = false, attaches = 0, retried = false;
  const {page,requests,status,btn,until} = await openWorkerRoom(t,({id,action}) => {
    if (!denied) { denied = true; return null }
    if (action === 'attach') attaches++;
    if (action === 'renew' && attaches === 1) return {expired:true};
    if (action === 'retry') {
      retried = true;
      return workerState(id,'starting',3);
    }
    return workerState(id,attaches === 1 || retried ? 'running' : 'failed',retried ? 3 : attaches);
  });
  await status('unavailable');
  await page.clock.fastForward(10000);
  assert.deepEqual(requests().map(r=>r.args.action),['attach']);
  await btn('Reconnect worker').click();
  await status('running');
  await page.clock.fastForward(10000);
  await status('failed');
  assert.deepEqual(requests().map(r=>r.args.action),['attach','attach','renew','attach']);
  const renewed = until('renew');
  await page.clock.fastForward(10000);
  await renewed;
  assert.ok(!retried);
  await btn('Retry worker').click();
  await status('starting');
  await page.clock.fastForward(2100);
  await status('running');
  assert.equal(requests().filter(r => r.args.action === 'retry').length,1);
  assert.equal(new Set(requests().map(r => r.args.view)).size,1);
});

test('supervised room releases a late attachment without disturbing a newer view of the same room', async t => {
  const first = Promise.withResolvers();
  const delayed = Promise.withResolvers();
  let initial = true;
  const {page,btn,status,requests,until} = await openWorkerRoom(t,async ({id,view}) => {
    if (!initial) return workerState(id);
    initial = false;
    first.resolve(view);
    await delayed.promise;
    return workerState(id,'failed');
  });
  await status('starting');
  const prior = await first.promise;
  const left = until('release');
  let cleanup;
  try {
    await btn('Back to map').click();
    await left;
    await page.locator('.room-preview [data-room]').click();
    await status('running');
    assert.notEqual(requests().at(-1).args.view,prior);
    // Release can reach the server before the original attach commits.
    cleanup = until('release');
  } finally { delayed.resolve() }
  await cleanup;
  assert.deepEqual(requests().filter(r => r.args.action === 'release').map(r => r.args.view),[prior,prior]);
  await status('running');
  assert.equal(await btn('Retry worker').count(),0);
});

test('supervised room queues prompts and checks once, then refreshes results without losing focus', async t => {
  const {page,room,btn,status,requests,calls,add} = await openWorkerRoom(t);
  await status('running');
  await btn('Run context check').click();
  await btn('Abort check').waitFor();
  assert.equal(await btn('Resume check').count(),0);
  await btn('Ask model').click();
  await page.locator('#vroom-prompt').fill('Review alert ownership.');
  await btn('Generate response').click();
  await btn('Abort generation').waitFor();
  assert.equal(await btn('Resume generation').count(),0);
  assert.equal(calls.filter(c => c.args.action === 'submit').length,1);
  assert.equal(calls.filter(c => c.tool === 'vroom.generate').length,1);
  assert.equal(room.tasks.length,2);
  assert.ok(room.tasks.every(task => task.status === 'pending'));
  const input = page.locator('#vroom-message');
  await input.fill('Local draft');
  for (const task of room.tasks) Object.assign(task,{status:'completed',attempt:1});
  const task = room.tasks[1];
  add(room,{action:'respond',taskId:task.id,provider:task.provider,model:'fixture-model',message:'Review the queue.'});
  await page.clock.fastForward(2200);
  await page.locator('.room-response').waitFor();
  assert.equal(await input.inputValue(),'Local draft');
  assert.ok(await input.evaluate(el => el === document.activeElement));
  assert.equal(await page.locator('.room-task').filter({hasText:'completed'}).count(),2);
  assert.ok(!calls.some(c => c.tool === 'vroom.run'));
  assert.equal(requests().filter(r => r.args.action === 'attach').length,1);
});

for (const mobile of [false,true]) test('live response steps yield to a committed answer on '+(mobile?'mobile':'desktop'),async t=>{
  const {page,room,product,btn,add,calls}=await openVroom(t,mobile,[modelProviders[0]]);
  const provider=modelProviders[0].name, model='fixture-model', taskId=randomUUID();
  const thought={kind:'thought',at:1,id:'t:1',streaming:true};
  const tool={kind:'call',at:1,id:'call:0',toolCall:'call:0',name:'lookup'};
  const task={id:taskId,kind:'generation',actor:'mapper@'+product.user,provider,
    status:'running',attempt:1,streamSteps:{before:[thought],after:[]}};
  room.tasks.push(task);
  add(room,{action:'generate',taskId,provider,message:'Review the release.'});
  add(room,{action:'claim',taskId,attempt:1});
  room.entries.unshift({inherited:true,sourceId:randomUUID(),revision:2,action:'respond',
    actor:task.actor,at:room.entries[0].at,taskId,provider,model,
    result:{model,stopReason:'length',inputTokens:30,outputTokens:0}});
  const card=page.locator('.room-live-preview');
  const refresh=async()=>{
    add(room,{action:'preview',taskId,attempt:1});
    await btn('Refresh').click();
  };
  await refresh();
  await card.getByText('Thinking…',{exact:true}).waitFor();
  assert.equal(await card.locator('.body').count(),0);
  thought.streaming=false;
  task.streamSteps.before.push(tool);
  await refresh();
  await card.getByText('Preparing tool · lookup',{exact:true}).waitFor();
  assert.deepEqual(await card.locator('.room-live-step').allTextContents(),['Thinking complete','Preparing tool · lookup']);
  task.streamSteps.before.pop();
  task.streamSteps.after.push(tool);
  task.preview={model,text:'Review <strong>Billing</strong>'};
  await refresh();
  await card.locator('.body').waitFor();
  assert.deepEqual(await card.locator('.room-live-step,.body').allTextContents(),
    ['Thinking complete',task.preview.text,'Preparing tool · lookup']);
  assert.equal(await card.locator('button,a,.body strong,[data-entry-revision]').count(),0);
  // Entries have caught up while the previous task snapshot is still live.
  add(room,{action:'respond',taskId,provider,model,role:'assistant',message:'Ready after review.',
    result:{model,inputTokens:20,outputTokens:3,stopReason:'stop'}});
  await btn('Refresh').click();
  const answer=page.locator('.room-response .body');
  await answer.waitFor();
  assert.deepEqual(await answer.allTextContents(),['Ready after review.']);
  assert.equal(await card.count(),0);
  assert.equal(calls.filter(call=>['vroom.run','vroom.generate'].includes(call.tool)).length,0);
});

test('live generation checkpoints show one plain-text preview and preserve the focused draft', async t => {
  const {page,product,room,btn,status,requests,calls,add} = await openWorkerRoom(t);
  await status('running');
  product.permissions.push('vroom.handoff');
  await btn('Ask model').click();
  await page.getByText(/including partial responses/).waitFor();
  await page.locator('#vroom-prompt').fill('Review alert ownership.');
  await btn('Generate response').click();
  await btn('Abort generation').waitFor();
  const input = page.locator('#vroom-message');
  await input.fill('Local draft');
  await input.evaluate(el => el.setSelectionRange(2,7,'backward'));
  const task = room.tasks[0];
  const model = 'fixture-model', text = '<img src=x> Review the queue.';
  Object.assign(task,{status:'running',attempt:1,preview:{model,text}});
  add(room,{action:'claim',taskId:task.id,attempt:1});
  add(room,{action:'preview',taskId:task.id,attempt:1});
  await page.clock.fastForward(2200);
  const preview = page.locator('.room-live-preview');
  await preview.waitFor();
  assert.match(await preview.textContent(),/Generating · fixture-model.*Partial response · Untrusted model output/);
  assert.equal(await preview.locator('.body').innerText(),text);
  assert.equal(await page.locator('.room-partial img, .room-partial button, .room-partial[data-entry-revision], .room-response').count(),0);
  assert.equal(await page.locator('.room-generation .copy-reference').count(),1);
  task.preview.text += '\nConfirm the owner.';
  for (let i=0; i<55; i++) add(room,{action:'preview',taskId:task.id,attempt:1});
  await page.clock.fastForward(2200);
  await preview.filter({hasText:'Confirm the owner.'}).waitFor();
  assert.equal(await preview.locator('.body').innerText(),task.preview.text);
  assert.equal(await page.locator('.room-event').count(),2);
  assert.equal(await page.getByRole('button',{name:/Load earlier entries/}).count(),0);
  assert.equal(await input.inputValue(),'Local draft');
  assert.deepEqual(await input.evaluate(el => [el === document.activeElement,
    el.selectionStart,el.selectionEnd,el.selectionDirection]),[true,2,7,'backward']);
  task.status = 'completed';
  const message = task.preview.text + ' Ready for review.';
  delete task.preview;
  add(room,{action:'respond',taskId:task.id,provider:task.provider,model,message});
  await page.clock.fastForward(2200);
  await page.locator('.room-response').waitFor();
  assert.equal(await page.locator('.room-response .body').innerText(),message);
  assert.equal(await page.locator('.room-partial').count(),0);
  assert.ok(!calls.some(c => c.tool === 'vroom.run'));
  assert.equal(requests().filter(r => r.args.action === 'attach').length,1);
});

for (const mobile of [false,true]) test((mobile ? 'mobile' : 'desktop') + ' completion signals keep receipts out of message actions', async t => {
  const {page,room,product,btn,add,calls} = await openVroom(t,mobile,[modelProviders[0]]);
  product.permissions.push('vroom.handoff');
  const provider = modelProviders[0].name, model = 'qwen3:0.6b';
  const finish = (prompt,message,stopReason,inputTokens,outputTokens,overflow) => {
    const taskId = randomUUID();
    const result = {model,inputTokens,outputTokens,stopReason,...(overflow ? {contextOverflow:true} : {}),
      ...(mobile && stopReason==='length' ? {recoverableLength:true} : {})};
    room.tasks.push({id:taskId,kind:'generation',actor:'mapper@' + product.user,provider,status:'completed',attempt:1,result});
    add(room,{action:'generate',taskId,provider,message:prompt});
    add(room,{action:'claim',taskId,attempt:1});
    add(room,{action:'respond',taskId,provider,model,role:'assistant',status:'completed',result,...(message ? {message} : {})});
  };
  finish('Who reviewed the route?','The dispatch team.','stop',1000,4);
  finish('When was it updated?','The last change was on <b>Friday</b>.','stop',1001,9,true);
  finish('Check the handoff.','Verify the courier','length',995,3);
  // The same request ID is legal in a parent and a fork.
  room.entries.unshift({inherited:true,sourceId:randomUUID(),revision:2,action:'respond',
    actor:'mapper@'+product.user,at:room.entries[0].at,
    taskId:room.tasks.at(-1).id,provider,model,result:{model,stopReason:'length',inputTokens:900,outputTokens:0}});
  finish('Review remaining context.','','length',990,0,true);
  await btn('Refresh').click();
  const log = page.locator('.vroom-log');
  const receipt = mobile ? 'No text returned. The model stopped early with little context space left.' :
    'No text returned. The prompt used at least 99% of the context window.';
  await log.getByText(receipt,{exact:true}).waitFor();
  const item = log.locator('.room-receipt').last();
  assert.ok(await item.evaluate(el => {
    const icon = el.querySelector('svg').getBoundingClientRect();
    const text = el.querySelector('span').getBoundingClientRect();
    return icon.right <= text.left && icon.bottom > text.top && icon.top < text.bottom;
  }));
  assert.deepEqual(await log.locator('.room-response .body').allTextContents(),
    ['The dispatch team.','The last change was on <b>Friday</b>.','Verify the courier']);
  assert.equal(await log.locator('.room-response .body b').count(),0);
  const warnings = ['Reported input exceeded the context window.',mobile ?
    'The answer stopped early. Review it before continuing.' : 'Output limit reached. The answer may be incomplete.'];
  assert.deepEqual(await log.locator('.room-completion').allTextContents(),warnings);
  assert.deepEqual(await page.locator('.room-task .room-completion').allTextContents(),[receipt,...warnings.reverse()]);
  assert.equal(await log.locator('[data-entry-revision]').count(),7);
  assert.equal(await log.locator('.copy-reference').count(),7);
  assert.ok(await log.evaluate(el => el.scrollWidth <= el.clientWidth));
  assert.ok(!calls.some(c => c.tool === 'vroom.run' || c.tool === 'vroom.generate'));
});

test('mobile interrupted generation snapshots remain separate from new attempts and accepted messages', async t => {
  const {page,room,product,btn,add} = await openVroom(t,true,modelProviders);
  await page.setViewportSize({width:320,height:810});
  product.permissions.push('vroom.handoff');
  const task = {id:'fixture',actor:'mapper@' + product.user,kind:'generation',provider:'worker.summary',
    status:'running',attempt:3,preview:{model:'model-3',text:'<img src=x> ' + 'x'.repeat(200)}};
  room.tasks.push(task);
  const event = (action,attempt,interrupted) => add(room,{action,taskId:task.id,attempt,interrupted});
  add(room,{action:'generate',taskId:task.id,provider:task.provider,message:'Review alert ownership.'});
  event('claim',1);
  event('preview',1);
  event('fail',1,{model:'model-1',text:'<b>Earlier attempt</b>'});
  event('claim',2);
  event('preview',2);
  event('claim',3,{model:'model-2',text:'Second attempt'});
  event('preview',3);
  await btn('Refresh').tap();
  const history = page.locator('.room-interrupted .body');
  await page.locator('.room-live-preview').waitFor();
  assert.deepEqual(await history.allTextContents(),['<b>Earlier attempt</b>','Second attempt']);
  assert.equal(await page.locator('.room-live-preview .body').textContent(),task.preview.text);
  assert.ok(await page.locator('.vroom-log').evaluate(el => el.scrollWidth <= el.clientWidth));
  event('abort',3,task.preview);
  delete task.preview;
  await page.evaluate(() => refresh(active,true));
  assert.deepEqual(await history.allTextContents(),['<b>Earlier attempt</b>','Second attempt','<img src=x> ' + 'x'.repeat(200)]);
  assert.equal(await page.locator('.room-interrupted').filter({hasText:'Interrupted'}).count(),3);
  assert.equal(await page.locator('.room-partial :is(b,img,button), .room-live-preview, .room-response').count(),0);
  assert.equal(await page.locator('.vroom-log [data-entry-revision]').count(),1);
  assert.equal(await page.locator('.vroom-log .copy-reference').count(),1);
  assert.ok(await page.locator('.vroom-log').evaluate(el => el.scrollWidth <= el.clientWidth));
});

async function wakeClock(page) {
  const local = '2028-03-14T14:30';
  const at = await page.evaluate(value => Date.parse(value),local);
  await page.clock.install({time:new Date(at - 120000)});
  await page.clock.pauseAt(new Date(at - 60000));
  return {local,at};
}

async function wakeCapture(page,name) {
  const dir = process.env.VROOM_WAKE_SHOTS;
  if (!dir) return;
  // Allow the transient touch highlight to fade before the optional capture.
  await page.evaluate(() => document.activeElement?.blur());
  await page.waitForTimeout(400);
  await page.screenshot({path:dir + '/' + name + '.png',animations:'disabled'});
}

for (const mobile of [false,true]) test((mobile ? 'mobile' : 'desktop') +
  ' scheduled prompts keep drafts and use a separate manual start when due', async t => {
  const {page,btn,room,product,calls,add} = await openVroom(t,mobile,[modelProviders[0]]);
  const {local,at} = await wakeClock(page);
  const click = mobile ? 'tap' : 'click', screen = mobile ? 'mobile' : 'desktop';
  const prompt = 'Summarize the queue risks for our operations review.';
  const time = page.locator('#vroom-wake-at'), text = page.locator('#vroom-prompt');
  const draft = page.locator('#vroom-message');
  await draft.fill('Separate draft');
  await btn('Ask model')[click]();
  await text.fill(prompt);
  await page.getByText('Schedule',{exact:true})[click]();
  await time.fill('2028-03-14T14:29');
  await btn('Schedule prompt')[click]();
  assert.ok(!calls.some(c => c.tool === 'vroom.generate'));
  assert.ok(await time.evaluate(el => !el.validity.valid));
  await time.fill(local);
  await page.getByText('Hold',{exact:true})[click]();
  assert.equal(await time.inputValue(),'');
  await page.getByText('Schedule',{exact:true})[click]();
  assert.equal(await time.inputValue(),local);
  await btn('Close dialog')[click]();
  await btn('Ask model')[click]();
  assert.ok(await page.getByRole('radio',{name:'Schedule'}).isChecked());
  assert.equal(await time.inputValue(),local);
  assert.equal(await text.inputValue(),prompt);
  assert.ok(await page.locator('dialog').evaluate(el => el.scrollWidth <= el.clientWidth));
  await wakeCapture(page,screen+'-schedule');
  add(room,{action:'message',message:'The alert threshold is now 30 seconds.'});
  await btn('Schedule prompt')[click]();
  await page.getByText(/Review the current revision/).waitFor();
  assert.equal(await time.inputValue(),local);
  assert.equal(await text.inputValue(),prompt);
  await btn('Schedule prompt')[click]();
  const status = page.locator('.room-wake[role=status]'), start = btn('Start generation');
  await status.filter({hasText:'Scheduled for'}).waitFor();
  const task = room.tasks[0], requestId = task.id;
  assert.equal(room.tasks.length,1);
  assert.deepEqual(calls.filter(c => c.tool === 'vroom.generate').map(c => c.args),
    [1,2].map(revision => ({id:room.id,revision,requestId,provider:product.providers[0].name,prompt,wakeAt:at})));
  assert.equal(room.entries.at(-1).action,'hold');
  assert.ok(!('message' in room.entries.at(-1)));
  assert.equal(await page.locator('.room-generation').count(),0);
  assert.equal(await btn('Queue follow-up').count(),0);
  assert.equal(await btn('Release prompt').count(),0);
  assert.ok(await start.isDisabled());
  await draft.focus();
  await page.clock.fastForward(59999);
  assert.ok(await start.isDisabled());
  await page.clock.fastForward(1);
  await status.filter({hasText:'Ready to start'}).waitFor();
  assert.ok(await start.isEnabled());
  assert.ok(await draft.evaluate(el => el===document.activeElement));
  assert.equal(await draft.inputValue(),'Separate draft');
  assert.ok(!calls.some(c => c.tool==='vroom.run'));
  await start[click]();
  await page.locator('.room-response').waitFor();
  assert.equal(room.tasks.length,1);
  assert.equal(room.entries.at(-2).wake,'time');
  assert.equal(await page.locator('.room-generation .body').innerText(),prompt);
  assert.deepEqual(calls.filter(c => c.tool==='vroom.run').map(c => c.args),[{id:room.id,taskId:requestId}]);
});

test('mobile held prompts require the owner, current grants, explicit release and separate start', async t => {
  const {page,room,product,calls,add,btn} = await openVroom(t,true,[modelProviders[0]]);
  const {local,at} = await wakeClock(page);
  const prompt = 'Identify the owner of each alert before the review.';
  await btn('Ask model').tap();
  await page.locator('#vroom-prompt').fill(prompt);
  await page.getByText('Hold',{exact:true}).tap();
  await page.getByLabel('Release deadline (optional)').fill(local);
  await wakeCapture(page,'mobile-hold');
  await page.setViewportSize({width:320,height:810});
  assert.ok(await page.locator('dialog').evaluate(el => el.scrollWidth <= el.clientWidth));
  await btn('Hold prompt').tap();
  const release = btn('Release prompt');
  await release.waitFor();
  await btn('View Vroom tasks').tap();
  assert.ok(await page.locator('.room-checks h3').evaluate(el=>el===document.activeElement));
  const task = room.tasks[0], owner = task.actor;
  assert.deepEqual(calls.find(c => c.tool === 'vroom.generate').args,
    {id:room.id,revision:1,requestId:task.id,provider:task.provider,prompt,waitForRelease:true,wakeAt:at});
  assert.equal(await btn('Start generation').count(),0);
  assert.equal(await btn('Queue follow-up').count(),0);
  for (const grant of ['vroom.write','vroom.run','vroom.generate']) {
    product.permissions = product.permissions.filter(p => p!==grant);
    await btn('Refresh').tap();
    await release.waitFor({state:'detached'});
    // Revocation clears the old view before fetching the room under
    // the new grants. Check both actions on the restored room.
    await page.locator('main:not([inert]) .room-heading').waitFor();
    assert.equal(await release.count(),0);
    assert.equal(await btn('Abort generation').count(),grant==='vroom.write' ? 0 : 1);
    product.permissions.push(grant);
    await btn('Refresh').tap();
    await release.waitFor();
  }
  product.providers = [];
  await btn('Refresh').tap();
  await release.waitFor({state:'detached'});
  product.providers = [modelProviders[0]];
  task.actor = 'other@' + product.user;
  add(room,{action:'message',message:'Ready for review.'});
  await btn('Refresh').tap();
  await page.getByText('Ready for review.').waitFor();
  assert.equal(await release.count(),0);
  assert.equal(await btn('Abort generation').count(),0);
  task.actor = owner;
  add(room,{action:'message',message:'The owner has reviewed the alerts.'});
  await btn('Refresh').tap();
  await release.tap();
  await btn('Keep on hold').tap();
  assert.ok(!calls.some(c => c.args.action==='release'));
  await release.tap();
  await btn('Confirm release').tap();
  await page.getByText('Released · Ready to start').waitFor();
  const signal = calls.find(c => c.args.action==='release');
  assert.deepEqual(signal,{tool:'vroom.write',product:product.id,args:{id:room.id,revision:4,
    action:'release',taskId:task.id,requestId:signal.args.requestId}});
  assert.match(signal.args.requestId,/^[a-f0-9-]{36}$/);
  assert.ok(!calls.some(c => c.tool==='vroom.run'));
  await page.clock.fastForward(61000);
  assert.equal(await btn('Close expired hold').count(),0);
  await btn('Start generation').tap();
  await page.locator('.room-response').waitFor();
  assert.equal(room.entries.at(-2).wake,'signal');
  assert.equal(room.tasks.length,1);
  assert.equal(calls.filter(c => c.tool==='vroom.run').length,1);
});

test('expired holds block late confirmation and settle without dispatching a model prompt', async t => {
  const {page,room,calls,btn} = await openVroom(t,false,[modelProviders[0]]);
  const {local} = await wakeClock(page);
  await btn('Ask model').click();
  await page.locator('#vroom-prompt').fill('Run a final readiness check.');
  await page.getByText('Hold',{exact:true}).click();
  await page.getByLabel('Release deadline (optional)').fill(local);
  await btn('Hold prompt').click();
  await btn('Release prompt').waitFor();
  await wakeCapture(page,'desktop-held');
  await btn('Release prompt').click();
  await wakeCapture(page,'desktop-release');
  await page.clock.fastForward(60000);
  await btn('Confirm release').click();
  await page.getByText(/Release unavailable/).waitFor();
  await btn('Close dialog').click();
  assert.equal(await btn('Release prompt').count(),0);
  assert.equal(await btn('Start generation').count(),0);
  assert.ok(!calls.some(c => c.tool==='vroom.run' || c.args.action==='release'));
  await btn('Close expired hold').click();
  await page.locator('.room-event').filter({hasText:'Release deadline passed'}).waitFor();
  assert.equal(room.tasks[0].reason,'release_expired');
  assert.equal(room.tasks[0].attempt,0);
  assert.equal(room.messageCount,0);
  assert.equal(calls.filter(c => c.tool==='vroom.run').length,1);
});

test('supervised holds allow release or abort without an expiry or manual model run', async t => {
  const {page,room,calls,btn} = await openWorkerRoom(t);
  for (const prompt of ['Lost receipt','Review the queue.']) {
    await btn('Ask model').click();
    await page.locator('#vroom-prompt').fill(prompt);
    await page.getByText('Hold',{exact:true}).click();
    await btn('Hold prompt').click();
    await page.getByText('On hold · No deadline').waitFor();
    assert.equal(room.tasks.at(-1).prompt,prompt);
    assert.ok(!('wakeAt' in calls.filter(c => c.tool==='vroom.generate').at(-1).args));
    if (prompt === 'Lost receipt') {
      await btn('Abort generation').click();
      await page.getByText('Aborted generation').waitFor();
    }
  }
  await btn('Release prompt').click();
  await btn('Confirm release').click();
  await page.getByText('Released · Ready to start').waitFor();
  assert.equal(await btn('Start generation').count(),0);
  assert.ok(!calls.some(c => c.tool==='vroom.run'));
  assert.equal(room.tasks.length,2);
});

test('Vroom model prompts use a selected worker and leave ordinary messages independent', async t => {
  const {page,room,btn,calls,stats} = await openVroom(t,true,modelProviders);
  await page.setViewportSize({width:320,height:810});
  const input = page.locator('#vroom-message'), prompt = page.locator('#vroom-prompt');
  await input.fill('Separate draft');
  await btn('Ask model').tap();
  await page.getByText(/selected worker receives your prompt and a bounded context packet/).waitFor();
  assert.equal(await page.locator('#vroom-provider').inputValue(),'');
  await page.locator('#vroom-provider').selectOption('worker.operations');
  await page.getByText('Review operations evidence.').waitFor();
  assert.ok(await page.locator('dialog').evaluate(el => el.scrollWidth <= el.clientWidth));
  await prompt.fill('é'.repeat(2049));
  await btn('Generate response').tap();
  await page.getByText('Enter a prompt of 1 to 4,096 bytes.').waitFor();
  assert.ok(!calls.some(c => c.tool === 'vroom.generate'));
  await prompt.fill('Who owns alerts?');
  await btn('Generate response').tap();
  await page.locator('.room-response').waitFor();
  const generation = calls.find(c => c.tool === 'vroom.generate');
  const {requestId} = generation.args;
  assert.deepEqual(generation.args,{id:room.id,revision:1,requestId,provider:'worker.operations',prompt:'Who owns alerts?'});
  assert.deepEqual(calls.find(c => c.tool === 'vroom.run').args,{id:room.id,taskId:requestId});
  assert.equal(await page.locator('.room-generation .body').innerText(),'Who owns alerts?');
  assert.equal(await page.locator('.room-response .body').innerText(),'<img src=x> Review alert ownership.');
  assert.equal(await page.locator('.room-response img').count(),0);
  await page.getByText('Untrusted model output').waitFor();
  await page.getByText('fixture-model · 40 input tokens · 11 output tokens').waitFor();
  assert.ok(await page.locator('#board').evaluate(el => el.scrollWidth <= el.clientWidth));
  await btn('Metrics').tap();
  await page.getByText('Your model usage').waitFor();
  await page.getByText(/Accepted responses across/).waitFor();
  assert.equal(await page.locator('.room-failed-models').count(),0);
  assert.deepEqual(await page.locator('.room-usage dt').allTextContents(),['Responses','Input tokens','Output tokens']);
  assert.deepEqual(await page.locator('.room-usage dd').allTextContents(),['1','40','11']);
  assert.deepEqual(await page.locator('.room-models tbody th').allTextContents(),['worker.operations / fixture-model']);
  assert.deepEqual(await page.locator('.room-models tbody td').allTextContents(),['1','40','11']);
  assert.ok(await page.locator('dialog').evaluate(el => el.scrollWidth <= el.clientWidth));
  await btn('Close dialog').tap();
  stats.failedUsage = {models:[{provider:'worker.operations',model:'fixture-model',attempts:1,inputTokens:19,outputTokens:2}],
    unattributed:{attempts:0,inputTokens:0,outputTokens:0}};
  stats.reportedUsage = {attempts:2,inputTokens:59,outputTokens:13};
  await btn('Metrics').tap();
  await page.getByText('All reported attempts').waitFor();
  assert.deepEqual(await page.locator('.room-failed-models tbody td').allTextContents(),['1','19','2']);
  assert.deepEqual(await page.locator('.room-reported dd').allTextContents(),['2','59','13']);
  assert.ok(await page.locator('dialog').evaluate(el => el.scrollWidth <= el.clientWidth));
  await btn('Close dialog').tap();
  assert.equal(await input.inputValue(),'Separate draft');
  await btn('Post message').tap();
  await page.getByText('Separate draft',{exact:true}).waitFor();
  assert.equal(calls.filter(c => c.tool === 'vroom.generate').length,1);
  assert.equal(calls.find(c => c.args.action === 'message').tool,'vroom.write');
});

function scheduleRetry({product,room,add},from,delay,reason='transient') {
  const task = {id:randomUUID(),actor:'mapper@' + product.user,
    kind:'generation',provider:product.providers[0].name,prompt:'Check the queue.',attempt:1,
    status:'pending',retry:{from,at:from + delay,reason}};
  room.tasks.push(task);
  add(room,{action:'generate',provider:task.provider,message:task.prompt,taskId:task.id});
  add(room,{action:'claim',taskId:task.id,attempt:1});
  add(room,{action:'fail',status:'pending',taskId:task.id,attempt:1,retry:task.retry});
  return task;
}

function scheduleReply({product,room,add},from,delayMs=5000) {
  const task = {id:randomUUID(),actor:'mapper@' + product.user,provider:product.providers[0].name,
    kind:'generation',prompt:'Review queue reliability.',attempt:1,maxPolls:3,status:'pending',
    deferred:{from,at:from+delayMs,delayMs,count:0,previousAt:0}};
  room.tasks.push(task);
  add(room,{action:'generate',provider:task.provider,message:task.prompt,taskId:task.id});
  add(room,{action:'claim',taskId:task.id,attempt:1});
  add(room,{action:'deferred',taskId:task.id,status:'pending',attempt:1,pollAt:task.deferred.at});
  return task;
}

for (const mobile of [false,true]) test((mobile ? 'mobile' : 'desktop') +
  ' deferred reply checks wait for explicit action and preserve the original prompt', async t => {
  const fixture = await openVroom(t,mobile,[modelProviders[0]]);
  const {page,room,btn,calls,add,product} = fixture;
  if (mobile) await page.setViewportSize({width:320,height:810});
  product.permissions.push('vroom.handoff');
  const from = Date.parse('2026-01-20T14:00:00Z');
  await page.clock.install({time:new Date(from - 60000)});
  await page.clock.pauseAt(new Date(from));
  const task = scheduleReply(fixture,from);
  const checks = [];
  await page.route(origin + '/api',route => {
    const request = route.request().postDataJSON();
    if (request.tool !== 'vroom.run') return route.fallback();
    checks.push(request);
    add(room,{action:'claim',taskId:task.id,attempt:1,poll:true});
    if (checks.length === 1) {
      const previousAt = task.deferred.at;
      task.deferred = {from:previousAt,previousAt,at:previousAt+1,delayMs:0,count:1};
      add(room,{action:'deferred',taskId:task.id,status:'pending',attempt:1,pollAt:task.deferred.at});
      // The task advanced before the connection dropped.
      return route.abort();
    }
    delete task.deferred;
    task.status = 'completed';
    task.result = {model:'fixture-model',inputTokens:20,outputTokens:0,stopReason:'length'};
    add(room,{action:'respond',taskId:task.id,provider:task.provider,model:task.result.model,
      role:'assistant',status:'completed',result:task.result});
    return route.fulfill({json:room});
  });
  const check = btn('Check for reply'), log = page.locator('.vroom-log');
  const click = mobile ? 'tap' : 'click';
  await btn('Refresh')[click]();
  const status = page.locator('.room-poll[role=status]');
  await status.filter({hasText:'Check 1 of 3 at'}).waitFor();
  await log.getByText(/Reply check scheduled for/).waitFor();
  await page.getByText('Waiting for reply · Attempt 1').waitFor();
  assert.equal(await btn('Resume generation').count(),0);
  assert.ok(await btn('Queue follow-up').isEnabled());
  assert.ok(await btn('Abort generation').isEnabled());
  assert.ok(await page.locator('#board').evaluate(el => el.scrollWidth <= el.clientWidth));
  const input = page.locator('#vroom-message');
  await input.fill('A separate draft');
  await page.clock.runFor(4999);
  assert.ok(await check.isDisabled());
  await check.dispatchEvent('click');
  await page.clock.runFor(1);
  assert.equal(await status.textContent(),'Check 1 of 3 due');
  assert.ok(await check.isEnabled());
  assert.equal(checks.length,0);
  assert.ok(await input.evaluate(el => el === document.activeElement));
  await check[click]();
  await page.getByText('Waiting for a reply. See Vroom tasks for details.').waitFor();
  assert.equal(await page.locator('#notice.error').count(),0);
  assert.ok(await check.isDisabled());
  await page.clock.runFor(1);
  assert.equal(await status.textContent(),'Check 2 of 3 due');
  assert.equal(checks.length,1);
  await check[click]();
  await log.locator('.room-receipt').filter({hasText:'No text returned.'}).waitFor();
  assert.deepEqual(checks,Array(2).fill({tool:'vroom.run',product:product.id,args:{id:room.id,taskId:task.id}}));
  assert.equal(await log.getByText('Checking for reply',{exact:true}).count(),2);
  assert.equal(await log.locator('.room-response').count(),0);
  assert.equal(await log.locator('.copy-reference').count(),1);
  assert.equal(await status.count(),0);
  assert.equal(await check.count(),0);
  assert.equal(await input.inputValue(),'A separate draft');
  assert.ok(!calls.some(c => c.tool === 'vroom.generate' || c.tool === 'vroom.seen'));
});

test('mobile deferred reply retry uses its own deadline and permits local abort', async t => {
  const fixture = await openVroom(t,true,[modelProviders[0]]);
  const {page,room,btn,calls,add} = fixture;
  const from = Date.parse('2026-01-20T14:00:00Z');
  await page.clock.install({time:new Date(from - 60000)});
  await page.clock.pauseAt(new Date(from));
  const task = scheduleReply(fixture,from);
  // An interrupted fetch reopened on a host with an earlier clock.
  task.deferred.count = 1;
  add(room,{action:'claim',taskId:task.id,attempt:1,poll:true});
  task.retry = {from,at:from+2000,reason:'interrupted'};
  add(room,{action:'fail',taskId:task.id,status:'pending',attempt:1,retry:task.retry});
  await btn('Refresh').tap();
  await page.getByText('Retrying reply check · Attempt 1').waitFor();
  await page.clock.runFor(1999);
  assert.ok(await btn('Check for reply').isDisabled());
  await page.clock.runFor(1);
  assert.ok(await btn('Check for reply').isEnabled());
  await btn('Abort generation').tap();
  await page.getByText('Aborted generation',{exact:true}).waitFor();
  await page.clock.runFor(3000);
  assert.equal(await page.locator('.room-poll').count(),0);
  assert.equal(await btn('Check for reply').count(),0);
  assert.equal(task.status,'aborted');
  assert.ok(!calls.some(c => c.tool === 'vroom.run' || c.tool === 'vroom.generate'));
});

test('supervised deferred replies leave polling to the worker and report the limit', async t => {
  const fixture = await openWorkerRoom(t);
  const {page,room,btn,add,calls,status} = fixture;
  await status('running');
  const from = await page.evaluate(() => Date.now());
  const task = scheduleReply(fixture,from);
  task.maxPolls = 1;
  await btn('Refresh').click();
  await page.locator('.room-poll').waitFor();
  await page.clock.fastForward(5100);
  assert.equal(await btn('Check for reply').count(),0);
  assert.equal(await btn('Resume generation').count(),0);
  assert.ok(await btn('Abort generation').isEnabled());
  task.status = 'running';
  task.deferred.count++;
  add(room,{action:'claim',taskId:task.id,attempt:1,poll:true});
  await page.evaluate(() => refresh(active,true));
  await page.getByText('Checking for reply · Attempt 1').waitFor();
  await page.getByText('Check 1 of 1',{exact:true}).waitFor();
  delete task.deferred;
  Object.assign(task,{status:'failed',reason:'poll_limit'});
  add(room,{action:'fail',taskId:task.id,status:'failed',reason:'poll_limit'});
  await page.evaluate(() => refresh(active,true));
  for (const selector of ['.room-task','.room-event']) {
    await page.locator(selector).filter({hasText:'Reply check limit reached'}).waitFor();
  }
  assert.equal(await page.locator('.room-poll').count(),0);
  assert.ok(!calls.some(c => c.tool === 'vroom.run' || c.tool === 'vroom.generate'));
});

test('queued follow-up binds to one retry, reconciles a lost receipt and waits for activation', async t => {
  const fixture = await openVroom(t,false,modelProviders);
  const {page,room,btn,calls,add} = fixture;
  const previous = scheduleRetry(fixture,Date.now(),60000);
  await btn('Refresh').click();
  await btn('Queue follow-up').waitFor();
  const prompt = page.locator('#vroom-prompt'), provider = page.locator('#vroom-provider');
  await btn('Ask model').click();
  await provider.selectOption('worker.operations');
  await prompt.fill('Independent draft');
  await btn('Close dialog').click();
  await btn('Queue follow-up').click();
  await page.getByText(/uses context through that answer/).waitFor();
  assert.ok(await provider.isDisabled());
  assert.equal(await provider.inputValue(),previous.provider);
  assert.equal(await prompt.inputValue(),'');
  await prompt.fill('Lost receipt');
  // A disabled picker is presentation only. Keep the provider from the task.
  await provider.evaluate(el => { el.value = 'worker.operations' });
  add(room,{action:'message',message:'Concurrent edit'});
  const confirm = page.locator('dialog').getByRole('button',{name:'Queue follow-up'});
  await confirm.click();
  await page.getByText(/Review the current revision/).waitFor();
  assert.ok(await provider.isDisabled());
  assert.equal(await provider.inputValue(),previous.provider);
  assert.equal(await prompt.inputValue(),'Lost receipt');
  await confirm.click();
  await page.getByText('Queued follow-up',{exact:true}).waitFor();
  const child = room.tasks[1];
  const args = {id:room.id,requestId:child.id,prompt:child.prompt,provider:previous.provider,afterTaskId:previous.id};
  assert.deepEqual(calls.filter(c => c.tool === 'vroom.generate').map(c => c.args),
    [{...args,revision:4},{...args,revision:5}]);
  assert.equal(room.tasks.length,2);
  assert.equal(await page.locator('.vroom-log').filter({hasText:child.prompt}).count(),0);
  assert.equal(await btn('Queue follow-up').count(),1);
  const waiting = page.locator('.room-task').filter({hasText:'Waiting for previous answer'});
  assert.deepEqual(await waiting.getByRole('button').allTextContents(),['Queue follow-up','Withdraw follow-up']);
  assert.ok(!calls.some(c => c.tool === 'vroom.run'));
  await btn('Ask model').click();
  assert.equal(await prompt.inputValue(),'Independent draft');
  assert.equal(await provider.inputValue(),'worker.operations');
  await btn('Close dialog').click();
  previous.status = 'completed';
  delete previous.retry;
  add(room,{action:'respond',taskId:previous.id,provider:previous.provider,model:'fixture-model',message:'First answer'});
  child.readyRevision = room.revision;
  await btn('Refresh').click();
  await page.getByText('Follow-up ready',{exact:true}).waitFor();
  assert.equal(await waiting.count(),0);
  assert.equal(await page.getByText('Unsent follow-up',{exact:true}).count(),0);
  assert.equal(await page.locator('.vroom-log').filter({hasText:child.prompt}).count(),0);
  assert.ok(!calls.some(c => c.tool === 'vroom.run'));
  await btn('Resume generation').click();
  await page.locator('.room-response').nth(1).waitFor();
  assert.equal(await page.locator('.room-generation .body').filter({hasText:child.prompt}).count(),1);
  assert.deepEqual(calls.filter(c => c.tool === 'vroom.run').map(c => c.args),[{id:room.id,taskId:child.id}]);
});

test('mobile queued follow-ups nest, withdraw and keep each task draft separate', async t => {
  const {page,room,btn,product,calls,add} = await openVroom(t,true,modelProviders);
  await page.setViewportSize({width:320,height:810});
  const parent = {id:randomUUID(),actor:'mapper@' + product.user,kind:'generation',provider:modelProviders[0].name,
    status:'running',attempt:1,leaseUntil:Date.now()+60000,prompt:'<img src=x> ' + 'x'.repeat(1000)};
  room.tasks.push(parent,{...parent,id:randomUUID(),actor:'mapper@other'},{...parent,id:randomUUID(),provider:'disabled'});
  add(room,{action:'generate',taskId:parent.id,provider:parent.provider,message:parent.prompt});
  await btn('Refresh').tap();
  const follow = btn('Queue follow-up'), prompt = page.locator('#vroom-prompt');
  const confirm = page.locator('dialog').getByRole('button',{name:'Queue follow-up'});
  await follow.tap();
  await page.getByText('Previous prompt',{exact:true}).tap();
  assert.equal(await page.locator('dialog details .body').textContent(),parent.prompt);
  assert.equal(await page.locator('dialog img').count(),0);
  assert.ok(await page.locator('dialog').evaluate(el => el.scrollWidth <= el.clientWidth));
  await prompt.fill('First follow-up');
  await confirm.tap();
  await btn('Withdraw follow-up').waitFor();
  assert.ok(await page.locator('#board').evaluate(el => el.scrollWidth <= el.clientWidth));
  await follow.tap();
  assert.equal(await prompt.inputValue(),'');
  await prompt.fill('Nested prompt');
  await confirm.tap();
  await btn('Withdraw follow-up').nth(1).waitFor();
  const child = room.tasks[3], nested = room.tasks[4];
  assert.deepEqual(calls.filter(c => c.tool === 'vroom.generate').map(c => c.args.afterTaskId),[parent.id,child.id]);
  const leaf = page.locator('.room-task').filter({hasText:nested.prompt});
  await leaf.getByRole('button',{name:'Withdraw follow-up'}).tap();
  await btn('Withdraw follow-up').nth(1).waitFor({state:'detached'});
  assert.equal(calls.find(c => c.args.action === 'abort').args.taskId,nested.id);
  await follow.tap();
  await prompt.fill('A replacement draft');
  await btn('Close dialog').tap();
  await btn('Withdraw follow-up').tap();
  await btn('Withdraw follow-up').waitFor({state:'detached'});
  await follow.tap();
  assert.equal(await prompt.inputValue(),'');
  await prompt.fill('Do not redirect');
  add(room,{action:'abort',taskId:parent.id});
  await confirm.tap();
  await page.getByText('Follow-up unavailable',{exact:true}).waitFor();
  assert.equal(await page.locator('dialog .body').textContent(),'Do not redirect');
  assert.equal(await page.locator('dialog button[type=submit], dialog textarea').count(),0);
  await btn('Close dialog').tap();
  assert.equal(await follow.count(),0);
  assert.ok(!calls.some(c => c.tool === 'vroom.run'));
  assert.ok(calls.filter(c => c.tool === 'vroom.generate').every(c => c.args.afterTaskId));
});

test('supervised queued follow-up is withdrawn when its predecessor fails', async t => {
  const {page,btn,calls,room,add,status} = await openWorkerRoom(t);
  await status('running');
  await btn('Ask model').click();
  await page.locator('#vroom-prompt').fill('First prompt');
  await btn('Generate response').click();
  await btn('Queue follow-up').click();
  await page.locator('#vroom-prompt').fill('Second prompt');
  await page.locator('dialog').getByRole('button',{name:'Queue follow-up'}).click();
  await page.getByText('Stopping this task also withdraws its follow-ups.').waitFor();
  assert.equal(await btn('Resume generation').count(),0);
  await btn('Queue follow-up').click();
  await page.locator('#vroom-prompt').fill('Local draft');
  const [parent,child] = room.tasks;
  Object.assign(parent,{status:'failed',reason:'model_error'});
  Object.assign(child,{status:'aborted',reason:'predecessor_withdrawn'});
  delete child.waitingFor;
  add(room,{action:'fail',taskId:parent.id,status:parent.status,reason:parent.reason,withdrawn:[child.id]});
  // The quick worker poll pauses inside a dialog. The regular map refresh
  // still reconciles revisions and closes stale forms.
  await page.evaluate(() => refresh(active,true));
  await page.getByText('Follow-up withdrawn',{exact:true}).waitFor();
  assert.equal(await page.locator('dialog[open]').count(),0);
  await page.getByText('Unsent follow-up',{exact:true}).click();
  await page.getByText('Local draft',{exact:true}).waitFor();
  await btn('Discard draft').click();
  assert.equal(await page.getByText('Local draft',{exact:true}).count(),0);
  assert.equal(await page.locator('.room-task button').count(),0);
  assert.equal(await page.locator('.vroom-log').filter({hasText:child.prompt}).count(),0);
  assert.ok(!calls.some(c => c.tool === 'vroom.run'));
});

test('scheduled generation retries enable manual resume at each deadline without submitting or losing focus', async t => {
  const fixture = await openVroom(t,false,[modelProviders[0]]);
  const {page,btn,calls,room} = fixture;
  const from = Date.parse('2026-01-20T14:00:00Z');
  await page.clock.install({time:new Date(from - 60000)});
  await page.clock.pauseAt(new Date(from));
  const first = scheduleRetry(fixture,from,2000);
  const second = scheduleRetry(fixture,from,4000,'interrupted');
  await btn('Refresh').click();
  const earlier = page.locator('.room-task').filter({hasText:'Temporary error'});
  const later = page.locator('.room-task').filter({hasText:'Generation interrupted'});
  const resume = row => row.getByRole('button',{name:'Resume generation'});
  await earlier.locator('.room-retry[role=status]').filter({hasText:'Retry at'}).waitFor();
  assert.equal(await page.locator('.room-event').filter({hasText:'Retry scheduled for'}).count(),2);
  assert.equal(await page.locator('.room-event').filter({hasText:'Generation failed'}).count(),0);
  const stamp = await page.evaluate(at => new Date(at).toLocaleString([],{
    month:'short',day:'numeric',hour:'numeric',minute:'2-digit',second:'2-digit',
  }),first.retry.at);
  assert.equal(await earlier.locator('.room-retry').textContent(),'Retry at ' + stamp);
  const input = page.locator('#vroom-message');
  await input.fill('Keep this draft');
  await input.evaluate(el => el.setSelectionRange(2,8));
  const before = calls.length;
  await page.clock.runFor(1999);
  assert.ok(await resume(earlier).isDisabled());
  assert.ok(await earlier.getByRole('button',{name:'Abort generation'}).isEnabled());
  await page.clock.runFor(1);
  assert.ok(await resume(earlier).isEnabled());
  assert.ok(await resume(later).isDisabled());
  await page.clock.runFor(2000);
  assert.ok(await resume(later).isEnabled());
  assert.equal(await page.locator('.room-retry').filter({hasText:'Retry due'}).count(),2);
  assert.equal(calls.length,before);
  assert.deepEqual(await input.evaluate(el => [el.value,el === document.activeElement,
    el.selectionStart,el.selectionEnd]),['Keep this draft',true,2,8]);
  await resume(earlier).click();
  await page.locator('.room-response').waitFor();
  assert.deepEqual(calls.filter(c => c.tool === 'vroom.run').map(c => c.args),[{id:room.id,taskId:first.id}]);
  assert.equal(await page.locator('.room-retry').count(),1);
  // A failed run can still have committed the next delay. Reconcile it
  // before showing a transport error or enabling another manual attempt.
  await page.route(origin + '/api',route => {
    const {tool,args} = route.request().postDataJSON();
    if (tool !== 'vroom.run' || args.taskId !== second.id) return route.fallback();
    second.attempt++;
    second.retry = {from:from+4000,at:from+8000,reason:'transient'};
    fixture.add(room,{action:'fail',status:'pending',taskId:second.id,attempt:2,retry:second.retry});
    return route.fulfill({status:403,json:{error:'Generation worker did not return a valid response'}});
  });
  await resume(later).click();
  await page.getByText('Retry scheduled. See Vroom tasks for details.').waitFor();
  assert.ok(await btn('Resume generation').isDisabled());
  assert.equal(await page.locator('#notice.error').count(),0);
});

test('mobile scheduled retries keep Abort available and leave no active controls after navigation', async t => {
  const fixture = await openVroom(t,true,[modelProviders[0]]);
  const {page,btn,calls} = fixture;
  await page.setViewportSize({width:320,height:810});
  await page.clock.install();
  const from = await page.evaluate(() => Date.now());
  const first = scheduleRetry(fixture,from,60000);
  scheduleRetry(fixture,from,60000,'interrupted');
  await btn('Refresh').tap();
  await page.locator('.room-retry').first().waitFor();
  assert.ok(await page.locator('#board').evaluate(el => el.scrollWidth <= el.clientWidth));
  const earlier = page.locator('.room-task').filter({hasText:'Temporary error'});
  await earlier.getByRole('button',{name:'Abort generation'}).tap();
  await page.getByText('Aborted generation',{exact:true}).waitFor();
  assert.equal(first.status,'aborted');
  assert.equal(await page.locator('.room-retry').count(),1);
  const remaining = await btn('Resume generation').elementHandle();
  assert.ok(await remaining.isDisabled());
  await btn('Back to map').tap();
  await page.locator('.vroom-workspace').waitFor({state:'detached'});
  await page.clock.fastForward(61000);
  assert.ok(await remaining.evaluate(el => !el.isConnected && el.disabled));
  assert.equal(await page.locator('.room-retry').count(),0);
  assert.ok(!calls.some(c => c.tool === 'vroom.run' || c.tool === 'vroom.generate'));
});

test('supervised scheduled retries wait for the worker and display final generation outcomes', async t => {
  const fixture = await openWorkerRoom(t);
  const {page,room,btn,add,calls,status,requests} = fixture;
  await status('running');
  const from = await page.evaluate(() => Date.now());
  const tasks = ['model_error','declined','interrupted'].map(() => scheduleRetry(fixture,from,30000));
  await btn('Refresh').click();
  await page.locator('.room-retry').first().waitFor();
  assert.equal(await btn('Resume generation').count(),0);
  assert.equal(await btn('Abort generation').count(),3);
  const input = page.locator('#vroom-message');
  await input.fill('Draft during retry');
  await page.clock.fastForward(31000);
  assert.equal(await page.locator('.room-retry').filter({hasText:'Retry due'}).count(),3);
  assert.equal(await btn('Resume generation').count(),0);
  for (const [i,reason] of ['model_error','declined','interrupted'].entries()) {
    const task = tasks[i];
    delete task.retry;
    Object.assign(task,{status:'failed',reason});
    add(room,{action:'fail',taskId:task.id,status:'failed',reason});
  }
  await page.evaluate(() => refresh(active,true));
  assert.equal(await page.locator('.room-retry').count(),0);
  for (const outcome of ['Model request failed','Generation declined','Generation interrupted']) {
    assert.equal(await page.locator('.room-task').filter({hasText:outcome}).count(),1);
    assert.equal(await page.locator('.room-event').filter({hasText:outcome}).count(),1);
  }
  assert.equal(await input.inputValue(),'Draft during retry');
  assert.ok(await input.evaluate(el => el === document.activeElement));
  assert.ok(!calls.some(c => c.tool === 'vroom.run' || c.tool === 'vroom.generate'));
  assert.equal(requests().filter(r => r.args.action === 'attach').length,1);
});

test('Vroom model retries preserve rejected drafts and reconcile lost task receipts', async t => {
  const {page,product,room,add,btn,calls} = await openVroom(t,false,[modelProviders[0]]);
  const prompt = page.locator('#vroom-prompt');
  await btn('Ask model').click();
  await prompt.fill('Lost receipt');
  add(room,{action:'message',message:'Concurrent edit'});
  await btn('Generate response').click();
  await page.getByText(/Review the current revision/).waitFor();
  assert.equal(await prompt.inputValue(),'Lost receipt');
  await btn('Generate response').click();
  await btn('Resume generation').waitFor();
  const attempts = calls.filter(c => c.tool === 'vroom.generate').map(c => c.args);
  assert.equal(attempts[0].requestId,attempts[1].requestId);
  assert.deepEqual(attempts.map(a => a.revision),[1,2]);
  assert.equal(room.tasks.length,1);
  assert.ok(!calls.some(c => c.tool === 'vroom.run'));
  product.providers = [];
  await btn('Refresh').click();
  await btn('Ask model').waitFor({state:'hidden'});
  assert.equal(await btn('Resume generation').count(),0);
  await btn('Abort generation').waitFor();
  product.providers = [modelProviders[0]];
  product.permissions = product.permissions.filter(p => p !== 'vroom.generate');
  await btn('Refresh').click();
  await page.waitForFunction(() => !document.querySelector('#refresh').disabled);
  assert.equal(await btn('Ask model').count(),0);
  assert.equal(await btn('Resume generation').count(),0);
  product.permissions.push('vroom.generate');
  await btn('Refresh').click();
  await btn('Resume generation').click();
  await page.locator('.room-response').waitFor();
  assert.equal(calls.find(c => c.tool === 'vroom.run').args.taskId,room.tasks[0].id);
  await btn('Ask model').click();
  assert.equal(await prompt.inputValue(),'');
  await prompt.fill('Lost run');
  await btn('Generate response').click();
  await page.locator('.room-response').nth(1).waitFor();
  assert.equal(await btn('Resume generation').count(),0);
  assert.equal(calls.filter(c => c.tool === 'vroom.run').length,2);
  assert.equal(room.tasks.length,2);
});

function withVroomDirectory(products) {
  const [dispatch,returns] = products;
  const summary = (product,id,title,archived = false) => ({
    product,id,title,archived,revision:1,messageCount:1,pinCount:0,updatedAt:'2026-01-01T00:00:00Z',
  });
  dispatch.permissions.push('vroom.read');
  returns.permissions.push('vroom.read');
  dispatch.vrooms = [summary('dispatch','8147-abcd','Missed alerts'),
    summary('dispatch','2248-efab','Queue review',true),
    summary('other','1111-aaaa','Wrong product')];
  returns.vrooms = [summary('returns','8491-beef','Queue delays')];
}

test('session marks align in room lists, the map and dashboard without fetching or marking transcripts', async t => {
  const {page,writes} = await openMap(t,{prepare:products => {
    withVroomDirectory(products);
    const [p] = products, base = p.vrooms[0];
    p.vrooms = ['unread','idle','working','failed'].map((sessionStatus,i) => ({...base,
      id:'example-'+i,title:'Example '+i,sessionStatus,answerRevision:5,readRevision:i===1 ? 0 : 3,
      revision:5,failureCode:i===3 ? 'declined' : undefined}));
  }});
  const {state,tile} = await dashboardPreferences(page);
  const id = 'room:dispatch:example-0', metric = 'metric:dispatch:rooms';
  state.tiles = [{id,size:'wide',pane:'x50a'},{id:metric,size:'wide',pane:'x50b'}];
  await page.emulateMedia({reducedMotion:'reduce'});
  await page.locator(dispatch+' .node-main').click();
  await page.locator('.room-preview [data-session-mark=unread]').waitFor();
  await page.locator('#rooms').click();
  const marks = page.locator('.room-index [data-session-mark]');
  assert.deepEqual(await marks.evaluateAll(els => els.map(el => el.getAttribute('aria-label'))),
    ['Unread',null,'Working','Failed · Request declined']);
  assert.equal(await marks.nth(1).getAttribute('aria-hidden'),'true');
  assert.deepEqual(await marks.evaluateAll(els => els.map(el => el.clientWidth)),[16,16,16,16]);
  assert.equal(await marks.nth(2).locator('i').count(),3);
  assert.equal(await marks.nth(2).locator('i').first().evaluate(el => getComputedStyle(el).animationName),'none');
  await page.getByRole('button',{name:'Room map'}).click();
  assert.equal(await page.locator('.room-map [data-session-mark]').count(),4);
  await page.locator('#dashboard').click();
  await tile(id).locator('.window-head [data-session-mark=unread]').waitFor();
  assert.match(await tile(id).getAttribute('aria-label'),/Unread/);
  assert.equal(await tile(metric).locator('.window-key [data-session-mark]').count(),4);
  await page.getByRole('button',{name:'Add tile'}).click();
  assert.equal(await page.locator('.choices [data-session-mark]').count(),4);
  assert.ok(!writes.some(r => r.tool.startsWith('vroom.')));
});

async function interceptSeen(page,answer) {
  const writes = [];
  await page.route(origin + '/api',async route => {
    const request = route.request().postDataJSON();
    if (request.tool !== 'vroom.seen') return route.fallback();
    writes.push(request);
    const {product,args:{id,answerRevision}} = request;
    const ack = {id,product,answerRevision,readRevision:answerRevision,sessionStatus:'idle'};
    const value = answer ? await answer(ack,writes.length) : ack;
    if (!value) return route.fulfill({status:403,json:{error:'Private failure diagnostics'}});
    await route.fulfill({json:value});
  });
  return writes;
}
const nextFrames = page => page.evaluate(() => new Promise(resolve =>
  requestAnimationFrame(() => requestAnimationFrame(() => resolve()))));
function addAnswer({room,add},message) {
  room.answerRevision = room.revision + 1;
  room.readRevision ??= 1;
  room.sessionStatus = 'unread';
  add(room,{action:'respond',role:'assistant',provider:'local',model:'fixture',message});
  return room.answerRevision;
}

for (const pollFirst of [false,true]) test((pollFirst ? 'a committed read poll and late read receipt' :
  'a late read receipt and matching quiet refresh') + ' preserve the dashboard tile search', async t => {
  const fixture = await openVroom(t);
  const {page,room,product,btn} = fixture;
  const {tile,requests,state} = await dashboardPreferences(page);
  const id = 'room:' + product.id + ':' + room.id;
  state.tiles = [{id,size:'wide'}];
  const committed = Promise.withResolvers(), release = Promise.withResolvers();
  const writes = await interceptSeen(page,async ack => {
    committed.resolve(ack);
    await release.promise;
    return ack;
  });
  const answerRevision = addAnswer(fixture,'Check today’s queue.');
  const pending = page.waitForRequest(req => req.url() === origin + '/api' && req.postDataJSON().tool === 'vroom.seen');
  const input = page.getByLabel('Find a tile');
  const choices = page.locator('#dashboard-host .choices');
  const checkSearch = async () => {
    assert.ok(await input.isVisible(),'Tile library must stay open');
    assert.equal(await input.inputValue(),'Queue');
    assert.ok(await input.evaluate(el => el.matches(':focus')));
    assert.deepEqual(await choices.locator('strong').allTextContents(),[room.title]);
    assert.equal(await choices.locator('[data-session-mark=idle]').count(),1);
    assert.doesNotMatch(await tile(id).getAttribute('aria-label'),/Unread/);
    assert.deepEqual(await page.evaluate(() => product.vrooms),product.vrooms);
  };
  const poll = async () => {
    // Await the same quiet refresh used on visibilitychange, including repaint.
    const snapshot = await page.evaluate(() => refresh(active,true));
    assert.deepEqual(snapshot.find(p => p.id === product.id).vrooms,product.vrooms);
    await checkSearch();
  };
  try {
    await btn('Refresh').click();
    await pending;
    await btn('Dashboard').click();
    await tile(id).locator('[data-session-mark=unread]').waitFor();
    await btn('Add tile').click();
    await input.fill('Queue');
    await choices.locator('[data-session-mark=unread]').waitFor();
    // Publish the committed mark independently of delivering the receipt.
    const ack = await committed.promise;
    Object.assign(product.vrooms.find(s => s.id === room.id),ack);
    Object.assign(room,ack);
    if (pollFirst) await poll();
  } finally { release.resolve() }
  // The idle mark can already be visible when the poll won the race.
  await page.waitForFunction(() => vrooms.reader.completed === 1);
  await choices.locator('[data-session-mark=idle]').waitFor();
  await checkSearch();
  await poll();
  assert.deepEqual(writes,[{tool:'vroom.seen',product:product.id,args:{id:room.id,answerRevision}}]);
  assert.deepEqual(requests,[{tool:'dashboard.read',args:{}}]);
  // Removing the grant alone must still dismiss the picker and drop the
  // room, even when the cached layout and summary still identify it.
  product.permissions = product.permissions.filter(name => name !== 'vroom.read');
  await page.evaluate(() => refresh(active,true));
  await input.waitFor({state:'detached'});
  await tile('product:' + product.id).waitFor();
  assert.equal(await tile(id).count(),0);
  await btn('Add tile').click();
  await input.fill('Queue');
  await choices.getByText('No matching tiles.').waitFor();
  assert.equal(writes.length,1);
});

test('read cursor follows the newest answer actually visible and survives a disconnect',async t=>{
  const f=await openVroom(t);
  const {page,room,product,add}=f;
  const first=addAnswer(f,'Visible before reconnect');
  for(let n=0;n<28;n++)add(room,{action:'message',message:'History '+n});
  const latest=addAnswer(f,'Still below the fold');
  for(let n=0;n<13;n++)add(room,{action:'message',message:'Footer '+n});
  const writes=await interceptSeen(page,ack=>({...ack,sessionStatus:ack.readRevision===latest?'idle':'unread',
    answerRevision:latest}));
  await page.evaluate(()=>{
    Object.defineProperty(navigator,'onLine',{configurable:true,value:false});
    return refresh(active,true);
  });
  const show=text=>page.getByText(text,{exact:true}).evaluate(el=>el.scrollIntoView({block:'center'}));
  await show('Visible before reconnect');
  await page.waitForFunction(at=>vrooms.reader.report?.shown===at,first);
  await show('History 14');
  await nextFrames(page);
  assert.deepEqual(writes,[]);
  await page.evaluate(()=>{
    delete navigator.onLine;
    window.dispatchEvent(new Event('online'));
    window.dispatchEvent(new Event('focus'));
  });
  await page.waitForFunction(at=>vrooms.current.readRevision===at,first);
  assert.deepEqual(writes,[{tool:'vroom.seen',product:product.id,args:{id:room.id,answerRevision:first}}]);
  assert.equal(await page.locator('.room-header [data-session-mark=unread]').count(),1);
  await show('Still below the fold');
  await page.waitForFunction(at=>vrooms.current.readRevision===at,latest);
  await show('Visible before reconnect');
  await nextFrames(page);
  assert.deepEqual(writes.map(w=>w.args.answerRevision),[first,latest]);
});

test('read cursor warns without hiding the room, then recovers on a quiet refresh',async t=>{
  const f=await openVroom(t);
  const {page,room,product}=f;
  room.readStatusUnavailable=true;
  const revision=addAnswer(f,'Readable without a private store');
  const writes=await interceptSeen(page);
  await page.evaluate(()=>refresh(active,true));
  await page.getByText('Readable without a private store').waitFor();
  await page.locator('.room-header [data-mark-error]').waitFor();
  assert.deepEqual(writes,[]);
  delete room.readStatusUnavailable;
  delete product.vrooms[0].readStatusUnavailable;
  await page.evaluate(()=>refresh(active,true));
  await page.waitForFunction(at=>vrooms.current.readRevision===at,revision);
  assert.equal(await page.locator('[data-mark-error]').count(),0);
  assert.equal(writes.length,1);
});

// Pi conversation-paging.test.ts. Vroom pages a bounded local window,
// so gate the host refresh of the displayed page under the old grant.
for(const exit of ['resume','navigate','other viewer'])test('reader progress after access loss during paging · '+exit,async t=>{
  const f=await openVroom(t);
  const {page,room,product,add}=f;
  for(let i=1;i<=128;i++)addAnswer(f,'Conversation line '+i+'.');
  room.readRevision=room.answerRevision;
  room.sessionStatus='idle';
  add(room,{action:'preview'});
  const update=()=>page.evaluate(()=>refresh(active,true));
  await update();
  const log=page.locator('.vroom-log');
  await page.getByText('Conversation line 128.',{exact:true}).waitFor();
  const earlier=page.getByRole('button',{name:/Load earlier entries/});
  await earlier.click();
  assert.equal(await log.getAttribute('data-first')>0,true);
  const gated=Promise.withResolvers(),release=Promise.withResolvers();
  let held=false;
  await page.route(origin+'/api',async route=>{
    if(held||route.request().postDataJSON().tool!=='vroom.read')return route.fallback();
    held=true;
    const old=structuredClone(room);
    gated.resolve();
    await release.promise;
    await route.fulfill({json:old});
  });
  add(room,{action:'preview'});
  const pending=update();
  await gated.promise;
  const grants=product.permissions,summaries=product.vrooms;
  try{
    product.permissions=['map.view'];
    product.vrooms=[];
    await update();
    assert.equal(await log.count(),0);
    await page.getByText('Vroom not available.',{exact:true}).waitFor();
  }finally{release.resolve();}
  await pending;
  assert.doesNotMatch(await page.locator('body').textContent(),/Conversation line/);
  if(exit==='navigate')await page.keyboard.press('Tab');
  if(exit==='other viewer')product.user=digest('5');
  product.permissions=grants;
  product.vrooms=summaries;
  await update();
  if(exit==='resume'){
    await page.getByText('Conversation line 128.',{exact:true}).waitFor();
    while(await earlier.count())await earlier.click();
    await page.getByText('Conversation line 1.',{exact:true}).waitFor();
    assert.equal(await log.getAttribute('data-first'),'0');
  }else{
    assert.equal(await log.count(),0);
    assert.equal(await page.evaluate(()=>vrooms.waiting==null),true);
  }
});

test('session marks require focused visible answer text and dismissing a covering dialog', async t => {
  const fixture = await openVroom(t);
  const {page,room,add,btn} = fixture;
  const writes = await interceptSeen(page);
  const visible = (hidden,focused) => page.evaluate(({hidden,focused}) => {
    Object.defineProperty(document,'hidden',{configurable:true,value:hidden});
    Object.defineProperty(document,'hasFocus',{configurable:true,value:() => focused});
    document.dispatchEvent(new Event('visibilitychange'));
    if (focused) window.dispatchEvent(new Event('focus'));
  },{hidden,focused});
  await visible(true,true);
  const answerRevision = addAnswer(fixture,'Latest answer');
  add(room,{action:'preview',taskId:'pending'});
  await btn('Refresh').click();
  await page.locator('.room-response .body').waitFor();
  await nextFrames(page);
  assert.deepEqual(writes,[]);
  await visible(false,false);
  await nextFrames(page);
  assert.deepEqual(writes,[]);
  await btn('Build Vroom context').click();
  await page.locator('.context-preview').waitFor();
  await visible(false,true);
  await nextFrames(page);
  assert.deepEqual(writes,[]);
  await btn('Close dialog').click();
  await page.locator('.room-header [data-session-mark=idle]').waitFor();
  assert.deepEqual(writes,[{tool:'vroom.seen',product:room.product,args:{id:room.id,answerRevision}}]);

  // Coming back to the tab can focus it while the previous account's
  // transcript is still on screen. Wait for the map grant before writing.
  await visible(true,false);
  room.readRevision = answerRevision;
  const second = addAnswer(fixture,'Later answer');
  await page.evaluate(() => refresh(active,true));
  await page.getByText('Later answer').waitFor();
  const grant = Promise.withResolvers();
  await page.route(origin + '/api',async route => {
    if (route.request().postDataJSON().tool === 'map.view') await grant.promise;
    return route.fallback();
  });
  const checking = page.waitForRequest(req => req.url() === origin + '/api' && req.postDataJSON().tool === 'map.view');
  try {
    await visible(false,true);
    await checking;
    await nextFrames(page);
    assert.equal(writes.length,1);
  } finally { grant.resolve() }
  await page.locator('.room-header [data-session-mark=idle]').waitFor();
  assert.deepEqual(writes.map(r => r.args.answerRevision),[answerRevision,second]);
  await btn('Back to map').click();
  await page.locator('.room-preview [data-session-mark=idle]').waitFor();
  assert.equal(writes.length,2);
});

test('mobile session marks follow only the latest inherited answer at the fork boundary', async t => {
  const {page,product,room,add,btn} = await openVroom(t,true);
  const writes = await interceptSeen(page);
  await page.setViewportSize({width:320,height:810});
  const sourceId = 'original';
  Object.assign(room,{sourceId,sourceRevision:42,answerRevision:1,readRevision:0,sessionStatus:'idle'});
  const inherited = Array.from({length:41},(_,i) => ({...room.entries[0],sourceId,inherited:true,
    revision:i+2,action:i===0 || i===40 ? 'respond' : 'message',message:'Original '+(i+2),
    role:i===0 || i===40 ? 'assistant' : 'user',provider:'local',model:'fixture'}));
  room.entries.unshift(...inherited);
  room.messageCount = inherited.length;
  room.tasks.push({id:'pending',kind:'generation',status:'running',preview:{model:'fixture',text:'Latest preview'}});
  for (let i=0; i<14; i++) add(room,{action:'message',message:'Later '+i});
  product.permissions = ['map.view','vroom.read'];
  await btn('Refresh').tap();
  await page.locator('.room-live-preview').waitFor();
  await nextFrames(page);
  assert.deepEqual(writes,[]);
  await page.getByRole('button',{name:/Load earlier entries/}).tap();
  const answers = page.locator('.room-response .body');
  await answers.first().scrollIntoViewIfNeeded();
  await nextFrames(page);
  assert.deepEqual(writes,[]);
  const saved = page.waitForResponse(res => res.url() === origin + '/api' &&
    res.request().postDataJSON().tool === 'vroom.seen');
  await answers.last().scrollIntoViewIfNeeded();
  await saved;
  assert.deepEqual(writes,[{tool:'vroom.seen',product:room.product,args:{id:room.id,answerRevision:1}}]);
  assert.ok(await page.locator('#board').evaluate(el => el.scrollWidth <= el.clientWidth));
});

test('session marks never regress on out-of-order acknowledgements or duplicate a pending write', async t => {
  const fixture = await openVroom(t);
  const {page,btn,room,product} = fixture;
  const release = Promise.withResolvers();
  const latest = Promise.withResolvers();
  const writes = await interceptSeen(page,async (ack,n) => {
    if (n === 1) return release.promise;
    await latest.promise;
    return ack;
  });
  const first = addAnswer(fixture,'First answer');
  const queued = page.waitForRequest(req => req.url() === origin + '/api' && req.postDataJSON().tool === 'vroom.seen');
  await btn('Refresh').click();
  const pending = await queued;
  await page.evaluate(() => window.dispatchEvent(new Event('focus')));
  await nextFrames(page);
  assert.equal(writes.length,1);
  const second = addAnswer(fixture,'Second answer');
  const saving = page.waitForRequest(req => req.url() === origin + '/api' && req.postDataJSON().tool === 'vroom.seen');
  await btn('Refresh').click();
  await saving;
  // A stale snapshot containing an unrelated catalog change must not
  // replace the just-acknowledged answer or trigger another receipt.
  const stale = Promise.withResolvers();
  product.catalogDigest = digest('9');
  await page.route(origin + '/api',async route => {
    if (route.request().postDataJSON().tool === 'map.view') await stale.promise;
    return route.fallback();
  });
  const polling = page.waitForRequest(req => req.url() === origin + '/api' && req.postDataJSON().tool === 'map.view');
  const updated = page.evaluate(() => refresh(active,true));
  try {
    await polling;
    latest.resolve();
    await page.locator('.room-header [data-session-mark=idle]').waitFor();
  } finally { stale.resolve() }
  await updated;
  await nextFrames(page);
  assert.equal(await page.locator('.room-header [data-session-mark=idle]').count(),1);
  const finished = page.waitForResponse(res => res.request() === pending);
  release.resolve({id:room.id,product:room.product,answerRevision:second,readRevision:first,sessionStatus:'unread'});
  await finished;
  await nextFrames(page);
  assert.deepEqual(writes.map(r => r.args.answerRevision),[first,second]);
  assert.equal(await page.locator('.room-header [data-session-mark=idle]').count(),1);
  await page.locator('#rooms').click();
  await page.locator('.room-index [data-session-mark=idle]').waitFor();
});

test('session marks pause after a rejection, retry on reconnection and drop late replies after revocation', async t => {
  const fixture = await openVroom(t);
  const {page,btn,room,add,product} = fixture;
  const ended = Promise.withResolvers();
  const writes = await interceptSeen(page,async (ack,n) => {
    if (n === 1) return null;
    await ended.promise;
    return ack;
  });
  addAnswer(fixture,'User-specific answer');
  await btn('Refresh').click();
  await page.getByText('Could not save read status. Refresh to retry.').waitFor();
  assert.doesNotMatch(await page.locator('body').textContent(),/Private failure diagnostics/);
  for (let i=0; i<2; i++) {
    add(room,{action:'message',message:'Quiet edit '+i});
    await page.evaluate(() => refresh(active,true));
    await nextFrames(page);
  }
  assert.equal(writes.length,1);
  assert.equal(await page.locator('.room-header [data-session-mark=unread]').count(),1);
  const queued = page.waitForRequest(req => req.url() === origin + '/api' && req.postDataJSON().tool === 'vroom.seen');
  await page.evaluate(() => window.dispatchEvent(new Event('online')));
  await queued;
  try {
    product.permissions = ['map.view'];
    product.vrooms = [];
    await page.evaluate(() => refresh(active,true));
  } finally { ended.resolve() }
  await nextFrames(page);
  assert.equal(writes.length,2);
  assert.equal(await page.locator('.vroom-workspace,[data-session-mark]').count(),0);
  assert.doesNotMatch(await page.locator('body').textContent(),/User-specific answer/);
});

test('Vroom directory searches only authorized summaries without fetching transcripts', async t => {
  let products;
  const {page} = await openMap(t,{prepare:items => { products = items; withVroomDirectory(items) }});
  await page.locator('#rooms').click();
  const links = page.locator('.room-index .room-link strong');
  const query = page.getByRole('searchbox',{name:'Search Vrooms'});
  const scope = page.getByLabel('Vroom product');
  const status = page.getByLabel('Vroom status');
  const calls = [];
  page.on('request', req => { if (req.method() === 'POST') calls.push(req.postDataJSON().tool) });
  assert.deepEqual(await links.allTextContents(),['Missed alerts','Queue review','Queue delays']);
  await query.fill(' DISPATCH   qUEue ');
  await page.getByText('Queue review').waitFor();
  assert.deepEqual(await links.allTextContents(),['Queue review']);
  await query.fill('8147-ABC');
  assert.deepEqual(await links.allTextContents(),['Missed alerts']);
  await query.fill('queue');
  await scope.selectOption('returns');
  assert.deepEqual(await links.allTextContents(),['Queue delays']);
  await status.selectOption('archived');
  await page.getByText('No Vrooms match these filters.').waitFor();
  await page.getByRole('button',{name:'Clear filters'}).click();
  await status.selectOption('active');
  assert.deepEqual(await links.allTextContents(),['Missed alerts','Queue delays']);
  assert.deepEqual(calls,[]);
  await query.fill('returns');
  products[1].permissions = ['map.view'];
  await page.locator('#refresh').click();
  await scope.waitFor({state:'hidden'});
  assert.equal(await query.inputValue(),'');
  assert.deepEqual(await links.allTextContents(),['Missed alerts','Queue review']);
  assert.deepEqual(calls,['map.view']);
});

test('mobile Vroom directory pages large lists and finds archived rooms beyond the first page', async t => {
  const {page} = await openMap(t,{mobile:true,prepare:products => {
    withVroomDirectory(products);
    const seed = products[0].vrooms[1];
    products[0].vrooms = Array.from({length:60},(_,i) => ({...seed,title:'Operations ' + i,id:String(i)}));
  }});
  await page.setViewportSize({width:320,height:810});
  await page.locator('#rooms').tap();
  await page.getByLabel('Vroom product').selectOption('dispatch');
  await page.getByLabel('Vroom status').selectOption('archived');
  const links = page.locator('.room-index .room-link');
  assert.equal(await links.count(),50);
  await page.getByRole('button',{name:'Show more Vrooms'}).tap();
  assert.equal(await links.count(),60);
  await page.getByRole('searchbox',{name:'Search Vrooms'}).fill('operations 59');
  assert.equal(await links.count(),1);
  await page.getByText('Operations 59').waitFor();
  assert.ok(await page.locator('#board').evaluate(el => el.scrollWidth <= el.clientWidth));
});

async function openHandoff(t,mobile = false,fork = false) {
  const id = 'ab000000-0000-4000-a000-000000000001';
  const peerId = 'ab000000-0000-4000-a000-000000000002';
  const sourceId = 'ab000000-0000-4000-a000-000000000003';
  const uri = 'vroom://dispatch/' + id, peer = 'vroom://returns/' + peerId;
  const at = '2026-01-01T01:00:00Z';
  const room = (product,id,title) => ({product,id,title,updatedAt:at,revision:4,archived:false,pinCount:1,messageCount:3});
  let products;
  const {page} = await openMap(t,{mobile,prepare:items => {
    products = items;
    for (const p of products) p.permissions.push('context.get','vroom.read','vroom.handoff');
    items[0].vrooms = [room('dispatch',id,'Carrier cutoff')];
    items[1].vrooms = [room('returns',peerId,'Return windows')];
    if (fork) {
      items[0].vrooms.push({...room('dispatch',sourceId,'Original'),revision:52,messageCount:51});
      Object.assign(items[0].vrooms[0],{sourceId,sourceRevision:52});
      items[0].vrooms[0].messageCount += 51;
    }
  }});
  if (mobile) await page.setViewportSize({width:320,height:810});
  const calls = [];
  const prompt = 'Review the transfer.\n<svg onload="alert(1)"> is plain text.';
  await page.route(origin + '/api',async route => {
    const request = route.request().postDataJSON();
    const {tool,args} = request;
    if (!tool.startsWith('vroom.')) return route.fallback();
    calls.push(request);
    const deny = () => route.fulfill({status:403,json:{error:'Denied'}});
    const product = products.find(p => p.id === request.product);
    const summary = product?.vrooms.find(s => s.id === args.id);
    if (!summary || !product.permissions.includes(tool)) return deny();
    if (tool === 'vroom.read' && Object.keys(args).length === 1) {
      const actor = 'mapper@' + product.user;
      const inherited = fork && args.id === id ? Array.from({length:51},(_,index) => ({
        action:'message',actor,at,revision:index + 2,message:'Prior note ' + index,inherited:true,sourceId,
      })) : [];
      return route.fulfill({json:{...summary,tasks:[],pins:[{target:'component:queue',hash:digest('d')}],
        entries:[...inherited,{action:inherited.length ? 'fork' : 'create',actor,at,revision:1},
          {action:'message',actor,at,revision:2,message:'Review ' + summary.title},
          {action:'generate',actor,at,revision:3,provider:'local',message:'What is missing?'},
          {action:'respond',actor,at,revision:4,provider:'local',model:'fixture',message:'Confirm the cutoff.'}]}});
    }
    if (tool !== 'vroom.handoff' || args.objective === 'Denied export') return deny();
    const references = [...args.references].sort().map(uri => ({
      uri,kind:uri.split('/').at(-2),text:'Approved excerpt',digest:digest('b'),
    }));
    return route.fulfill({json:{product:summary.product,id:summary.id,revision:summary.revision,
      stage:args.stage,template:args.template,bytes:850,digest:digest('c'),prompt,references,
      graph:{nodes:[{id:'agent',data:{task:'Review supplied evidence.'}},
        {id:'output',data:{format:'JSON object',required:['findings','citations'],citations:'Cite each claim.'}},
        {id:'exit',data:['Flag unmet guardrails.']}]},
      guidance:{iterations:2,signals:['handoff','verify'],considerations:[
        {id:'example',title:'Review controls',priority:1,url:'https://example.org/check',
          question:'Who approves the change?',guardrail:'Seek approval.',rationale:'Maintain traceability.'},
      ]}}});
  });
  await page.evaluate(() => Object.defineProperty(navigator,'clipboard',{
    value:{writeText:async value => { window.copied = value }},
  }));
  const btn = name => page.getByRole('button',{name,exact:true});
  const copied = () => page.evaluate(() => window.copied);
  await btn('Vrooms').click();
  const search = page.getByRole('searchbox',{name:'Search Vrooms'});
  await search.fill(uri);
  assert.equal(await page.locator('.room-link').count(),1);
  await search.press('Enter');
  await page.locator('.vroom-workspace').waitFor();
  return {page,btn,copied,calls,products,id,uri,peer,prompt,source:'vroom://dispatch/' + sourceId};
}

// Ordinals are inclusive and distinct from source revisions. Use a frozen
// fixture so a new room edit cannot move a test's next page.
async function interceptPages(page,{id,product,revision},messages,inspect = row => row) {
  const calls = [];
  await page.route(origin + '/api',async route => {
    const request = route.request().postDataJSON();
    if (request.tool !== 'vroom.read' || !request.args.entries) return route.fallback();
    calls.push(request);
    const {limit,order,minEntry=1,maxEntry=messages.length} = request.args.entries;
    const span = messages.slice(minEntry-1,maxEntry);
    const items = order === 'ascending' ? span.slice(0,limit) : span.slice(-limit);
    const value = await inspect({id,product,revision,total:messages.length,items,more:span.length>limit},calls.length);
    if (!value) return route.fulfill({status:403,json:{error:'Private failure diagnostics'}});
    await route.fulfill({json:value});
  });
  return calls;
}

async function openTranscriptExport(t,count,modify = value => value,mobile = false) {
  const {page,btn,room,product,add} = await openVroom(t,mobile);
  if (mobile) await page.setViewportSize({width:320,height:720});
  const messages = Array.from({length:count},(_,i) => {
    const message = 'Review 📦\nItem ' + (i+1);
    add(room,{action:'message',message});
    return {id:i+1,sourceId:room.id,revision:room.revision,role:'user',message};
  });
  const {id,revision} = room;
  await btn('Refresh').click();
  await page.locator('main:not([inert]) .room-heading').getByText('Revision ' + revision,{exact:true}).waitFor();
  await interceptPages(page,room,messages);
  const exports = [], downloads = [];
  const jsonl = '{"format":1,"type":"commit","seq":1,"writes":[{"type":"conversation","value":{"id":1}}]}\n' +
    messages.map(({id,message}) => JSON.stringify({format:1,type:'commit',seq:id+1,writes:[
      {type:'entry',value:{id:id+1,conversationId:1,kind:'text',data:{message}}}]} )+'\n').join('');
  page.on('download',file => downloads.push(file));
  await page.route(origin + '/api',async route => {
    const body = route.request().postDataJSON();
    if (body.tool !== 'vroom.read' || !('exportRevision' in body.args)) return route.fallback();
    exports.push(body);
    const result = await modify({id,revision,product:product.id,entries:count,format:'pi.durable.jsonl.v1',jsonl},exports.length);
    if (!result) return route.fulfill({status:403,json:{error:'Private failure diagnostics'}});
    await route.fulfill({json:result});
  });
  await btn('Browse messages').click();
  await page.locator('.message-browser button:enabled').filter({hasText:'Export transcript'}).waitFor();
  return {page,btn,room,product,add,exports,downloads,jsonl,revision};
}

async function downloadedTranscript(page,btn,expected) {
  const loading = page.waitForEvent('download');
  await btn('Download main.jsonl').click();
  const file = await loading;
  assert.equal(file.suggestedFilename(),'main.jsonl');
  const bytes = [];
  for await (const chunk of await file.createReadStream()) bytes.push(chunk);
  assert.deepEqual(Buffer.concat(bytes),Buffer.from(expected));
}

test('Export transcript confirms the full pinned revision and preserves the exact host bytes', async t => {
  const {page,btn,room,add,exports,downloads,jsonl,revision} =
    await openTranscriptExport(t,21,value => ({...value,filename:'ignored.txt'}));
  await btn('Earlier').click();
  await page.getByText('1–1 of 21').waitFor();
  add(room,{action:'reset'});
  await page.evaluate(() => refresh(active,true));
  const prepare = btn('Export transcript');
  await prepare.press('Enter');
  assert.ok(await btn('Cancel').evaluate(el => el === document.activeElement));
  assert.match(await page.locator('#transcript-warning').textContent(),/inherited.*summarized.*reset.*access controls/);
  await btn('Cancel').press('Enter');
  assert.ok(await prepare.evaluate(el => el === document.activeElement));
  await prepare.click();
  assert.equal(exports.length+downloads.length,0);
  await downloadedTranscript(page,btn,jsonl);
  assert.deepEqual(exports,[{tool:'vroom.read',product:room.product,args:{id:room.id,exportRevision:revision}}]);
  assert.equal(downloads.length,1);
  assert.ok(await page.getByText('1–1 of 21').isVisible());
});

test('Export transcript supports a 320px viewport and an empty conversation', async t => {
  const {page,btn,exports,jsonl} = await openTranscriptExport(t,0,undefined,true);
  await btn('Export transcript').tap();
  for (const name of ['Cancel','Download main.jsonl']) {
    assert.ok((await btn(name).boundingBox()).height >= 44);
  }
  assert.ok(await page.locator('dialog').evaluate(el => el.scrollWidth <= el.clientWidth));
  await downloadedTranscript(page,btn,jsonl);
  assert.equal(exports.length,1);
});

test('Export transcript refuses denied, stale and mismatched responses without revealing details', async t => {
  const failures = [null,{product:'returns'},{id:randomUUID()},{revision:42},{entries:0},{format:'other'},{jsonl:''}];
  const {page,btn,downloads} = await openTranscriptExport(t,1,(value,n) => {
    const fields = failures[n-1];
    return fields && {...value,jsonl:'Private text',...fields};
  });
  for (const _ of failures) {
    await btn('Export transcript').click();
    await btn('Download main.jsonl').click();
    await page.getByText('Transcript unavailable.',{exact:false}).waitFor();
    assert.doesNotMatch(await page.locator('dialog').textContent(),/Private/);
  }
  assert.equal(downloads.length,0);
});

test('Export transcript drops a pending download after cancel, close or permission loss', async t => {
  const {page,btn,product,downloads} = await openTranscriptExport(t,1);
  // Delay the decoded response to exercise cancellation even after fetch has completed.
  await page.evaluate(() => {
    const send = window.fetch;
    window.fetch = async (url,options) => {
      const response = await send(url,options);
      if (!JSON.parse(options.body).args?.exportRevision) return response;
      const value = await response.json();
      return {ok:true,json:()=>new Promise(resolve => {
        window.activeExport = {signal:options.signal,release:() => resolve(value)};
      })};
    };
  });
  for (const action of ['Cancel','Close dialog','Revoke']) {
    await btn('Export transcript').click();
    await btn('Download main.jsonl').click();
    await page.waitForFunction(() => !!window.activeExport);
    assert.ok(await btn('Download main.jsonl').isDisabled());
    if (action === 'Revoke') {
      product.permissions = ['map.view'];
      product.vrooms = [];
      await page.evaluate(() => refresh(active,true));
    } else await btn(action).click();
    await page.waitForFunction(() => window.activeExport.signal.aborted);
    if (action === 'Close dialog') await btn('Browse messages').click();
    await page.evaluate(() => {
      window.activeExport.release();
      delete window.activeExport;
    });
    if (action === 'Revoke') assert.equal(await page.locator('.message-browser').count(),0);
    else await btn('Export transcript').waitFor();
  }
  assert.equal(downloads.length,0);
});

test('Browse messages uses a fixed revision, adjacent pages and keyboard focus across a concurrent reset', async t => {
  const {page,room,add,btn} = await openVroom(t);
  add(room,{action:'message',message:'Before reset'});
  add(room,{action:'reset'});
  const messages = [];
  for (let id=1; id<=45; id++) {
    const answer = id === 45;
    if (answer) add(room,{action:'preview',taskId:'fixture'});
    const message = answer ? '<img src=x> Confirm the owner.' : 'Decision ' + id;
    add(room,{action:answer ? 'respond' : id === 44 ? 'generate' : 'message',message,model:'demo',provider:'local'});
    messages.push({id,sourceId:room.id,revision:room.revision,role:answer ? 'assistant' : 'user',message});
  }
  await btn('Refresh').click();
  // Wait for the updated revision and active controls before using keys.
  await page.locator('main:not([inert]) .room-heading').getByText('Revision ' + room.revision,{exact:true}).waitFor();
  const input = page.locator('#vroom-message');
  await input.fill('Local draft');
  const atRevision = room.revision;
  const calls = await interceptPages(page,room,messages);
  const browse = btn('Browse messages'), earlier = btn('Earlier'), later = btn('Later');
  const range = page.locator('.message-range[role=status]'), rows = page.locator('.message-page .body');
  // Open the reader while a quiet poll is waiting for a newer transcript.
  const resume = Promise.withResolvers();
  const updating = req => {
    if (req.url() !== origin + '/api') return false;
    const {tool,args} = req.postDataJSON();
    return tool === 'vroom.read' && args.id === room.id && !args.entries;
  };
  await page.route(origin + '/api',async route => {
    if (updating(route.request())) await resume.promise;
    return route.fallback();
  });
  add(room,{action:'reset'});
  const pending = page.waitForRequest(updating);
  await page.evaluate(() => { window.roomRefresh = refresh(active,true); });
  try {
    await pending;
    await browse.press('Enter');
    await range.filter({hasText:'26–45 of 45'}).waitFor();
  } finally { resume.resolve() }
  await page.evaluate(() => window.roomRefresh);
  assert.ok(await range.isVisible());
  assert.deepEqual(await rows.allTextContents(),messages.slice(25).map(m => m.message));
  assert.ok(await range.evaluate(el => el === document.activeElement));
  assert.ok(await later.isDisabled());
  assert.equal(await page.locator('.message-page img, .message-page .copy-reference').count(),0);
  assert.equal(await page.locator('.message-page .room-response').filter({hasText:'Untrusted model output'}).count(),1);
  await page.evaluate(() => refresh(active,true));
  await page.keyboard.press('Tab');
  await page.keyboard.press('Enter');
  await range.filter({hasText:'6–25 of 45'}).waitFor();
  assert.ok(await earlier.evaluate(el => el === document.activeElement));
  await earlier.press('Space');
  await range.filter({hasText:'1–5 of 45'}).waitFor();
  assert.ok(await earlier.isDisabled());
  assert.ok(await range.evaluate(el => el === document.activeElement));
  assert.deepEqual(await rows.allTextContents(),messages.slice(0,5).map(m => m.message));
  await later.press('Enter');
  await range.filter({hasText:'6–25 of 45'}).waitFor();
  await later.press('Enter');
  await range.filter({hasText:'26–45 of 45'}).waitFor();
  assert.deepEqual(calls,[{}, {maxEntry:25}, {maxEntry:5}, {minEntry:6,order:'ascending'},
    {minEntry:26,order:'ascending'}].map(bounds => ({tool:'vroom.read',product:room.product,
      args:{id:room.id,entries:{limit:20,atRevision,...bounds}}})));
  await page.locator('.message-page .room-response .link').click();
  await page.locator('.room-response.search-target:focus[data-entry-revision="' + atRevision + '"]').waitFor();
  assert.equal(await input.inputValue(),'Local draft');
  assert.equal(await page.locator('dialog').isVisible(),false);
});

test('Browse messages on mobile opens and copies the original fork source at its own revision', async t => {
  const {page,btn,products,id,copied,source,uri} = await openHandoff(t,true,true);
  const room = products[0].vrooms[0], sourceId = source.split('/').at(-1);
  const messages = Array.from({length:51},(_,i) => ({
    id:i+1,role:'user',sourceId,revision:i+2,message:'Prior note ' + i,
  }));
  messages.push({id:52,role:'user',sourceId:id,revision:2,message:'Review Carrier cutoff'},
    {id:53,role:'user',sourceId:id,revision:3,message:'What is missing?'},
    {id:54,role:'assistant',sourceId:id,revision:4,message:'Confirm the cutoff.'});
  await interceptPages(page,room,messages);
  await page.route(origin + '/api',route => {
    const {tool,args} = route.request().postDataJSON();
    if (tool !== 'vroom.read' || args.id !== sourceId) return route.fallback();
    const entries = messages.slice(0,51).map(item => ({action:'message',message:item.message,
      revision:item.revision,actor:'mapper@'+products[0].user,at:room.updatedAt}));
    return route.fulfill({json:{...products[0].vrooms[1],entries,pins:[],tasks:[]}});
  });
  await btn('Browse messages').tap();
  await btn('Copy message 52 reference').tap();
  assert.equal(await copied(),uri + '/entry/2');
  const earlier = btn('Earlier');
  assert.ok((await earlier.boundingBox()).height >= 44);
  await earlier.tap();
  await page.getByText('15–34 of 54').waitFor();
  await earlier.tap();
  await page.getByText('1–14 of 54').waitFor();
  assert.ok(await page.locator('dialog').evaluate(el => el.scrollWidth <= el.clientWidth));
  assert.ok(await page.locator('.message-page').evaluate(el => el.scrollWidth <= el.clientWidth));
  await btn('Copy message 1 reference').tap();
  assert.equal(await copied(),source + '/entry/2');
  await page.locator('.message-page li').first().getByRole('button',{name:'Open original message'}).tap();
  await page.locator('.vroom-workspace[data-room="' + sourceId + '"] .search-target:focus').waitFor();
  assert.equal(await page.locator('.search-target .body').textContent(),'Prior note 0');
});

test('Browse messages handles empty read-only archives, rejects mismatched pages and restores focus', async t => {
  const {page,product,room,add,btn} = await openVroom(t);
  add(room,{action:'message',message:'Before reset'});
  add(room,{action:'reset'});
  add(room,{action:'archive'});
  product.permissions = ['map.view','vroom.read'];
  await btn('Refresh').click();
  await page.getByText('This Vroom is archived.').waitFor();
  const calls = await interceptPages(page,room,[],(result,n) => n===1 ?
    {...result,revision:room.revision-1,items:[{message:'Stale private text'}]} : result);
  const browse = btn('Browse messages');
  await browse.click();
  await page.getByText('Messages unavailable.').waitFor();
  assert.doesNotMatch(await page.locator('dialog').textContent(),/Stale private text|Before reset/);
  await btn('Retry').click();
  await page.getByText('No messages yet.').waitFor();
  assert.ok(await btn('Earlier').isDisabled());
  assert.ok(await btn('Later').isDisabled());
  assert.equal(calls.length,2);
  await page.keyboard.press('Escape');
  await page.locator('dialog').waitFor({state:'hidden'});
  assert.ok(await browse.evaluate(el => el === document.activeElement));
});

test('Browse messages drops a pending page and copy actions on revocation', async t => {
  const {page,product,room,add,btn} = await openVroom(t);
  product.permissions.push('vroom.handoff');
  const messages = Array.from({length:21},(_,i) => {
    const message = 'Restricted text ' + i;
    add(room,{action:'message',message});
    return {id:i+1,sourceId:room.id,revision:room.revision,role:'user',message};
  });
  await btn('Refresh').click();
  await page.locator('main:not([inert]) .room-heading').getByText('Revision ' + room.revision,{exact:true}).waitFor();
  const release = Promise.withResolvers();
  await interceptPages(page,room,messages,async (value,n) => {
    if (n === 2) await release.promise;
    return value;
  });
  await btn('Browse messages').click();
  await btn('Copy message 2 reference').waitFor();
  // Observe the signal passed to fetch. An intercepted response can
  // finish before Chromium emits a network-level failure event.
  await page.evaluate(() => {
    const send = window.fetch;
    window.fetch = (url,options) => {
      if (JSON.parse(options.body).args?.entries?.maxEntry === 1) window.pageSignal = options.signal;
      return send(url,options);
    };
  });
  const pending = page.waitForRequest(req => req.url() === origin + '/api' &&
    req.postDataJSON().args.entries?.maxEntry === 1);
  await btn('Earlier').click();
  await pending;
  try {
    product.permissions = ['map.view'];
    product.vrooms = [];
    await page.evaluate(() => refresh(active,true));
    await page.locator('dialog').waitFor({state:'hidden'});
    await page.waitForFunction(() => window.pageSignal?.aborted);
  } finally { release.resolve() }
  assert.equal(await page.locator('.message-browser,.vroom-workspace,.copy-reference').count(),0);
  assert.doesNotMatch(await page.locator('body').textContent(),/Restricted text/);
});

async function interceptSearch(page, answer) {
  const calls = [];
  await page.route(origin + '/api',async route => {
    const request = route.request().postDataJSON();
    if (request.tool !== 'vroom.read' || !('query' in request.args)) return route.fallback();
    calls.push(request);
    const value = await answer(request.product,request.args.query);
    if (!value) return route.fulfill({status:403,json:{error:'Private failure diagnostics'}});
    await route.fulfill({json:{product:request.product,more:false,...value}});
  });
  return calls;
}

function messageHit(room,snippet,revision = 2,role = 'user') {
  return {id:room.id,title:room.title,archived:room.archived,revision,role,at:room.updatedAt,snippet};
}

function pluginInventory(product,revision=0,off=[]) {
  const fields = [['pi.search','vroom.read'],['pi.context','vroom.context'],['pi.markdown-documents','vroom.write']];
  return {product:product.id,revision,status:'inventory',applied:false,also:[],states:fields.map(([name,grant]) =>
    ({name,on:!off.includes(name),available:product.permissions.includes(grant),source:'default'}))};
}

async function pluginFixture(page,product) {
  const requests = [];
  await page.route(origin + '/api',async route => {
    const request = route.request().postDataJSON();
    const {tool,args} = request;
    if (!tool.startsWith('plugins.')) return route.fallback();
    requests.push(request);
    assert.equal(request.product,product.id);
    assert.equal(route.request().headers()['x-hashish-map'],secret);
    const current = product.plugins;
    if (tool === 'plugins.read') return route.fulfill({json:current});
    if (args.revision !== current.revision) return route.fulfill({status:409,json:{error:'Plugin revision conflict'}});
    const enabled = name => current.states.find(row => row.name === name).on;
    const also = args.plugins.includes('pi.search') && !args.on && enabled('pi.context') ? ['pi.context'] :
      args.plugins.includes('pi.context') && args.on && !enabled('pi.search') ? ['pi.search'] : [];
    if (tool === 'plugins.preview') {
      return route.fulfill({json:{...current,also,status:also.length ? 'needsCompanions' : 'consistent'}});
    }
    assert.equal(tool,'plugins.save');
    assert.ok(also.every(name => args.plugins.includes(name)));
    product.plugins = {...current,revision:current.revision+1,states:current.states.map(row =>
      args.plugins.includes(row.name) ? {...row,on:args.on,source:'app'} : row)};
    return route.fulfill({json:{...product.plugins,status:'saved',applied:true}});
  });
  return requests;
}

test('plugin settings identify locked switches without sending a write',async t => {
  const {page,product,btn} = await openVroom(t);
  product.plugins = pluginInventory(product,0,['pi.context']);
  product.plugins.states[0].source = 'admin';
  product.plugins.states[1].source = 'file';
  const requests = await pluginFixture(page,product);
  await btn('Refresh').click();
  await btn('Plugin settings').click();
  const toggle = name => page.getByRole('switch',{name,exact:true});
  assert.ok(await toggle('Search messages').isDisabled());
  assert.ok(await toggle('Context preview').isDisabled());
  assert.equal(await toggle('Context preview').getAttribute('aria-checked'),'false');
  assert.ok(await toggle('Markdown reviews').isEnabled());
  assert.equal(await page.getByText('Set by device policy.').count(),1);
  assert.equal(await page.getByText('Set in the switch file.').count(),1);
  assert.deepEqual(requests,[]);
  await toggle('Markdown reviews').click();
  await btn('Cancel').click();
  assert.ok(await toggle('Search messages').isDisabled());
  assert.ok(await toggle('Context preview').isDisabled());
  assert.deepEqual(requests.map(r=>r.tool),['plugins.preview']);
});

test('plugin settings preview related changes, cancel and apply only the confirmed product selection',async t => {
  const {page,product,btn} = await openVroom(t);
  assert.equal(await btn('Plugin settings').count(),0);
  product.permissions.push('vroom.handoff');
  product.plugins = pluginInventory(product);
  const requests = await pluginFixture(page,product);
  await page.locator('#vroom-message').fill('Keep this local draft');
  await btn('Refresh').click();
  // Refresh replaces the inert composer. The settings button only exists
  // in the new snapshot, so wait for it before checking the restored draft.
  await btn('Plugin settings').waitFor();
  assert.equal(await page.locator('#vroom-message').inputValue(),'Keep this local draft');
  await btn('Plugin settings').click();
  const toggle = name => page.getByRole('switch',{name,exact:true});
  assert.equal(await toggle('Search messages').getAttribute('aria-checked'),'true');
  assert.equal(await page.getByRole('switch').count(),3);
  assert.deepEqual(requests,[]);
  await page.keyboard.press('Space');
  await btn('Apply changes').waitFor();
  assert.match(await page.locator('#plugin-summary').textContent(),/Context preview will also turn off/);
  assert.deepEqual(requests,[{tool:'plugins.preview',product:'dispatch',
    args:{revision:0,plugins:['pi.search'],on:false}}]);
  await btn('Cancel').click();
  assert.equal(requests.length,1);
  assert.equal(await toggle('Search messages').getAttribute('aria-checked'),'true');
  await toggle('Search messages').click();
  await btn('Apply changes').click();
  await page.getByText('Changes saved.').waitFor();
  assert.deepEqual(requests.at(-1),{tool:'plugins.save',product:'dispatch',
    args:{revision:0,plugins:['pi.search','pi.context'],on:false}});
  assert.equal(await toggle('Context preview').getAttribute('aria-checked'),'false');
  await page.keyboard.press('Escape');
  await page.keyboard.press('Control+k');
  assert.equal(await page.locator('dialog').isVisible(),false);
  assert.equal(await page.locator('#search-messages').isVisible(),false);
  assert.equal(await btn('Build Vroom context').count(),0);
  assert.equal(await btn('Summarize context').count(),0);
  assert.equal(await btn('Run context check').isVisible(),true);
  assert.equal(await btn('Build handoff').isVisible(),true);
  assert.equal(await page.locator('#vroom-message').inputValue(),'Keep this local draft');
  await btn('Plugin settings').click();
  await toggle('Context preview').click();
  await page.getByText(/Search messages will also turn on/).waitFor();
  await btn('Apply changes').click();
  await page.getByText('Changes saved.').waitFor();
  assert.deepEqual(requests.at(-1).args,{revision:1,plugins:['pi.context','pi.search'],on:true});
  await btn('Close dialog').click();
  assert.equal(await btn('Build Vroom context').isVisible(),true);
  assert.equal(await page.locator('#search-messages').isVisible(),true);
});

test('mobile plugin settings separate search preferences from access and summary filtering',async t => {
  let products;
  const {page} = await openMap(t,{mobile:true,prepare:list => {
    withVroomDirectory(list);
    products = list;
    list[0].plugins = pluginInventory(list[0],2,['pi.search','pi.context']);
    list[1].plugins = pluginInventory(list[1]);
  }});
  await page.setViewportSize({width:320,height:810});
  const requests = await pluginFixture(page,products[0]);
  const search = await interceptSearch(page,()=>({hits:[]}));
  await page.locator('#search-messages').click();
  assert.deepEqual(await page.locator('#message-search-product option').allTextContents(),['All searchable products','Returns']);
  await page.locator('#message-search').fill('queue');
  await page.getByText('No messages found.').waitFor();
  assert.deepEqual(search.map(r=>r.product),['returns']);
  await page.locator('#dismiss').tap();
  await page.locator(dispatch + ' .node-main').click();
  await page.locator('.room-preview .plugin-settings').click();
  await page.getByRole('switch',{name:'Context preview'}).click();
  await page.getByText(/Search messages will also turn on/).waitFor();
  assert.equal(await page.locator('.plugin-option .plugin-access').count(),2);
  await page.getByText('Your preference will be saved. Access is still required.').waitFor();
  assert.ok(await page.locator('dialog').evaluate(el => el.scrollWidth <= el.clientWidth));
  await page.keyboard.press('Escape');
  await page.locator('#rooms').click();
  await page.setViewportSize({width:320,height:568});
  await page.getByRole('searchbox',{name:'Search Vrooms'}).fill('alerts');
  await page.getByText('Missed alerts').waitFor();
  await page.locator('.room-group .plugin-settings').click();
  await page.getByRole('switch',{name:'Context preview'}).click();
  const apply = page.getByRole('button',{name:'Apply changes'});
  await apply.waitFor();
  assert.ok(await apply.evaluate(el => {
    const dialog = el.closest('dialog').getBoundingClientRect(), bounds = el.getBoundingClientRect();
    return bounds.top >= dialog.top && bounds.bottom <= Math.min(dialog.bottom,innerHeight);
  }));
  await apply.tap();
  await page.getByText('Changes saved.').waitFor();
  assert.equal(await page.locator('.plugin-access').count(),2);
  assert.deepEqual(requests.at(-1).args,{revision:2,on:true,plugins:['pi.context','pi.search']});
  await page.keyboard.press('Escape');
  assert.equal(await page.getByRole('searchbox',{name:'Search Vrooms'}).inputValue(),'alerts');
  assert.ok(await page.locator('#board').evaluate(el => el.scrollWidth <= el.clientWidth));
});

test('plugin settings preserve existing reviews and ordinary file editing when review authoring is disabled',async t => {
  const {page,product,btn,files,commit} = await openFileRoom(t);
  const path = 'plan/goal.md';
  commit({action:'put_file',path,content:'Review me'});
  commit({action:'comment_file',path,hash:files.get(path).digest,comments:[{start:0,end:6,text:'Existing review'}]});
  product.plugins = pluginInventory(product);
  const requests = await pluginFixture(page,product);
  await btn('Refresh').click();
  await btn('Plugin settings').click();
  await page.getByRole('switch',{name:'Markdown reviews'}).click();
  await btn('Apply changes').click();
  await page.getByText('Changes saved.').waitFor();
  assert.deepEqual(requests.at(-1).args,{revision:0,on:false,plugins:['pi.markdown-documents']});
  await page.keyboard.press('Escape');
  await page.getByText('Existing review').waitFor();
  await btn('Open reviewed version').waitFor();
  await page.locator('#lifecycle-files').click();
  const area = page.locator('#lifecycle-content');
  await area.waitFor();
  assert.ok(await area.isEditable());
  assert.equal(await page.locator('.file-comments').count(),0);
  await area.fill('File draft');
  assert.equal(await page.locator('#lifecycle-save').isEnabled(),true);
  product.plugins = pluginInventory(product,2);
  await page.evaluate(()=>refresh(active,true));
  await page.locator('#lifecycle-comment').waitFor();
  assert.equal(await area.inputValue(),'File draft');
  product.plugins = pluginInventory(product,3,['pi.markdown-documents']);
  await page.evaluate(()=>refresh(active,true));
  await area.waitFor();
  assert.equal(await page.locator('#lifecycle-comment,#lifecycle-replace').count(),0);
  assert.equal(await area.inputValue(),'File draft');
  await btn('Discard draft').click();
  // Re-enable and disable twice in the same live editor. Each transition
  // must invalidate the encrypted copy as well as the rendered controls.
  for (const version of [4,6]) {
    product.plugins = pluginInventory(product,version);
    await page.evaluate(()=>refresh(active,true));
    await page.locator('#lifecycle-comment').waitFor();
    assert.equal(await page.locator('.review-list').count(),0);
    await area.evaluate(field=>field.setSelectionRange(0,6));
    await page.locator('#lifecycle-comment').click();
    await page.locator('#lifecycle-comment-text').fill('Private draft '+version);
    await page.locator('#lifecycle-comment-add').click();
    await storedReview(page);
    product.plugins = pluginInventory(product,version+1,['pi.markdown-documents']);
    await page.evaluate(()=>refresh(active,true));
    await area.waitFor();
    await noStoredReviews(page);
    assert.equal(await page.locator('.file-comments').count(),0);
  }
});

test('plugin settings recover an unavailable store and require a fresh preview after conflicts',async t => {
  const {page,product,btn} = await openVroom(t);
  const unavailable = pluginInventory(product);
  product.plugins = {...unavailable,status:'unavailable',states:unavailable.states.map(row =>
    ({...row,source:'unavailable',on:false,available:false}))};
  const requests = await pluginFixture(page,product);
  await btn('Refresh').click();
  await btn('Plugin settings').waitFor();
  assert.equal(await page.locator('#search-messages').isVisible(),false);
  assert.equal(await btn('Build Vroom context').count(),0);
  assert.equal(await btn('Summarize context').count(),0);
  assert.equal(await page.locator('#vroom-message').isEditable(),true);
  await btn('Plugin settings').click();
  assert.equal(await page.getByRole('switch').count(),0);
  product.plugins = pluginInventory(product,4);
  await btn('Refresh settings').click();
  const toggle = page.getByRole('switch',{name:'Context preview'});
  await toggle.click();
  assert.deepEqual(requests[0],{tool:'plugins.read',product:'dispatch',args:{}});
  await btn('Apply changes').waitFor();
  product.plugins = pluginInventory(product,5,['pi.context']);
  await btn('Apply changes').click();
  await page.getByText(/Settings changed elsewhere/).waitFor();
  assert.equal(await btn('Apply changes').count(),0);
  await btn('Refresh settings').click();
  await page.getByText('Settings refreshed.').waitFor();
  assert.equal(await toggle.getAttribute('aria-checked'),'false');
  assert.deepEqual(requests.map(r=>r.tool),['plugins.read','plugins.preview','plugins.save','plugins.read']);
});

test('plugin settings invalidate stale confirmations, late responses and revoked access',async t => {
  const {page,product,btn} = await openVroom(t);
  product.plugins = pluginInventory(product);
  const requests = await pluginFixture(page,product);
  await btn('Refresh').click();
  await btn('Plugin settings').click();
  await page.getByRole('switch',{name:'Context preview'}).click();
  await btn('Apply changes').waitFor();
  product.plugins = pluginInventory(product,1,['pi.context']);
  await page.evaluate(()=>refresh(active,true));
  assert.equal(await page.locator('dialog').isVisible(),false);
  assert.equal(await btn('Build Vroom context').count(),0);
  assert.equal(await btn('Summarize context').count(),0);
  const delayed = Promise.withResolvers();
  await page.route(origin+'/api',async route=>{
    if(route.request().postDataJSON().tool!=='plugins.preview') return route.fallback();
    const packet={...product.plugins,status:'consistent'};
    await delayed.promise;
    await route.fulfill({json:packet});
  });
  await btn('Plugin settings').click();
  const wait = page.waitForRequest(req=>req.method()==='POST' && req.postDataJSON().tool==='plugins.preview');
  await page.getByRole('switch',{name:'Markdown reviews'}).click();
  await wait;
  product.permissions = ['map.view'];
  delete product.plugins;
  await page.evaluate(()=>refresh(active,true));
  delayed.resolve();
  await page.locator(dispatch).waitFor();
  assert.equal(await page.locator('dialog').isVisible(),false);
  assert.equal(await page.locator('#plugin-settings,.plugin-settings').count(),0);
  assert.deepEqual(requests.map(r=>r.tool),['plugins.preview']);
});

test('plugin settings reject unexpected companions and invalidate open previews when a feature turns off',async t => {
  const {page,product,btn} = await openVroom(t);
  product.plugins = pluginInventory(product);
  const requests = [];
  await page.route(origin+'/api',async route=>{
    const request = route.request().postDataJSON();
    if (!request.tool.startsWith('plugins.')) return route.fallback();
    requests.push(request);
    await route.fulfill({json:{...product.plugins,status:'needsCompanions',also:['pi.markdown-documents']}});
  });
  await btn('Refresh').click();
  await btn('Plugin settings').click();
  await page.getByRole('switch',{name:'Search messages'}).click();
  await btn('Refresh settings').waitFor();
  assert.equal(await btn('Apply changes').count(),0);
  assert.deepEqual(requests.map(r=>r.tool),['plugins.preview']);
  await btn('Close dialog').click();
  await btn('Build Vroom context').click();
  await page.locator('.context-preview').waitFor();
  product.plugins = pluginInventory(product,1,['pi.context']);
  await page.evaluate(()=>refresh(active,true));
  assert.equal(await page.locator('dialog').isVisible(),false);
  await page.locator('#search-messages').click();
  product.plugins = pluginInventory(product,2,['pi.search','pi.context']);
  await page.evaluate(()=>refresh(active,true));
  assert.equal(await page.locator('dialog').isVisible(),false);
  assert.equal(await page.locator('#search-messages').isVisible(),false);
  assert.equal(await btn('Vrooms').isVisible(),true);
});

test('IME confirmation leaves Vroom links, search navigation and handoff references untouched', async t => {
  const {page,btn,uri,products,calls} = await openHandoff(t);
  const entry = uri + '/entry/2';
  await btn('Build handoff').click();
  const manual = page.locator('#handoff-uri');
  await manual.fill(entry);
  assert.equal(await dispatchRoomKey(manual,{keyCode:229}),false);
  assert.equal(await manual.inputValue(),entry);
  assert.equal(await page.locator('.handoff-list li').count(),0);
  await manual.press('Enter');
  assert.equal(await page.locator('.handoff-list li').count(),1);
  await btn('Close dialog').click();
  await btn('Back to map').click();
  await btn('Vrooms').click();
  const directory = page.getByRole('searchbox',{name:'Search Vrooms'});
  await directory.fill(uri);
  assert.equal(await dispatchRoomKey(directory,{keyCode:229}),false);
  assert.equal(await dispatchRoomKey(directory,{key:'k',ctrlKey:true,keyCode:229}),false);
  assert.equal(await page.locator('#message-search').count(),0);
  await directory.press('Control+k');
  const search = page.locator('#message-search');
  await interceptSearch(page,product => ({hits:product === 'dispatch'
    ? [messageHit(products[0].vrooms[0],'Review the cutoff')] : []}));
  await search.fill('cutoff');
  const result = page.locator('.message-result');
  await result.waitFor();
  assert.equal(await dispatchRoomKey(search,{key:'ArrowDown',keyCode:229}),false);
  assert.equal(await dispatchRoomKey(search,{keyCode:229}),false);
  assert.ok(await search.evaluate(el => document.activeElement === el));
  await search.press('ArrowDown');
  assert.equal(await dispatchRoomKey(result,{key:'ArrowUp',isComposing:true}),false);
  assert.ok(await result.evaluate(el => document.activeElement === el));
  assert.equal(calls.length,1);
});

test('message search opens exact cross-product turns and safely copies handoff references', async t => {
  const {page,btn,copied,products,calls,peer} = await openHandoff(t,false,true);
  const [local,other] = products.map(p => p.vrooms[0]);
  const requests = await interceptSearch(page,(product,query) => {
    if (query !== 'cutoff') return {hits:[]};
    return {hits:[product === 'dispatch' ? messageHit(local,'Review Carrier cutoff') :
      messageHit(other,'<img src=x onerror=alert(1)> Confirm the cutoff.',4,'assistant')]};
  });
  await page.keyboard.press('Control+k');
  const input = page.locator('#message-search'), results = page.locator('.message-result');
  assert.ok(await input.evaluate(el => el === document.activeElement));
  await input.fill('   ');
  await page.waitForTimeout(225);
  assert.equal(requests.length,0);
  await input.fill('  cutoff ');
  await results.nth(1).waitFor();
  assert.deepEqual(requests.map(r => r.product).sort(),['dispatch','returns']);
  for (const req of requests) assert.deepEqual(req.args,{query:'cutoff',limit:36});
  assert.equal(calls.length,1); // No transcript requests during search.
  assert.equal(await page.locator('.search-hit img').count(),0);
  assert.equal(await results.locator('mark').count(),2);
  const row = page.locator('.search-hit').filter({hasText:'Assistant'});
  assert.match(await row.textContent(),/Return windows.*Returns.*<img src=x/);
  await row.locator('.copy-reference').click();
  assert.equal(await copied(),peer + '/entry/4');
  await row.locator('.message-result').click();
  await page.locator('.room-response.search-target[data-entry-revision="4"]:focus').waitFor();
  assert.deepEqual(calls.at(-1),{tool:'vroom.read',args:{id:other.id},product:'returns'});
  await page.keyboard.press('Meta+k');
  assert.equal(await input.inputValue(),'');
  await page.locator('#message-search-product').selectOption('dispatch');
  await input.fill('cutoff');
  await results.waitFor();
  assert.equal(requests.length,3);
  assert.equal(requests.at(-1).product,'dispatch');
  await input.press('ArrowDown');
  await page.keyboard.press('Enter');
  await page.locator('.search-target[data-entry-revision="2"]:focus').waitFor();
  assert.equal(await page.locator('.search-target .body').textContent(),'Review Carrier cutoff');
  assert.equal(await page.locator('dialog').isVisible(),false);
  assert.equal(page.url(),origin + '/');
  await btn('Search messages').click();
  await input.fill('no hits');
  await page.getByText('No messages found.').waitFor();
});

async function transcriptFixture(t,mobile=false) {
  const fixture = await openVroom(t,mobile);
  const {page,add,room,btn} = fixture;
  for (let i=1; i<=75; i++) add(room,{action:'message',message:'Note ' + i});
  const log = page.locator('.vroom-log');
  const refresh = () => page.evaluate(() => refresh(active,true));
  const tail = () => log.evaluate(el => el.scrollHeight - el.clientHeight - el.scrollTop);
  const jump = btn('Scroll to the end');
  await refresh();
  await nextFrames(page);
  assert.ok(await tail() <= 1);
  return {...fixture,log,refresh,tail,jump};
}

test('transcript keeps a two pixel move up during streaming and can resume from the composer',async t => {
  const {page,room,add,log,refresh,tail,jump} = await transcriptFixture(t);
  const task = {id:'new',kind:'generation',status:'running',attempt:1,
    preview:{text:'First paragraph',model:'test'}};
  room.tasks.push(task);
  const advance = () => add(room,{action:'preview',taskId:task.id,attempt:1});
  advance();
  await refresh();
  assert.ok(await tail() <= 1);
  const input = page.locator('#vroom-message');
  await input.fill('Keep my draft');
  await input.evaluate(el => el.setSelectionRange(2,5));
  const top = await log.evaluate(el => {
    el.dispatchEvent(new WheelEvent('wheel',{deltaY:-2}));
    el.scrollTop -= 2;
    return el.scrollTop;
  });
  await jump.waitFor();
  task.preview.text += '\nSecond paragraph'.repeat(8);
  advance();
  await refresh();
  await nextFrames(page);
  assert.ok(Math.abs(await log.evaluate(el => el.scrollTop) - top) <= 1);
  assert.ok(await tail() > 100);
  await jump.click();
  assert.ok(await tail() <= 1);
  assert.equal(await jump.count(),0);
  assert.deepEqual(await input.evaluate(el => [el===document.activeElement,el.value,el.selectionStart,el.selectionEnd]),
    [true,'Keep my draft',2,5]);
  task.status = 'completed';
  delete task.preview;
  add(room,{action:'respond',role:'assistant',model:'test',provider:'worker',taskId:task.id,message:'Done.'});
  await refresh();
  assert.ok(await tail() <= 1);
});

test('transcript follows a growing end after small downward wheel steps',async t => {
  const {page,log,jump} = await transcriptFixture(t);
  for (let i=1; i<=5; i++) {
    await log.evaluate((el,i) => {
      el.querySelector('.room-post:last-child').style.paddingBottom = (30*i + 15) + 'px';
      el.dispatchEvent(new WheelEvent('wheel',{deltaY:3}));
      el.scrollTop += 3;
    },i);
    await nextFrames(page);
  }
  await page.waitForFunction(() => {
    const log = document.querySelector('.vroom-log');
    return log.scrollHeight - log.clientHeight - log.scrollTop <= 1;
  });
  assert.equal(await jump.count(),0);
});

test('transcript holds a revealed row across new answers without marking them read',async t => {
  const fixture = await transcriptFixture(t);
  const {page,room,add,log,refresh,jump,tail} = fixture;
  const writes = await interceptSeen(page);
  const row = page.getByText('Note 28',{exact:true});
  const top = () => row.evaluate(el => el.getBoundingClientRect().top);
  await row.evaluate(el => el.scrollIntoView({block:'start'}));
  await jump.waitFor();
  const before = await top();
  addAnswer(fixture,'A new answer');
  await refresh();
  await nextFrames(page);
  assert.ok(Math.abs(await top()-before) <= 1);
  assert.equal(await log.locator('.room-response').count(),1);
  for (let i=0; i<100; i++) add(room,{action:'message',message:'Later ' + i});
  const newest = addAnswer(fixture,'Latest answer');
  await refresh();
  await nextFrames(page);
  assert.ok(Math.abs(await top()-before) <= 1);
  assert.ok(await log.locator('.room-post').count() <= 100);
  assert.deepEqual(writes,[]);
  await jump.press('Enter');
  await page.locator('.room-header [data-session-mark=idle]').waitFor();
  assert.deepEqual(writes.map(w => w.args.answerRevision),[newest]);
  assert.ok(await tail() <= 1);
  assert.equal(await log.evaluate(el => el===document.activeElement),true);
});

test('mobile transcript retains the first visible row while earlier history loads',async t => {
  const {page,log,jump,room,add,refresh} = await transcriptFixture(t,true);
  await log.evaluate(el => { el.scrollTop = 0 });
  await jump.waitFor();
  const row = page.getByText('Note 26',{exact:true});
  const top = () => row.evaluate(el => el.getBoundingClientRect().top);
  const before = await top();
  await page.getByRole('button',{name:/Load earlier entries/}).tap();
  await nextFrames(page);
  assert.ok(Math.abs(await top()-before) <= 1);
  add(room,{action:'message',message:'Later'});
  await refresh();
  await nextFrames(page);
  assert.ok(Math.abs(await top()-before) <= 1);
});

test('preview-only refreshes preserve a searched page and keep the live snapshot at the end', async t => {
  const {page,room,add,btn} = await openVroom(t);
  const task = {id:'fixture',kind:'generation',status:'running',provider:'worker.summary',
    attempt:1,preview:{model:'fixture-model',text:'Draft'}};
  room.tasks.push(task);
  add(room,{action:'generate',taskId:task.id,provider:task.provider,message:'Review alert ownership.'});
  add(room,{action:'claim',taskId:task.id,attempt:1});
  const advance = () => add(room,{action:'preview',taskId:task.id,attempt:1});
  for (let i=0; i<25; i++) advance();
  add(room,{action:'message',message:'Earlier decision'});
  const earlier = room.revision;
  for (let i=0; i<60; i++) add(room,{action:'message',message:'Update ' + i});
  const latest = room.revision;
  advance();
  await btn('Refresh').click();
  await page.locator('.room-live-preview').waitFor();
  await interceptSearch(page,(_,query) => ({hits:[messageHit(room,query,query === 'Earlier decision' ? earlier : latest)]}));
  const search = async text => {
    await btn('Search messages').click();
    await page.locator('#message-search').fill(text);
    await page.locator('.message-result').click();
    await page.locator('.search-target:focus').filter({hasText:text}).waitFor();
  };
  await search('Earlier decision');
  await btn('Load later entries · 36').waitFor();
  assert.equal(await page.locator('.room-live-preview').count(),0);
  task.preview.text += ' in progress';
  advance();
  await page.evaluate(() => refresh(active,true));
  await btn('Load later entries · 36').waitFor();
  assert.equal(await page.locator('.search-target:focus .body').innerText(),'Earlier decision');
  assert.equal(await page.locator('.room-live-preview').count(),0);
  const y = () => page.locator('.search-target:focus').evaluate(el => el.getBoundingClientRect().top);
  const before = await y();
  add(room,{action:'respond',role:'assistant',model:'fixture',provider:'worker',message:'Another answer'});
  await page.evaluate(() => refresh(active,true));
  await btn('Load later entries · 37').waitFor();
  assert.ok(Math.abs(await y()-before) <= 1);
  assert.equal(await page.locator('.search-target:focus .body').innerText(),'Earlier decision');
  assert.equal(await page.locator('.room-live-preview').count(),0);
  await search('Update 59');
  assert.equal(await page.locator('.room-live-preview .body').innerText(),task.preview.text);
  assert.equal(await page.locator('.search-target').count(),1);
});

test('mobile message search locates archived pre-reset history in a bounded transcript window', async t => {
  const {page,room,add,btn} = await openVroom(t,true);
  await page.setViewportSize({width:320,height:810});
  add(room,{action:'message',message:'Exact earlier context'});
  add(room,{action:'reset'});
  for (let i = 0; i < 80; i++) add(room,{action:'message',message:'Follow-up ' + i});
  add(room,{action:'archive'});
  await btn('Vrooms').tap();
  await page.locator('#refresh').tap();
  const requests = await interceptSearch(page,() => ({hits:[messageHit(room,'Exact ' + 'x'.repeat(220))]}));
  await btn('Search messages').tap();
  const input = page.locator('#message-search');
  await input.fill('🚀'.repeat(101));
  await page.getByText(/Shorten the search/).waitFor();
  await page.waitForTimeout(240);
  assert.equal(requests.length,0);
  await input.fill('exact');
  const result = page.locator('.message-result');
  await result.waitFor();
  assert.deepEqual(requests,[{tool:'vroom.read',product:'dispatch',args:{query:'exact',limit:36}}]);
  assert.equal(await page.locator('#message-search-product option').count(),2);
  assert.equal(await page.locator('.search-hit .copy-reference').count(),0);
  assert.match(await result.textContent(),/Archived/);
  assert.ok(await page.locator('dialog').evaluate(el => el.scrollWidth <= el.clientWidth));
  assert.ok(await page.locator('.message-results').evaluate(el => el.scrollWidth <= el.clientWidth));
  await result.tap();
  await page.locator('.search-target[data-entry-revision="2"]:focus').waitFor();
  assert.equal(await page.locator('.search-target .body').textContent(),'Exact earlier context');
  await page.getByText('Started a new context',{exact:true}).waitFor();
  assert.ok(await page.locator('.room-post').count() <= 50);
  assert.equal(await page.locator('#vroom-message').count(),0);
  await page.getByRole('button',{name:/Load later entries/}).tap();
  await page.getByText('Follow-up 65',{exact:true}).waitFor();
});

test('message search supersedes slow responses, limits results, retries failed scopes and clears on revocation', async t => {
  const {page,products,btn} = await openHandoff(t);
  let release,fail = true;
  const delayed = new Promise(resolve => { release = resolve });
  const requests = await interceptSearch(page,async (product,query) => {
    const room = products.find(p => p.id === product).vrooms[0];
    if (query === 'slow') {
      await delayed;
      return {hits:[messageHit(room,'Superseded message')]};
    }
    if (query === 'latest') return {hits:[messageHit(room,'Latest message')]};
    if (product === 'returns' && fail) return null;
    return {hits:Array.from({length:24},(_,i) => messageHit(room,'Retry message ' + i,2+i))};
  });
  await btn('Search messages').click();
  const input = page.locator('#message-search');
  const started = page.waitForRequest(req => req.method() === 'POST' && req.postDataJSON().args.query === 'slow');
  // A pair of Playwright calls can straddle the 200 ms debounce when the
  // runner is busy. Dispatch rapid edits in one browser task so the first
  // timer cannot fire before the second input event.
  await input.evaluate(field => {
    for (const value of ['to debounce','slow']) {
      field.value = value;
      field.dispatchEvent(new InputEvent('input',{bubbles:true,inputType:'insertText',data:value}));
    }
  });
  await started;
  await input.fill('latest');
  await page.getByText('Latest message').nth(1).waitFor();
  release();
  await page.waitForTimeout(150);
  assert.equal(await page.getByText('Superseded message').count(),0);
  assert.equal(requests.filter(r => r.args.query === 'to debounce').length,0);
  await input.fill('retry');
  await btn('Retry').waitFor();
  assert.equal(await page.locator('.message-result').count(),24);
  assert.doesNotMatch(await page.locator('dialog').textContent(),/Private failure|Latest message/);
  fail = false;
  await btn('Retry').click();
  await page.getByText(/36 messages shown/).waitFor();
  assert.equal(await page.locator('.message-result').count(),36);
  products[1].permissions = ['map.view'];
  await page.evaluate(() => document.dispatchEvent(new Event('visibilitychange')));
  await input.waitFor({state:'detached'});
  assert.equal(await page.getByText(/Retry message/).count(),0);
  products[0].permissions = ['vroom.read'];
  await page.evaluate(() => document.dispatchEvent(new Event('visibilitychange')));
  await btn('Search messages').waitFor({state:'hidden'});
  await page.keyboard.press('Control+k');
  assert.equal(await input.count(),0);
});

test('message search leaves dashboard controls and other dialogs intact, rechecks access on open',async t => {
  const {page,room,product,btn,calls} = await openVroom(t);
  const {tile} = await dashboardPreferences(page);
  await btn('Dashboard').click();
  const command = page.getByLabel('Dashboard command');
  await command.fill('Unsaved edit');
  await command.press('Control+k');
  assert.equal(await page.locator('#message-search').count(),0);
  assert.equal(await command.inputValue(),'Unsaved edit');
  await tile('product:dispatch').press('Enter');
  await btn('Open product').waitFor();
  await page.keyboard.press('Control+k');
  assert.equal(await page.locator('#message-search').count(),0);
  await btn('Close').click();
  await tile('product:dispatch').press('Control+k');
  await interceptSearch(page,() => ({hits:[messageHit(room,'Read this')]}));
  await page.locator('#message-search').fill('read');
  const result = page.locator('.message-result');
  await result.waitFor();
  const before = calls.length;
  product.permissions = ['map.view'];
  await result.click();
  await page.getByText(/This message is no longer available/).waitFor();
  assert.equal(calls.length,before);
  assert.equal(await page.locator('.vroom-workspace,.search-hit,#message-search').count(),0);
});

test('message search stops pending dashboard voice input before opening',async t => {
  const {page,btn} = await openVroom(t);
  // Use a synthetic recognizer. No microphone permissions or audio required.
  await page.evaluate(() => {
    window.voiceEvents = [];
    window.SpeechRecognition = class {
      start() { window.voiceEvents.push('start') }
      abort() { window.voiceEvents.push('abort') }
    };
  });
  const {tile} = await dashboardPreferences(page);
  await btn('Dashboard').click();
  await tile('product:dispatch').waitFor();
  await btn('Voice input').click();
  await btn('Listen once').click();
  await page.locator('#dashboard-host .voice.listening').waitFor();
  await btn('Search messages').click();
  assert.deepEqual(await page.evaluate(() => window.voiceEvents),['start','abort']);
  assert.equal(await page.locator('#dashboard-host .voice.listening').count(),0);
  assert.ok(await page.locator('#message-search').evaluate(el => el === document.activeElement));
});

test('message search retains queued layout edits during a slow dashboard save',async t => {
  const {page,room,btn,add} = await openVroom(t);
  add(room,{action:'message',message:'Preserve the layout'});
  const {tile,state,requests} = await dashboardPreferences(page);
  state.tiles = [{id:'product:dispatch',size:'wide'}];
  let release;
  const gate = new Promise(resolve => { release = resolve });
  t.after(() => release());
  await page.route(origin + '/api',async route => {
    const {tool,args} = route.request().postDataJSON();
    if (tool === 'dashboard.save' && !args.revision) await gate;
    return route.fallback();
  });
  await interceptSearch(page,() => ({hits:[messageHit(room,'Preserve the layout')]}));
  await btn('Dashboard').click();
  await tile('product:dispatch').click();
  await btn('Large').click();
  await btn('Small').click();
  await btn('My Map').click();
  await page.getByText('Wait for your layout to save, then try again.').waitFor();
  await btn('Search messages').click();
  await page.locator('#message-search').fill('layout');
  const result = page.locator('.message-result');
  await result.click();
  await page.getByText(/Wait for your layout to save, then open/).waitFor();
  assert.equal(state.revision,0);
  release();
  await page.locator('#dashboard-host .saved').filter({hasText:/^Saved$/}).waitFor();
  assert.deepEqual(requests.filter(r => r.tool === 'dashboard.save').map(r =>
    r.args.tiles.find(t => t.id === 'product:dispatch').size),['large','small']);
  assert.equal(state.revision,2);
  await result.click();
  await page.locator('.search-target[data-entry-revision="2"]:focus').waitFor();
});

test('message search verifies rooms created since the dashboard opened and rejects unknown sources',async t => {
  const {page,products,btn} = await openHandoff(t);
  const {tile} = await dashboardPreferences(page);
  await btn('Dashboard').click();
  await tile('product:dispatch').waitFor();
  await btn('Search messages').click();
  await page.locator('#message-search-product').selectOption('dispatch');
  const input = page.locator('#message-search');
  const existing = products[0].vrooms[0];
  const fresh = {...existing,id:'ab000000-0000-4000-a000-000000000009',title:'Late arrival'};
  products[0].vrooms.push(fresh);
  await interceptSearch(page,(_,query) => ({hits:query === 'review' ?
    [messageHit(fresh,'Review Late arrival'),messageHit(existing,'Review Carrier cutoff')] :
    [messageHit(products[1].vrooms[0],'Unconfirmed source')]}));
  await input.fill('review');
  const results = page.locator('.message-result');
  await results.nth(1).waitFor();
  assert.ok(await input.evaluate(el => el === document.activeElement));
  assert.equal(await btn('Retry').count(),0);
  await input.fill('unknown');
  await btn('Retry').waitFor();
  assert.doesNotMatch(await page.locator('.message-search').textContent(),/Unconfirmed source/);
  await input.fill('review');
  await results.first().click();
  await page.locator('.search-target[data-entry-revision="2"]:focus').waitFor();
  assert.equal(await page.locator('.search-target .body').textContent(),'Review Late arrival');
});

test('private Vroom links and cross-product handoff recipes contain no session secret', async t => {
  const {page,btn,copied,calls,id,uri,peer,prompt} = await openHandoff(t);
  await btn('Copy Vroom link').click();
  assert.equal(await copied(),uri);
  assert.equal(page.url(),origin + '/');
  for (const revision of [2,3,4]) {
    await btn('Copy entry ' + revision + ' reference').click();
    assert.equal(await copied(),uri + '/entry/' + revision);
  }
  assert.equal(await btn('Copy entry 1 reference').count(),0);
  await btn('Copy Queue reference').click();
  const record = await copied();
  assert.equal(record,uri + '/record/' + 'd'.repeat(64));
  await btn('Build handoff').click();
  assert.equal(await btn('Show earlier messages').count(),0);
  await page.locator('#handoff-stage').selectOption('verify');
  await page.locator('#handoff-template').selectOption('review');
  await page.locator('#handoff-objective').fill('Confirm carrier ownership.');
  await btn('Copy reference').click();
  assert.equal(await copied(),uri + '/summary/4');
  await btn('Add reference').click();
  await btn('Add reference').click();
  await page.getByText('This reference is already included.').waitFor();
  await btn('Remove reference 1').click();
  await page.locator('#handoff-uri').fill(record);
  await btn('Add reference').click();
  await page.locator('#handoff-source').selectOption(peer);
  await page.locator('#handoff-reference').selectOption(peer + '/entry/2');
  await btn('Add reference').click();
  await btn('Preview handoff').click();
  await page.getByText('Who approves the change?').waitFor();
  await page.getByText('Review supplied evidence.').waitFor();
  await page.getByText('Output and exit criteria').click();
  await page.getByText('Flag unmet guardrails.').waitFor();
  assert.equal(await page.locator('#handoff-prompt').inputValue(),prompt);
  const args = {id,revision:4,stage:'verify',template:'review',objective:'Confirm carrier ownership.',
    references:[record,peer + '/entry/2']};
  assert.deepEqual(calls.at(-1),{tool:'vroom.handoff',product:'dispatch',args});
  await btn('Copy prompt').click();
  assert.equal(await copied(),prompt);
  await btn('Copy recipe').click();
  assert.deepEqual(JSON.parse(await copied()),args);
  assert.ok(!(await copied()).includes(secret));
  const download = page.waitForEvent('download');
  await btn('Download recipe').click();
  let body = '';
  for await (const chunk of await (await download).createReadStream()) body += chunk;
  assert.deepEqual(JSON.parse(body),args);
  await btn('Edit handoff').click();
  assert.equal(await page.locator('.handoff-list li').count(),2);
  assert.equal(await page.locator('#handoff-prompt').count(),0);
  await page.locator('#handoff-objective').fill('Denied export');
  await btn('Preview handoff').click();
  await page.getByText(/Could not verify the selected Vroom/).waitFor();
  assert.equal(await btn('Copy prompt').count(),0);
  assert.equal(await btn('Copy recipe').count(),0);
});

test('room map connects visible forks, reuses local filters and opens links by keyboard', async t => {
  const {page,btn,copied,calls,id,uri} = await openHandoff(t,false,true);
  await btn('Vrooms').click();
  await btn('Clear filters').click();
  const before = calls.length;
  await btn('Room map').press('Enter');
  assert.equal(await btn('Room map').getAttribute('aria-pressed'),'true');
  assert.equal(await page.locator('.room-map .room-branch').count(),2);
  assert.equal(await page.locator('.room-map .room-node').count(),3);
  assert.equal(await page.locator('.room-node .room-fork .room-origin').textContent(),'Fork of Original · r52');
  await btn('Copy Carrier cutoff link').press('Space');
  assert.equal(await copied(),uri);
  const query = page.getByRole('searchbox',{name:'Search Vrooms'});
  await query.fill('Carrier');
  assert.equal(await page.locator('.room-node').count(),1);
  assert.equal(await page.locator('.room-fork').count(),0);
  assert.ok(!(await page.locator('.room-map').innerText()).includes('Original'));
  await btn('List').click();
  assert.equal(await page.locator('.room-group .room-link').count(),1);
  await btn('Room map').click();
  assert.equal(calls.length,before);
  await page.locator('.room-map .room-link').press('Enter');
  await page.locator('.vroom-workspace').waitFor();
  assert.deepEqual(calls.at(-1),{tool:'vroom.read',args:{id},product:'dispatch'});
});

test('mobile room map respects archive filters, product grants and limited width', async t => {
  let products;
  const {page} = await openMap(t,{mobile:true,prepare:items => {
    products = items;
    withVroomDirectory(products);
    products[0].vrooms[1].sourceId = products[0].vrooms[0].id;
    products[0].vrooms[1].title = 'Review'.repeat(26);
  }});
  await page.setViewportSize({width:320,height:810});
  await page.locator('#rooms').tap();
  const toggle = page.getByRole('button',{name:'Room map'});
  await toggle.tap();
  assert.equal(await page.locator('.room-node').count(),3);
  assert.ok(await page.locator('#board').evaluate(el => el.scrollWidth <= el.clientWidth));
  await page.getByLabel('Vroom product').selectOption('dispatch');
  assert.equal(await page.locator('.room-node').count(),2);
  await page.getByLabel('Vroom status').selectOption('archived');
  assert.equal(await page.locator('.room-node').count(),1);
  assert.equal(await page.locator('.room-node .room-archived').textContent(),'Archived');
  products[0].permissions = ['map.view'];
  await page.locator('#refresh').tap();
  await page.getByLabel('Vroom product').waitFor({state:'hidden'});
  await toggle.tap();
  assert.deepEqual(await page.locator('.room-node strong').allTextContents(),['Queue delays']);
  assert.equal(await page.locator('.room-branch .new-vroom').count(),0);
});

test('handoff pagination preserves original entry identifiers in forked Vrooms', async t => {
  const {page,btn,copied,source} = await openHandoff(t,false,true);
  await btn('Copy entry 52 reference').click();
  assert.equal(await copied(),source + '/entry/52');
  await btn('Build handoff').click();
  const options = page.locator('#handoff-reference option[value*="/entry/"]');
  assert.equal(await options.count(),50);
  await btn('Show earlier messages').click();
  assert.equal(await options.count(),54);
  assert.equal(await btn('Show earlier messages').count(),0);
  await page.locator('#handoff-reference').selectOption(source + '/entry/2');
  await btn('Add reference').click();
  assert.equal(await page.locator('.handoff-list code').textContent(),source + '/entry/2');
});

test('mobile handoff rejects unsafe inputs and clears the preview after a source loses access', async t => {
  const {page,btn,products,calls,peer} = await openHandoff(t,true);
  await btn('Build handoff').tap();
  await page.locator('#handoff-stage').selectOption('design');
  await page.locator('#handoff-template').selectOption('brief');
  const objective = page.locator('#handoff-objective');
  await objective.fill('é'.repeat(257));
  await btn('Preview handoff').tap();
  await page.getByText(/objective of 1 to 512 bytes/).waitFor();
  await objective.fill('Review the cutoff.');
  await btn('Preview handoff').tap();
  await page.getByText('Add at least one reference.').waitFor();
  const input = page.locator('#handoff-uri');
  await input.fill(origin + '/#' + secret);
  await btn('Add reference').tap();
  await page.getByText(/paste an exact reference/).waitFor();
  assert.equal(calls.filter(c => c.tool === 'vroom.handoff').length,0);
  await input.fill(peer + '/summary/4');
  await btn('Add reference').tap();
  assert.ok(await page.locator('dialog').evaluate(el => el.scrollWidth <= el.clientWidth));
  await btn('Preview handoff').tap();
  await page.locator('#handoff-prompt').waitFor();
  assert.ok(await page.locator('dialog').evaluate(el => el.scrollWidth <= el.clientWidth));
  products[1].permissions = ['map.view','vroom.read'];
  await page.evaluate(() => document.dispatchEvent(new Event('visibilitychange')));
  await page.locator('#handoff-prompt').waitFor({state:'detached'});
  await btn('Build handoff').tap();
  assert.equal(await page.locator('#handoff-source option').count(),1);
  assert.equal(await objective.inputValue(),'');
  // Hold the replacement room read. A modal makes background buttons
  // inaccessible, so a role-based wait for the button alone can pass
  // before the new map response has even arrived.
  let release;
  const held = new Promise(resolve => { release=resolve });
  await page.route(origin + '/api',async route => {
    if (route.request().postDataJSON().tool === 'vroom.read') await held;
    return route.fallback();
  });
  const reading = page.waitForRequest(req=>req.method()==='POST' && req.postDataJSON().tool==='vroom.read');
  products[0].permissions = ['map.view','vroom.read'];
  try {
    await page.evaluate(() => document.dispatchEvent(new Event('visibilitychange')));
    await reading;
    assert.equal(await page.locator('.handoff,.vroom-workspace').count(),0);
    assert.equal(await page.locator('dialog[open]').count(),0);
    assert.doesNotMatch(await page.locator('body').textContent(),/Confirm the cutoff/);
  } finally { release() }
  await page.locator('.vroom-workspace').waitFor();
  assert.equal(await page.locator('.handoff').count(),0);
  assert.equal(await btn('Build handoff').count(),0);
});

const lifecycleStages = ['plan','design','build','verify','release','operate','respond','retire'];

async function openFileRoom(t,mobile = false,providers = []) {
  const setup = await openVroom(t,mobile,providers);
  const {room,product,page,btn,add} = setup;
  const files = new Map(), requests = [];
  product.permissions.push('vroom.handoff');
  const commit = ({action,path,content,destination,requestId,hash,comments,edits}) => {
    if (action === 'comment_file') {
      const document = {path,hash,revision:room.revision,comments:comments.map(c =>
        Object.keys(c).length===1 && typeof c.text==='string'
          ? {text:c.text,quote:'',deleted:true}
          : {...c,quote:files.get(path).content.slice(c.start,c.end)})};
      return add(room,{action:'message',requestId,document,message:'<document-comments />'});
    }
    add(room,{action,path,destination,requestId});
    if (action === 'edit_file') {
      content = edits.reduce((text,edit)=>text.replace(edit.old,()=>edit.new),files.get(path).content);
    }
    if (action === 'put_file' || action === 'edit_file') {
      const digest = 'sha256:'+createHash('sha256').update(content).digest('hex');
      files.set(path,{path,content,bytes:Buffer.byteLength(content),digest,revision:room.revision});
    } else if (action === 'move_file') {
      files.set(destination,{...files.get(path),path:destination,revision:room.revision});
      files.delete(path);
    } else files.delete(path);
  };
  await page.route(origin + '/api',async route => {
    const request = route.request().postDataJSON(), {tool,args} = request;
    if (!((tool === 'vroom.read' && (args.files || args.path)) ||
        (tool === 'vroom.write' && args.action?.endsWith('_file')))) return route.fallback();
    requests.push(request);
    const deny = () => route.fulfill({status:403,json:{error:'Private failure detail'}});
    if (request.product !== room.product || args.id !== room.id || !product.permissions.includes(tool)) return deny();
    const {id,revision,archived} = room;
    const snapshot = {id,revision,archived,product:room.product};
    if (args.files) return route.fulfill({json:{...snapshot,directories:lifecycleStages,
      files:[...files.values()].map(({content,...meta}) => meta)}});
    if (args.revision !== room.revision) return deny();
    if (tool === 'vroom.read') {
      const file = files.get(args.path);
      if (!file) return deny();
      return route.fulfill({json:{...file,...snapshot}});
    }
    if (room.archived || !args.requestId) return deny();
    if (['comment_file','edit_file'].includes(args.action) && args.hash !== files.get(args.path)?.digest) return deny();
    commit(args);
    if (args.content === 'Lost response' || args.comments?.[0].text === 'Lost response') return route.abort();
    return route.fulfill({json:{id,product:room.product,revision:room.revision,
      requestId:args.requestId,action:args.action}});
  });
  await page.evaluate(() => Object.defineProperty(navigator,'clipboard',{
    value:{writeText:async value => { window.copied = value }},
  }));
  await page.locator('#refresh').click();
  await btn('Build handoff').waitFor();
  if (mobile) await page.setViewportSize({width:320,height:810});
  return {...setup,commit,files,requests};
}

registerFileTransfers(openFileRoom,origin);

test('lifecycle files create, edit, move and confirm removal without rendering markup',async t => {
  const {room,page,files,requests} = await openFileRoom(t);
  const el = name => page.locator('#lifecycle-' + name);
  await page.locator('#vroom-message').fill('Draft conversation');
  assert.deepEqual(requests,[]);
  await el('files').click();
  await el('new').waitFor();
  assert.equal(await page.locator('.lifecycle-stage').count(),8);
  assert.equal(await page.locator('.file-empty small').textContent(),'Suggested file');
  assert.equal(await page.locator('.file-empty code').textContent(),'plan/outcome.md');
  assert.deepEqual(requests,[{tool:'vroom.read',args:{id:room.id,files:true},product:'dispatch'}]);
  await el('new').click();
  assert.equal(await el('path').inputValue(),'plan/outcome.md');
  const body = 'Improve dispatch by 12%\n<img src=x onerror=alert(1)>\n';
  await el('content').fill(body);
  await el('save').click();
  await el('copy').waitFor();
  assert.deepEqual(requests.at(-1),{tool:'vroom.read',product:'dispatch',args:{id:room.id,path:'plan/outcome.md',revision:2}});
  assert.equal(files.get('plan/outcome.md').content,body);
  assert.equal(await page.locator('.lifecycle img').count(),0);
  assert.equal(await el('content').inputValue(),body);
  await el('copy').click();
  const uri = 'vroom://dispatch/' + room.id + '/file/2/plan/outcome.md';
  assert.equal(await page.evaluate(() => window.copied),uri);
  await el('handoff').click();
  assert.equal(await page.locator('.handoff-list code').textContent(),uri);
  await page.locator('#dismiss').click();
  await el('content').fill('Revised target');
  assert.equal(await el('remove').isDisabled(),true);
  assert.equal(await el('copy').isDisabled(),true);
  assert.equal(await el('handoff').isDisabled(),true);
  await page.getByText('Save to share this draft.').waitFor();
  await el('content').fill(body);
  assert.equal(await el('copy').isEnabled(),true);
  assert.equal(await el('handoff').isEnabled(),true);
  await el('content').fill('Revised target');
  await el('save').click();
  await page.getByText('Revision 3',{exact:true}).waitFor();
  await el('copy').waitFor();
  assert.equal(await el('copy').isEnabled(),true);
  assert.equal(await el('handoff').isEnabled(),true);
  await el('move').click();
  await el('destination').fill('design/architecture.md');
  await el('confirm-move').click();
  await page.locator('.lifecycle-file[data-path="design/architecture.md"]').waitFor();
  assert.equal(await el('content').inputValue(),'Revised target');
  assert.equal(await el('stage-design').getAttribute('aria-pressed'),'true');
  assert.equal(files.has('plan/outcome.md'),false);
  await el('remove').click();
  await page.locator('#dismiss').click();
  assert.equal(files.size,1);
  await el('remove').click();
  await el('confirm-remove').click();
  await page.getByText('File removed.',{exact:true}).waitFor();
  assert.equal(files.size,0);
  await el('back').click();
  assert.equal(await page.locator('#vroom-message').inputValue(),'Draft conversation');
  assert.match(await page.locator('.vroom-log').textContent(),/Moved a file.*plan\/outcome.md → design\/architecture.md/);
  assert.ok(!JSON.stringify(requests).includes(secret));
});

test('lifecycle files preserve drafts on stale saves and reconcile a lost commit receipt',async t => {
  const {room,page,files,requests,commit} = await openFileRoom(t);
  const el = name => page.locator('#lifecycle-' + name);
  await el('files').click();
  await el('new').click();
  await el('content').fill('Baseline');
  await el('save').click();
  await el('copy').waitFor();
  await el('content').fill('My proposal');
  await el('stage-operate').click();
  await el('stage-plan').click();
  assert.equal(await el('content').inputValue(),'My proposal');
  commit({action:'put_file',path:'plan/outcome.md',content:'Concurrent edit'});
  await el('save').click();
  await page.getByText('The Vroom changed. Your draft is preserved.').waitFor();
  assert.equal(await el('content').inputValue(),'My proposal');
  assert.equal(await el('save').isDisabled(),true);
  assert.equal(files.get('plan/outcome.md').content,'Concurrent edit');
  await page.locator('.file-review summary').click();
  await page.getByText('Concurrent edit').waitFor();
  await page.getByRole('button',{name:'Keep my draft'}).click();
  await el('content').fill('Lost response');
  await el('save').click();
  await page.getByText('File saved.',{exact:true}).waitFor();
  assert.equal(await el('content').inputValue(),'Lost response');
  assert.equal(await el('save').isDisabled(),true);
  assert.equal(room.revision,4);
  const writes = requests.filter(r => r.tool === 'vroom.write');
  assert.deepEqual(writes.map(r => r.args.revision),[1,2,3]);
  assert.equal(new Set(writes.map(r => r.args.requestId)).size,3);
  assert.doesNotMatch(await page.locator('.lifecycle').textContent(),/Private failure detail/);
});

test('lifecycle files keep the active draft selection and scroll when a teammate posts',async t => {
  const {room,page,add,commit} = await openFileRoom(t,true);
  const el = name => page.locator('#lifecycle-' + name);
  commit({action:'put_file',path:'plan/outcome.md',content:'Published'});
  await page.locator('#refresh').tap();
  await el('files').tap();
  const body = 'My next update\n'.repeat(90);
  await el('content').fill(body);
  const before = await el('content').evaluate(field => {
    field.setSelectionRange(210,216,'backward');
    field.scrollTop = 180;
    document.querySelector('#board').scrollTop = 100;
    return [field.scrollTop,document.querySelector('#board').scrollTop];
  });
  assert.ok(before[0] > 0 && before[1] > 0);
  add(room,{action:'message',message:'Another message'});
  await page.evaluate(() => document.dispatchEvent(new Event('visibilitychange')));
  await page.getByText('The Vroom changed. Your draft is preserved.').waitFor();
  const cursor = await el('content').evaluate(field => [
    document.activeElement === field,field.selectionStart,field.selectionEnd,
    field.selectionDirection,field.scrollTop,document.querySelector('#board').scrollTop]);
  assert.deepEqual(cursor,[true,210,216,'backward',...before]);
  assert.equal(await el('content').inputValue(),body);
  assert.equal(await el('save').isDisabled(),true);
  assert.equal(await el('copy').isDisabled(),true);
  await el('stage-build').tap();
  await el('new').tap();
  await el('path').fill('build/components.md');
  await el('path').evaluate(field => field.setSelectionRange(6,16));
  add(room,{action:'message',message:'A follow-up'});
  await page.evaluate(() => document.dispatchEvent(new Event('visibilitychange')));
  await page.getByText('The Vroom changed. Your draft is preserved.').waitFor();
  assert.deepEqual(await el('path').evaluate(field => [document.activeElement === field,
    field.selectionStart,field.selectionEnd,field.value]),[true,6,16,'build/components.md']);
});

test('mobile lifecycle files validate paths and content, respect archives and clear revoked data',async t => {
  const {room,product,page,requests,add} = await openFileRoom(t,true);
  const el = name => page.locator('#lifecycle-' + name);
  await el('files').tap();
  await el('stage-retire').tap();
  await el('new').tap();
  assert.equal(await el('path').inputValue(),'retire/deprecation.md');
  await el('content').fill('Draft');
  for (const path of ['plan/../test.md','plan/con.md','plan/Name.md','other/a.md','retire/a.exe','retire/'+'a'.repeat(56)+'.md']) {
    await el('path').fill(path);
    await el('save').tap();
    assert.match(await page.locator('.file-notice').textContent(),/stage\/name/);
  }
  await el('path').fill('retire/archive.json');
  for (const [value,expected] of [['   ',/Enter file content/],['é'.repeat(2049),/UTF-8/],[secret,/session links/],['{',/valid JSON/]]) {
    await el('content').fill(value);
    await el('save').tap();
    assert.match(await page.locator('.file-notice').textContent(),expected);
  }
  assert.equal(requests.filter(r => r.tool === 'vroom.write').length,0);
  const content = JSON.stringify({archive:'data'.repeat(70)});
  await el('content').fill(content);
  await el('save').tap();
  await el('copy').waitFor();
  assert.ok(await page.locator('#board').evaluate(el => el.scrollWidth <= el.clientWidth));
  add(room,{action:'archive'});
  await page.locator('#refresh').tap();
  await page.locator('#lifecycle-content[readonly]').waitFor();
  assert.equal(await el('content').inputValue(),content);
  assert.equal(await page.locator('#lifecycle-new,#lifecycle-save,#lifecycle-remove,#lifecycle-move').count(),0);
  await el('copy').tap();
  assert.match(await page.evaluate(() => window.copied),/\/file\/3\/retire\/archive.json$/);
  product.permissions = ['map.view'];
  await page.evaluate(() => document.dispatchEvent(new Event('visibilitychange')));
  await el('content').waitFor({state:'detached'});
  assert.equal(await el('files').count(),0);
  assert.doesNotMatch(await page.locator('body').textContent(),/archive\.json/);
});

test('lifecycle files in a handoff use the selected source snapshot and accept historical file URIs',async t => {
  const {page,products,btn,peer,calls} = await openHandoff(t);
  const other = products[1].vrooms[0];
  const path = 'respond/incident.md';
  await page.route(origin + '/api',async route => {
    const {tool,args,product} = route.request().postDataJSON();
    if (tool !== 'vroom.read' || !args.files) return route.fallback();
    assert.equal(product,'returns');
    assert.deepEqual(args,{id:other.id,files:true});
    return route.fulfill({json:{...other,directories:lifecycleStages,
      files:[{path,bytes:200,digest:digest('f'),revision:2}]}});
  });
  await btn('Build handoff').click();
  await page.locator('#handoff-stage').selectOption('retire');
  await page.locator('#handoff-template').selectOption('review');
  await page.locator('#handoff-objective').fill('Confirm retention requirements');
  await page.locator('#handoff-source').selectOption(peer);
  await page.locator('#handoff-files').click();
  const latest = peer + '/file/4/' + path, historical = peer + '/file/2/' + path;
  await page.locator('#handoff-reference option[value="' + latest + '"]').waitFor({state:'attached'});
  assert.equal(await page.locator('#handoff-reference').inputValue(),latest);
  await btn('Add reference').click();
  for (const invalid of ['5/' + path,'01/' + path,'1/plan/../bad.md']) {
    await page.locator('#handoff-uri').fill(peer + '/file/' + invalid);
    await btn('Add reference').click();
    await page.getByText(/Use an exact file reference/).waitFor();
  }
  await page.locator('#handoff-uri').fill(historical);
  await btn('Add reference').click();
  await btn('Preview handoff').click();
  await page.locator('#handoff-prompt').waitFor();
  assert.deepEqual(calls.at(-1).args.references,[latest,historical]);
});

async function openMarkdown(t,content,mobile = false) {
  const setup = await openFileRoom(t,mobile);
  const {page,commit} = setup;
  const path = 'plan/outcome.md';
  commit({action:'put_file',path,content});
  await page.locator('#refresh').click();
  const el = name => page.locator('#lifecycle-' + name);
  await el('files').click();
  await el('comment').waitFor();
  const select = (start,end) => el('content').evaluate((field,[start,end]) => {
    field.focus();
    field.setSelectionRange(start,end);
  },[start,end]);
  const comment = async (start,end,text) => {
    await select(start,end);
    await el('comment').click();
    await el('comment-text').fill(text);
    await el('comment-add').click();
  };
  const enter = async () => {
    await setup.btn('Vrooms').click();
    await page.locator('[data-room="' + setup.room.id + '"]').click();
    await el('files').click();
    await el('comment').waitFor();
  };
  const reopen = async key => { await setup.open(key); await enter() };
  return {...setup,path,el,select,comment,enter,reopen};
}

// Reopen the original authenticated URL in the same tab. The process key is
// stripped from the address bar at startup, so a bare reload cannot sign in.
async function storedReview(page,previous) {
  await page.waitForFunction(old=>sessionStorage.length === 1 &&
    sessionStorage.getItem(sessionStorage.key(0)) !== old,previous);
  const [[key,value]] = await page.evaluate(()=>Object.entries(sessionStorage));
  assert.ok(key && value);
  assert.equal(await page.evaluate(()=>localStorage.length),0);
  return [key,value];
}

async function noStoredReviews(page) {
  await page.waitForFunction(()=>sessionStorage.length === 0);
  assert.equal(await page.evaluate(()=>localStorage.length),0);
}

test('Markdown review recovery encrypts only added comments and clears them on explicit discard',async t => {
  const source = 'Review fuel allowances';
  const {page,product,path,room,files,el,select,comment,btn,enter,reopen,requests} = await openMarkdown(t,source,true);
  await select(7,11);
  await el('replace').tap();
  await el('replacement').fill('Unapplied replacement');
  await noStoredReviews(page);
  await reopen();
  assert.equal(await el('replacement').count(),0);
  assert.equal(await el('content').inputValue(),source);
  const note = 'Who approved this forecast? 🚚';
  await comment(7,22,note);
  const [key,value] = await storedReview(page);
  const decoded = Buffer.from(value,'base64');
  assert.ok(decoded.length > Buffer.byteLength(note));
  const exposed = [key,value,decoded.toString()].join('\n');
  for(const token of [secret,product.id,product.user,room.id,path,files.get(path).digest,'fuel allowances',source,note]) {
    assert.ok(!exposed.includes(token));
  }
  await select(12,22);
  await el('comment').tap();
  await el('comment-text').fill('Never added');
  await page.reload();
  await page.locator('#notice').filter({hasText:/private link/i}).waitFor();
  assert.equal(await page.locator('.product-node,.vroom-workspace,.review-list').count(),0);
  await page.evaluate(key=>{location.hash = key},secret);
  await page.locator(dispatch).waitFor();
  assert.equal(page.url(),origin+'/');
  await enter();
  assert.deepEqual(await page.locator('.review-list .body').allTextContents(),[note]);
  assert.equal(await page.locator('.review-list .review-quote').textContent(),'fuel allowances');
  assert.equal(await el('comment-text').count(),0);
  assert.equal(await el('comment-send').isEnabled(),true);
  await btn('Clear comments').tap();
  await noStoredReviews(page);
  await reopen();
  assert.equal(await el('comment-send').count(),0);
  assert.equal(requests.filter(r=>r.tool==='vroom.write').length,0);
});

test('Markdown review recovery isolates actor, product, room, path and local key and ignores corrupted ciphertext',async t => {
  const {page,room,rooms,product,path,files,el,reopen,comment,requests} = await openMarkdown(t,'Queue alerts');
  const note = 'Check alert thresholds';
  await comment(0,5,note);
  const [key,value] = await storedReview(page);
  const bytes = Buffer.from(value,'base64');
  bytes[Math.floor(bytes.length/2)] ^= 1;
  const original = {product:product.id,user:product.user,id:room.id,path};
  const file = files.get(path);
  // Present the same stored bytes, file version and source text every time.
  // Change only one component of the authorization scope in each case.
  for(const change of [{user:digest('e')},{product:'routing'},{id:randomUUID()},{path:'plan/target.md'},
    {secret:'2'.repeat(64)},{value:bytes.toString('base64')}]) {
    await page.evaluate(([k,v])=>{
      sessionStorage.clear();
      sessionStorage.setItem(k,v);
    },[key,change.value || value]);
    const scope = {...original,...change};
    product.user = scope.user;
    rooms.delete(room.id);
    product.id = room.product = scope.product;
    room.id = scope.id;
    rooms.set(room.id,room);
    files.clear();
    files.set(scope.path,{...file,path:scope.path});
    Object.assign(product.vrooms[0],{product:room.product,id:room.id});
    await reopen(change.secret);
    assert.equal(await page.locator('.file-comments').count(),1);
    assert.equal(await el('comment-send').count(),0);
    assert.ok(!await page.locator('body').evaluate((body,text)=>body.textContent.includes(text),note));
    assert.equal(await el('comment').isEnabled(),true);
  }
  await comment(6,12,'Fresh review');
  await page.getByText('Fresh review',{exact:true}).waitFor();
  assert.equal(requests.filter(r=>r.tool==='vroom.write').length,0);
});

test('Markdown review recovery requires consent for a newer revision and blocks changed text',async t => {
  const {page,room,el,comment,add,path,commit,reopen,btn,requests} = await openMarkdown(t,'Fund the fleet');
  await comment(9,14,'Which vehicles?');
  const [,value] = await storedReview(page);
  add(room,{action:'message',message:'Budget update'});
  await reopen();
  assert.ok(await el('comment-send').isDisabled());
  await btn('Use revision 3').click();
  assert.ok(await el('comment-send').isEnabled());
  await storedReview(page,value);
  await reopen();
  assert.ok(await el('comment-send').isEnabled());
  commit({action:'put_file',path,content:'Fund the fleet and depot'});
  await reopen();
  await page.getByText(/The saved text changed/).waitFor();
  assert.equal(await page.locator('.review-list .review-quote').textContent(),'fleet');
  assert.ok(await el('comment-send').isDisabled());
  assert.equal(await btn('Use revision 4').count(),0);
  assert.equal(requests.filter(r=>r.tool==='vroom.write').length,0);
});

test('Markdown review recovery ignores out-of-order encryption after a newer edit or clear',async t => {
  const {page,el,comment,reopen,btn,requests} = await openMarkdown(t,'Truck 4\nRoute B');
  // Hold one real encrypted result at a time. A later edit can finish first.
  const hold = () => page.evaluate(()=>{
    const encrypt = SubtleCrypto.prototype.encrypt;
    const gate = new Promise(resolve=>{window.releaseReview = resolve});
    window.reviewHeld = false;
    SubtleCrypto.prototype.encrypt = async function(...args) {
      SubtleCrypto.prototype.encrypt = encrypt;
      const result = await encrypt.apply(this,args);
      window.reviewHeld = true;
      await gate;
      return result;
    };
  });
  const release = () => page.evaluate(()=>{
    window.releaseReview();
    return new Promise(resolve=>requestAnimationFrame(()=>resolve()));
  });
  await hold();
  await comment(0,7,'First note');
  await page.waitForFunction(()=>window.reviewHeld);
  await comment(8,15,'Second note');
  const latest = await storedReview(page);
  await release();
  assert.deepEqual(await storedReview(page),latest);
  await reopen();
  assert.deepEqual(await page.locator('.review-list .body').allTextContents(),['First note','Second note']);
  await hold();
  await btn('Remove comment 1').click();
  await page.waitForFunction(()=>window.reviewHeld);
  await btn('Clear comments').click();
  await noStoredReviews(page);
  await release();
  await noStoredReviews(page);
  await reopen();
  assert.equal(await el('comment-send').count(),0);
  assert.equal(requests.filter(r=>r.tool==='vroom.write').length,0);
});

test('Markdown review recovery reports unavailable storage and keeps the draft usable in memory',async t => {
  const {page,room,el,comment,requests} = await openMarkdown(t,'Queue alerts');
  await page.evaluate(()=>{
    const put = Storage.prototype.setItem;
    Storage.prototype.setItem = function(key,value) {
      if(this === sessionStorage) throw new DOMException('Private quota detail','QuotaExceededError');
      return put.call(this,key,value);
    };
  });
  await comment(0,5,'Escalate late arrivals');
  await page.getByText(/Recovery unavailable/).first().waitFor();
  await noStoredReviews(page);
  await el('stage-design').click();
  await el('stage-plan').click();
  await page.getByText('Escalate late arrivals',{exact:true}).waitFor();
  assert.doesNotMatch(await page.locator('body').textContent(),/Private quota detail/);
  await el('comment-send').click();
  await page.getByText('Comments sent to the conversation.').waitFor();
  assert.equal(requests.filter(r=>r.tool==='vroom.write').length,1);
  assert.equal(room.entries.at(-1).document.comments[0].text,'Escalate late arrivals');
});

async function unconfirmedReview(t) {
  const fixture = await openMarkdown(t,'Truck 4\nRoute B');
  const {page,room,el,comment,path,files} = fixture;
  await comment(0,7,'Who owns the truck?');
  const [,first] = await storedReview(page);
  await comment(8,15,'Which stops are open?');
  const [,second] = await storedReview(page,first);
  const dropped = [];
  const drop = route => {
    const request = route.request().postDataJSON();
    if(request.args?.action !== 'comment_file') return route.fallback();
    dropped.push(request);
    return route.abort();
  };
  await page.route(origin+'/api',drop);
  await el('comment-send').click();
  const retry = el('comment-send').filter({hasText:/^Retry send$/});
  await retry.waitFor();
  await page.unroute(origin+'/api',drop);
  assert.equal(dropped.length,1);
  const [request] = dropped, {requestId} = request.args;
  assert.match(requestId,/^[0-9a-f-]{36}$/);
  assert.deepEqual(request,{tool:'vroom.write',product:room.product,args:{
    action:'comment_file',requestId,revision:2,id:room.id,path,hash:files.get(path).digest,
    comments:[{start:0,end:7,text:'Who owns the truck?'},{start:8,end:15,text:'Which stops are open?'}],
  }});
  const stored = await storedReview(page,second);
  assert.ok(!stored.join('').includes(requestId));
  return {...fixture,retry,request};
}

test('Markdown review recovery retries the exact unconfirmed send across a missing entry and accepts its receipt',async t => {
  const {page,room,commit,reopen,retry,request,requests,el} = await unconfirmedReview(t);
  // The missing slot might still contain our commit. A replay must use the
  // original envelope even though the server reports a newer revision.
  commit(request.args);
  const accepted = room.entries.pop();
  await reopen();
  await retry.waitFor();
  assert.ok(await retry.isEnabled());
  assert.equal(await page.locator('.review-list li').count(),2);
  assert.ok(await el('comment').isDisabled());
  assert.ok(await page.getByRole('button',{name:'Remove comment 1'}).isDisabled());
  assert.equal(await page.getByRole('button',{name:'Use revision 3'}).count(),0);
  const replay = [];
  await page.route(origin+'/api',route=>{
    const next = route.request().postDataJSON();
    if(next.args?.action !== 'comment_file') return route.fallback();
    replay.push(next);
    return route.fulfill({json:{id:room.id,product:room.product,revision:accepted.revision,
      requestId:accepted.requestId,action:'comment_file'}});
  });
  await retry.click();
  await page.getByText('Comments sent to the conversation.').waitFor();
  assert.deepEqual(replay,[request]);
  assert.equal(requests.filter(r=>r.tool==='vroom.write').length,0);
  await noStoredReviews(page);
  room.entries.push(accepted);
  await reopen();
  assert.equal(await el('comment-send').count(),0);
  assert.equal(room.entries.filter(e=>e.requestId===accepted.requestId).length,1);
});

test('Markdown review recovery reconciles a late matching commit without another write',async t => {
  const {page,request,commit,reopen,requests,retry,el} = await unconfirmedReview(t);
  await reopen();
  await retry.waitFor();
  commit(request.args);
  await page.locator('#refresh').click();
  await noStoredReviews(page);
  await el('comment').waitFor();
  assert.equal(await el('comment-send').count(),0);
  assert.equal(await page.locator('.review-list').count(),0);
  await el('back').click();
  assert.deepEqual(await page.locator('.document-comments .body').allTextContents(),
    request.args.comments.map(c=>c.text));
  assert.equal(requests.filter(r=>r.tool==='vroom.write').length,0);
});

test('Markdown review recovery can discard an unconfirmed send without replaying it',async t => {
  const {page,btn,el,reopen,retry,requests} = await unconfirmedReview(t);
  await reopen();
  await retry.waitFor();
  await btn('Clear comments').click();
  await noStoredReviews(page);
  await reopen();
  assert.equal(await el('comment-send').count(),0);
  assert.ok(await el('comment').isEnabled());
  assert.equal(requests.filter(r=>r.tool==='vroom.write').length,0);
});

test('Markdown review recovery permits revision consent after a definitive conflict',async t => {
  const {page,el,room,add,btn,comment,requests,reopen} = await openMarkdown(t,'Queue alerts');
  await comment(0,5,'Escalate?');
  await storedReview(page);
  let refused;
  const conflict = route => {
    const request = route.request().postDataJSON();
    if(request.args?.action !== 'comment_file') return route.fallback();
    refused = request.args;
    add(room,{action:'message',requestId:randomUUID(),message:'Another reviewer posted'});
    return route.fulfill({status:403,json:{error:'Revision conflict'}});
  };
  await page.route(origin+'/api',conflict);
  await el('comment-send').click();
  const consent = btn('Use revision 3');
  await consent.waitFor();
  await page.unroute(origin+'/api',conflict);
  await reopen();
  assert.equal(await el('comment-send').textContent(),'Send comments');
  assert.ok(await el('comment-send').isDisabled());
  await consent.click();
  await el('comment-send').click();
  await page.getByText('Comments sent to the conversation.').waitFor();
  const writes = requests.filter(r=>r.tool==='vroom.write');
  assert.equal(writes.length,1);
  assert.equal(writes[0].args.revision,3);
  assert.notEqual(writes[0].args.requestId,refused.requestId);
  assert.deepEqual(writes[0].args.comments,refused.comments);
  await noStoredReviews(page);
});

test('Markdown comments send only source ranges, reconcile a lost reply and render the server quotes',async t => {
  const source = '# Goal\r\n🚚\r\n<img src=x>\rReview 🚚';
  const {page,path,room,files,el,comment,requests} = await openMarkdown(t,source);
  const hash = files.get(path).digest;
  const normalized = await el('content').inputValue();
  const start = normalized.indexOf('🚚'), end = normalized.indexOf('>') + 1;
  const selected = source.slice(source.indexOf('🚚'),source.indexOf('>')+1);
  await comment(start,end,'Lost response');
  await el('stage-design').click();
  await el('stage-plan').click();
  assert.equal(await page.locator('.review-list .review-quote').textContent(),selected);
  const note = 'Review <svg onload=alert(1)> & "status"';
  await comment(normalized.lastIndexOf('🚚'),normalized.length,note);
  assert.equal(await page.locator('.review-list li').count(),2);
  await storedReview(page);
  assert.equal(requests.filter(r=>r.tool==='vroom.write').length,0);
  assert.match(await page.locator('.file-comments .room-disclosure').textContent(),/searchable.*Agents/);
  await el('comment-send').click();
  await page.getByText('Comments sent to the conversation.').waitFor();
  assert.equal(await el('comment-send').count(),0);
  await noStoredReviews(page);
  const writes = requests.filter(r=>r.tool==='vroom.write').map(r=>r.args);
  assert.equal(writes.length,1);
  assert.deepEqual(writes[0],{id:room.id,path,hash,revision:2,requestId:writes[0].requestId,
    action:'comment_file',comments:[
      {start:source.indexOf('🚚'),end:source.indexOf('>')+1,text:'Lost response'},
      {start:source.lastIndexOf('🚚'),end:source.length,text:note},
    ]});
  assert.equal(files.get(path).content,source);
  await el('back').click();
  const post = page.locator('.room-post .document-comments');
  await post.waitFor();
  assert.deepEqual(await post.locator('blockquote').allTextContents(),[selected,'🚚']);
  assert.deepEqual(await post.locator('.body').allTextContents(),['Lost response',note]);
  assert.equal(await post.locator('img,svg').count(),0);
  assert.doesNotMatch(await post.textContent(),/document-comments/);
});

test('Markdown review anchors stay bound to a saved version through concurrent edits and revocation',async t => {
  const {page,room,product,el,comment,commit,add,path,requests} = await openMarkdown(t,'Review costs');
  await comment(7,12,'Is this funded?');
  await el('content').fill('Unsaved change');
  for (const control of ['comment','replace','comment-send']) assert.ok(await el(control).isDisabled());
  await page.getByRole('button',{name:'Discard draft'}).click();
  add(room,{action:'message',message:'Next steps'});
  const refresh = () => page.evaluate(() => document.dispatchEvent(new Event('visibilitychange')));
  await refresh();
  const consent = page.getByRole('button',{name:'Use revision 3'});
  await consent.waitFor();
  assert.ok(await el('comment-send').isDisabled());
  await consent.click();
  assert.ok(await el('comment-send').isEnabled());
  commit({action:'put_file',path,content:'New questions about costs'});
  await refresh();
  await page.getByText(/The saved text changed/).waitFor();
  assert.ok(await el('comment-send').isDisabled());
  assert.equal(await consent.count(),0);
  assert.equal(await page.locator('.review-list .review-quote').textContent(),'costs');
  await page.getByRole('button',{name:'Clear comments'}).click();
  await comment(0,3,'Another draft');
  await storedReview(page);
  const stale = await el('comment-send').elementHandle();
  product.permissions = product.permissions.filter(p=>p!=='vroom.write');
  await refresh();
  await page.locator('#lifecycle-content').waitFor({state:'detached'});
  await noStoredReviews(page);
  await stale.evaluate(button=>button.click());
  assert.equal(requests.filter(r=>r.tool==='vroom.write').length,0);
  assert.doesNotMatch(await page.locator('body').textContent(),/Another draft/);
  await el('files').click();
  await page.locator('#lifecycle-content[readonly]').waitFor();
  assert.equal(await page.locator('.file-comments').count(),0);
});

// Supply tracking metadata only for these saves. The fixtures above also
// exercise older file history with no change records.
function changePassage({commit,files,room,path},action,...changes) {
  const before = files.get(path);
  let content = before.content;
  const edits = [], steps = [];
  for(const [from,to,inserted] of changes) {
    const old = content.slice(from,to);
    if(action==='edit_file') {
      assert.ok(old && content.indexOf(old)===from && content.lastIndexOf(old)===from);
      edits.push({old,new:inserted});
    }
    steps.push([from,to,inserted.length]);
    content = content.slice(0,from) + inserted + content.slice(to);
  }
  if(action === 'edit_file') {
    commit({action,path,hash:before.digest,edits});
  } else {
    assert.equal(action,'put_file');
    assert.equal(steps.length,1);
    commit({action,path,content});
  }
  const after = files.get(path), entry = room.entries.at(-1);
  assert.equal(after.content,content);
  entry.anchorChange = {before:before.revision,fromHash:before.digest,toHash:after.digest,
    units:before.content.length,afterUnits:content.length,steps};
  if(action === 'edit_file') Object.assign(entry,{hash:before.digest,editDigest:after.digest});
  return entry;
}

async function blockedPassages({page,el}) {
  assert.ok(await el('comment-send').isDisabled());
  assert.equal(await page.locator('#lifecycle-comment-reanchor:enabled').count(),0);
  assert.equal(await page.locator('.file-comments button:enabled').filter({hasText:/^Use revision /}).count(),0);
}

test('Markdown passage tracking previews UTF-16 ranges across revisions before explicit mobile consent',async t=>{
  const source = 'Cutoff\r\nRoute 🚚 north by Friday.\r\nOwner Zoë';
  const f = await openMarkdown(t,source,true);
  const {page,room,comment,el,files,path,add,reopen,requests} = f;
  const displayed = await el('content').inputValue();
  await comment(displayed.indexOf('Route'),displayed.indexOf('.')+1,'Check the route');
  const [,first] = await storedReview(page);
  await comment(displayed.indexOf('Zoë'),displayed.length,'Confirm the owner');
  const [,original] = await storedReview(page,first);
  changePassage(f,'put_file',[0,0,'Dispatch 📦\r\n']);
  add(room,{action:'message',message:'Owner confirmed'});
  const north = files.get(path).content.indexOf('north');
  changePassage(f,'edit_file',[north,north+5,'west 🧭']);
  add(room,{action:'message',message:'Updated the itinerary'});
  // The saved review already identifies the original file. Only the
  // consecutive later entries through the most recent file save are needed.
  room.entries = room.entries.filter(e=>e.revision>2);
  await reopen();
  const updated = 'Route 🚚 west 🧭 by Friday.';
  const accept = el('comment-reanchor');
  await accept.waitFor();
  assert.equal(await accept.innerText(),'Use updated passages');
  assert.ok(await el('comment-send').isDisabled());
  assert.deepEqual(await page.locator('.review-list .review-quote').allTextContents(),[updated,'Zoë']);
  await page.getByRole('button',{name:/Show passage/}).first().tap();
  const selection = await el('content').evaluate(field=>[field.selectionStart,field.selectionEnd]);
  const start = (await el('content').inputValue()).indexOf(updated);
  assert.deepEqual(selection,[start,start+updated.length]);
  assert.ok(await el('comment-send').isDisabled());
  assert.ok(await page.locator('#board').evaluate(board=>board.scrollWidth<=board.clientWidth));
  await accept.tap();
  await storedReview(page,original);
  await reopen();
  assert.equal(await accept.count(),0);
  assert.ok(await el('comment-send').isEnabled());
  assert.equal(requests.filter(r=>r.tool==='vroom.write').length,0);
  const {content,digest:hash} = files.get(path), revision = room.revision;
  await el('comment-send').tap();
  await page.getByText('Comments sent to the conversation.').waitFor();
  const writes = requests.filter(r=>r.tool==='vroom.write');
  assert.equal(writes.length,1);
  assert.deepEqual(writes[0].args,{id:room.id,path,action:'comment_file',hash,revision,
    requestId:writes[0].args.requestId,comments:[
      {start:content.indexOf(updated),end:content.indexOf(updated)+updated.length,text:'Check the route'},
      {start:content.indexOf('Zoë'),end:content.length,text:'Confirm the owner'},
    ]});
  await noStoredReviews(page);
});

test('Markdown passage tracking keeps deleted notes detached after identical text returns',async t=>{
  const f = await openMarkdown(t,'Drop this\nKeep Friday');
  const {page,comment,btn,el,reopen,requests} = f;
  await comment(0,9,'Copy this before deleting');
  const [,first] = await storedReview(page);
  await comment(10,21,'Confirm the date');
  await storedReview(page,first);
  changePassage(f,'edit_file',[0,9,'']);
  changePassage(f,'put_file',[0,0,'Drop this']);
  await reopen();
  const deleted = page.locator('.review-list li').first();
  await deleted.getByText(/Passage deleted/).waitFor();
  assert.equal(await deleted.locator('.review-quote').textContent(),'Drop this');
  assert.equal(await deleted.locator('.body').textContent(),'Copy this before deleting');
  await blockedPassages(f);
  await btn('Remove comment 1').click();
  assert.equal(await page.locator('.review-list li').count(),1);
  assert.equal(await page.locator('.review-list .review-quote').textContent(),'Keep Friday');
  assert.ok(await el('comment-send').isDisabled());
  await el('comment-reanchor').click();
  await el('comment-send').click();
  await page.getByText('Comments sent to the conversation.').waitFor();
  const writes = requests.filter(r=>r.tool==='vroom.write');
  assert.equal(writes.length,1);
  assert.deepEqual(writes[0].args.comments,[{start:10,end:21,text:'Confirm the date'}]);
  await noStoredReviews(page);
});

async function deletedPassages(t,{all=false,mobile=false}={}) {
  const f = await openMarkdown(t,'North depot\nSouth depot\nActive plan',mobile);
  const {page,comment} = f;
  const notes = [all ? 'Check northern stops' : 'Lost response','Confirm the southern cutoff'];
  await comment(0,11,notes[0]);
  const [,first] = await storedReview(page);
  await comment(12,23,notes[1]);
  await storedReview(page,first);
  const changes = all ? [[12,24,''],[0,12,'']] : [[0,12,'']];
  const entry = changePassage(f,'edit_file',...changes);
  return {...f,notes,entry};
}

async function checkDetachedHistory({room,files,path,page,el,btn},comments) {
  const {id,product} = room, file = files.get(path);
  const revision = room.revision-1;
  assert.deepEqual(room.entries.at(-1).document,{path,revision,hash:file.digest,comments});
  await noStoredReviews(page);
  await el('back').click();
  const post = page.locator('.room-post .document-comments');
  await post.waitFor();
  const quoted = comments.filter(c=>!c.deleted).map(c=>c.quote);
  const notes = comments.map(c=>c.text);
  assert.deepEqual(await post.locator('.body').allTextContents(),notes);
  assert.deepEqual(await post.locator('blockquote').allTextContents(),quoted);
  assert.equal(await post.getByText('Passage deleted',{exact:true}).count(),notes.length-quoted.length);
  // The shared message is one revision newer than the file it references.
  const reads = [];
  await page.route(origin+'/api',route=>{
    const req = route.request().postDataJSON();
    if(req.tool!=='vroom.read' || !req.args.path) return route.fallback();
    reads.push(req);
    return route.fulfill({json:{...file,id,product}});
  });
  await btn('Open reviewed version').click();
  const source = page.locator('#reviewed-source');
  await source.waitFor();
  assert.deepEqual(reads,[{tool:'vroom.read',product,args:{id,path,revision}}]);
  assert.equal(await source.textContent(),file.content);
  assert.deepEqual(await source.locator('mark').allTextContents(),quoted);
  const list = page.locator('.reviewed-notes');
  assert.deepEqual(await list.locator('.body').allTextContents(),notes);
  assert.deepEqual(await list.getByRole('button').allTextContents(),
    comments.flatMap((c,i)=>c.deleted ? [] : ['Passage '+(i+1)]));
  assert.equal(await list.getByText('Passage deleted',{exact:true}).count(),notes.length-quoted.length);
}

test('Markdown detached notes recover on mobile and share only surviving quotes after a lost reply',async t=>{
  const f = await deletedPassages(t,{mobile:true});
  const {page,el,btn,notes,reopen,requests,path,room} = f;
  await reopen();
  const keep = btn('Keep note 1 without quote');
  assert.equal(await keep.innerText(),'Keep note without quote');
  assert.ok(await btn('Remove comment 1').isEnabled());
  assert.equal(await btn('Keep note 2 without quote').count(),0);
  await blockedPassages(f);
  await keep.tap();
  assert.ok(await el('comment-reanchor').isEnabled());
  assert.ok(await el('comment-send').isDisabled());
  const [,before] = await storedReview(page);
  await el('comment-reanchor').tap();
  const [key,value] = await storedReview(page,before);
  const exposed = [key,value,Buffer.from(value,'base64').toString()].join('\n');
  for(const text of [...notes,'North depot','South depot',path,room.id,secret]) assert.ok(!exposed.includes(text));
  await reopen();
  const list = page.locator('.review-list');
  assert.deepEqual(await list.locator('.body').allTextContents(),notes);
  assert.deepEqual(await list.locator('.review-quote').allTextContents(),['South depot']);
  assert.equal(await list.getByText('Passage deleted',{exact:true}).count(),1);
  assert.doesNotMatch(await list.textContent(),/North depot/);
  assert.equal(await btn('Show passage 1').count(),0);
  assert.equal(await keep.count(),0);
  assert.equal(await el('comment-reanchor').count(),0);
  assert.equal(requests.filter(r=>r.tool==='vroom.write').length,0);
  assert.ok(await page.locator('#board').evaluate(board=>board.scrollWidth<=board.clientWidth));
  // The fixture commits "Lost response" and drops the receipt. The matching
  // document in the refreshed transcript must settle the original request.
  await el('comment-send').tap();
  await page.getByText('Comments sent to the conversation.').waitFor();
  const second = {start:0,end:11,text:notes[1]};
  const writes = requests.filter(r=>r.tool==='vroom.write');
  assert.equal(writes.length,1);
  assert.deepEqual(writes[0].args.comments,[{text:notes[0]},second]);
  await checkDetachedHistory(f,[{text:notes[0],deleted:true,quote:''},{...second,quote:'South depot'}]);
});

test('Markdown detached notes require each choice and retry the exact all-deleted request after reentry',async t=>{
  const f = await deletedPassages(t,{all:true});
  const {page,el,btn,notes,reopen,room,path,files,requests} = f;
  await reopen();
  await btn('Keep note 1 without quote').click();
  await blockedPassages(f);
  await btn('Keep note 2 without quote').click();
  assert.ok(await el('comment-send').isDisabled());
  assert.ok(await el('comment-reanchor').isEnabled());
  await el('comment-reanchor').click();
  const dropped = [];
  const drop = route=>{
    const request = route.request().postDataJSON();
    if(request.args?.action!=='comment_file') return route.fallback();
    dropped.push(request);
    return route.abort();
  };
  await page.route(origin+'/api',drop);
  await el('comment-send').click();
  const retry = el('comment-send').filter({hasText:/^Retry send$/});
  await retry.waitFor();
  await page.unroute(origin+'/api',drop);
  assert.equal(dropped.length,1);
  const {requestId} = dropped[0].args;
  assert.match(requestId,/^[0-9a-f-]{36}$/);
  assert.deepEqual(dropped[0],{tool:'vroom.write',product:room.product,args:{
    id:room.id,revision:room.revision,path,hash:files.get(path).digest,action:'comment_file',requestId,
    comments:notes.map(text=>({text})),
  }});
  await reopen();
  await retry.waitFor();
  assert.deepEqual(await page.locator('.review-list .body').allTextContents(),notes);
  assert.equal(await page.locator('.review-list .review-quote').count(),0);
  assert.equal(await page.locator('.review-list').getByText('Passage deleted',{exact:true}).count(),2);
  assert.equal(await page.getByRole('button',{name:/^Keep note |^Show passage /}).count(),0);
  assert.ok(await btn('Remove comment 1').isDisabled());
  await retry.click();
  await page.getByText('Comments sent to the conversation.').waitFor();
  assert.deepEqual(requests.filter(r=>r.tool==='vroom.write'),dropped);
  await checkDetachedHistory(f,notes.map(text=>({text,quote:'',deleted:true})));
});

test('Markdown detached notes require verified deletion history before offering a choice',async t=>{
  const f = await deletedPassages(t);
  const {page,entry,reopen,requests} = f;
  entry.anchorChange.fromHash = digest('a');
  await reopen();
  await blockedPassages(f);
  assert.equal(await page.getByRole('button',{name:/^Keep note /}).count(),0);
  assert.equal(await page.locator('.review-list').getByText('Passage deleted',{exact:true}).count(),0);
  assert.deepEqual(await page.locator('.review-list .review-quote').allTextContents(),['North depot','South depot']);
  assert.equal(requests.filter(r=>r.tool==='vroom.write').length,0);
});

test('Markdown detached notes cannot be kept by stale controls after review access is revoked',async t=>{
  const {page,el,btn,reopen,product,requests} = await deletedPassages(t,{all:true});
  await reopen();
  await btn('Keep note 1 without quote').click();
  const stale = await btn('Keep note 2 without quote').elementHandle();
  product.permissions = product.permissions.filter(p=>p!=='vroom.write');
  await page.evaluate(()=>document.dispatchEvent(new Event('visibilitychange')));
  await el('content').waitFor({state:'detached'});
  await stale.evaluate(control=>control.click());
  await noStoredReviews(page);
  assert.doesNotMatch(await page.locator('body').textContent(),/Check northern stops|Confirm the southern cutoff/);
  await el('files').click();
  await page.locator('#lifecycle-content[readonly]').waitFor();
  assert.equal(await page.locator('.file-comments').count(),0);
  product.permissions.push('vroom.write');
  await reopen();
  assert.equal(await el('comment-send').count(),0);
  assert.equal(requests.filter(r=>r.tool==='vroom.write').length,0);
});

test('Markdown passage tracking follows a shortened suffix through ordered replacements and an edge insertion',async t=>{
  const f = await openMarkdown(t,'Route west!\nOwner');
  const {page,comment,reopen,el,requests} = f;
  await comment(0,10,'Check the direction');
  await storedReview(page);
  // The second replacement targets the new end of the first. The next
  // save inserts text at that end before the reviewer accepts either edit.
  changePassage(f,'edit_file',[5,10,''],[5,6,' east']);
  await reopen();
  assert.equal(await page.locator('.review-list .review-quote').textContent(),'Route east');
  assert.ok(await el('comment-send').isDisabled());
  changePassage(f,'put_file',[10,10,' 🧭']);
  await reopen();
  assert.equal(await page.locator('.review-list .review-quote').textContent(),'Route east 🧭');
  await el('comment-reanchor').click();
  await el('comment-send').click();
  await page.getByText('Comments sent to the conversation.').waitFor();
  const writes = requests.filter(r=>r.tool==='vroom.write');
  assert.equal(writes.length,1);
  assert.deepEqual(writes[0].args.comments,[{start:0,end:13,text:'Check the direction'}]);
});

test('Markdown passage tracking blocks an oversized updated review until the large quote is removed',async t=>{
  const f = await openMarkdown(t,'Cost forecast\nOwner');
  const {page,comment,reopen,el,btn,requests} = f;
  await comment(0,13,'Budget check');
  const [,first] = await storedReview(page);
  await comment(14,19,'Confirm the owner');
  await storedReview(page,first);
  // The source fits in the file limit. XML escaping expands the quote.
  const expanded = '&'.repeat(800);
  changePassage(f,'edit_file',[5,13,expanded]);
  await reopen();
  await page.getByText(/updated review exceeds 4,096 bytes/).waitFor();
  assert.equal(await page.locator('.review-list .review-quote').first().textContent(),'Cost '+expanded);
  await blockedPassages(f);
  await btn('Remove comment 1').click();
  assert.ok(await el('comment-send').isDisabled());
  await el('comment-reanchor').click();
  await el('comment-send').click();
  await page.getByText('Comments sent to the conversation.').waitFor();
  const writes = requests.filter(r=>r.tool==='vroom.write');
  assert.equal(writes.length,1);
  assert.deepEqual(writes[0].args.comments,[{start:806,end:811,text:'Confirm the owner'}]);
});

test('Markdown passage tracking refuses a moved or recreated file even when its path and digest match',async t=>{
  const source = 'Owner review';
  const f = await openMarkdown(t,source);
  const {page,files,path,comment,commit,reopen,el,btn,requests} = f;
  const hash = files.get(path).digest;
  await comment(0,5,'Who is the owner?');
  await storedReview(page);
  const other = 'design/owner.md';
  commit({action:'move_file',path,destination:other});
  commit({action:'move_file',path:other,destination:path});
  await reopen();
  await blockedPassages(f);
  assert.equal(await page.locator('.review-list .body').textContent(),'Who is the owner?');
  commit({action:'remove_file',path});
  commit({action:'put_file',path,content:source});
  assert.equal(files.get(path).digest,hash);
  await reopen();
  await blockedPassages(f);
  assert.equal(await page.locator('.review-list .review-quote').textContent(),'Owner');
  await btn('Clear comments').click();
  await noStoredReviews(page);
  await reopen();
  assert.equal(await el('comment-send').count(),0);
  assert.ok(await el('comment').isEnabled());
  assert.equal(requests.filter(r=>r.tool==='vroom.write').length,0);
});

test('Markdown passage tracking rejects missing history and malformed changes without replacing the saved quote',async t=>{
  const f = await openMarkdown(t,'Check arrival');
  const {page,room,comment,add,reopen,requests} = f;
  await comment(0,13,'Confirm arrival');
  const saved = await storedReview(page);
  add(room,{action:'message',message:'Next shift'});
  changePassage(f,'edit_file',[6,13,'departure']);
  const chain = room.entries.filter(e=>e.revision>2);
  for(const damage of [
    rows=>rows.shift(),
    (_,e)=>delete e.anchorChange,
    (_,e)=>{e.anchorChange.before=3},
    (_,e)=>{e.anchorChange.fromHash=digest('a')},
    (_,e)=>{e.editDigest=digest('b')},
    (_,e)=>{e.anchorChange.afterUnits++},
    (_,e)=>{e.anchorChange.steps=[[6,19,15]]},
  ]) {
    room.entries = structuredClone(chain);
    damage(room.entries,room.entries.at(-1));
    await reopen();
    await blockedPassages(f);
    assert.equal(await page.locator('.review-list .review-quote').textContent(),'Check arrival');
    assert.deepEqual(await storedReview(page),saved);
  }
  room.entries = chain;
  f.files.get(f.path).content = 'Check different';
  await reopen();
  await blockedPassages(f);
  assert.equal(await page.locator('.review-list .review-quote').textContent(),'Check arrival');
  assert.equal(requests.filter(r=>r.tool==='vroom.write').length,0);
});

test('Markdown passage tracking revokes stale preview controls and erases drafts on access loss',async t=>{
  const f = await openMarkdown(t,'Check costs');
  const {page,product,comment,el,requests} = f;
  await comment(0,11,'Review forecast');
  await storedReview(page);
  changePassage(f,'edit_file',[6,11,'budget']);
  await page.locator('#refresh').click();
  const stale = await el('comment-reanchor').elementHandle();
  assert.equal(await page.locator('.review-list .review-quote').textContent(),'Check budget');
  product.permissions = product.permissions.filter(p=>p!=='vroom.write');
  await page.evaluate(()=>document.dispatchEvent(new Event('visibilitychange')));
  await el('content').waitFor({state:'detached'});
  await stale.evaluate(button=>button.click());
  await noStoredReviews(page);
  assert.doesNotMatch(await page.locator('body').textContent(),/Review forecast/);
  await el('files').click();
  await page.locator('#lifecycle-content[readonly]').waitFor();
  assert.equal(await page.locator('.file-comments').count(),0);
  assert.equal(requests.filter(r=>r.tool==='vroom.write').length,0);
});

test('Markdown passage tracking keeps an unconfirmed send frozen across later edits',async t=>{
  const f = await unconfirmedReview(t);
  const {page,room,add,reopen,retry,request,requests,el} = f;
  add(room,{action:'message',message:'An unavailable entry'});
  room.entries.pop();
  changePassage(f,'edit_file',[6,7,'8']);
  await reopen();
  await retry.waitFor();
  assert.ok(await retry.isEnabled());
  assert.equal(await el('comment-reanchor').count(),0);
  assert.deepEqual(await page.locator('.review-list .review-quote').allTextContents(),['Truck 4','Route B']);
  await retry.click();
  await page.getByText(/Change not confirmed/).waitFor();
  assert.deepEqual(requests.filter(r=>r.tool==='vroom.write'),[request]);
  assert.ok(await retry.isEnabled());
});

test('mobile Markdown reviews bound XML, protect the session link and avoid splitting surrogate pairs',async t => {
  const source = 'X'.repeat(1999) + '🚚' + 'Y'.repeat(20);
  const {page,el,select,requests} = await openMarkdown(t,source,true);
  const error = page.locator('.file-comments [role=alert]');
  await select(0,2000);
  await el('comment').tap();
  assert.match(await error.textContent(),/Select saved text/);
  await select(0,source.length);
  await el('comment').tap();
  assert.equal(await page.locator('.file-comments .review-quote').textContent(),'X'.repeat(1999)+'…');
  for (const [text,expected] of [[secret,/private session/],['{"pass\\u0077ord":"test"}',/credentials/],
    ['Token: test',/credentials/],[' '.repeat(12),/4,000 characters/],
    ['&'.repeat(800),/4,096 bytes/],['x'.repeat(4001),/4,000 characters/]]) {
    await el('comment-text').fill(text);
    await el('comment-add').tap();
    assert.match(await error.textContent(),expected);
  }
  await noStoredReviews(page);
  await el('comment-text').fill('Verify dispatch');
  await el('comment-add').tap();
  await el('comment-send').waitFor();
  assert.ok(await page.locator('#board').evaluate(board => board.scrollWidth <= board.clientWidth));
  assert.equal(requests.filter(r=>r.tool==='vroom.write').length,0);
});

test('Markdown selection edits reject repeated text and replace one exact source passage',async t => {
  const source = 'Verify each queue\r\nVerify each route';
  const {page,path,files,el,select,requests} = await openMarkdown(t,source);
  const hash = files.get(path).digest;
  await select(0,6);
  await el('replace').click();
  assert.match(await page.locator('.file-comments [role=alert]').textContent(),/appears more than once/);
  const old = 'queue\r\nVerify', value = 'owner $1\nInspect';
  await select(source.indexOf('queue'),source.lastIndexOf('Verify')+5);
  await el('replace').click();
  await el('replacement').fill('a'.repeat(4097));
  await el('replace-apply').click();
  assert.equal(requests.filter(r=>r.tool==='vroom.write').length,0);
  await el('replacement').fill(value);
  await el('replace-apply').click();
  await page.getByText('Replacement saved.').waitFor();
  const writes = requests.filter(r=>r.tool==='vroom.write').map(r=>r.args);
  assert.equal(writes.length,1);
  assert.equal(writes[0].action,'edit_file');
  assert.equal(writes[0].path,path);
  assert.equal(writes[0].hash,hash);
  assert.deepEqual(writes[0].edits,[{old,new:value}]);
  assert.equal(await el('content').inputValue(),'Verify each owner $1\nInspect each route');
  await el('back').click();
  assert.match(await page.locator('.vroom-log').textContent(),/Edited a file · plan\/outcome.md/);
});

async function reviewedVersion(t,{inherited=false,copy=true,mobile=false,invalidQuote=false}={}) {
  const {page,room,add,product} = await openVroom(t,mobile);
  if (mobile) await page.setViewportSize({width:320,height:810});
  if (copy) product.permissions.push('vroom.handoff');
  const path = 'plan/goal.md';
  const id = inherited ? '8147abcd-8147-4147-8147-000000001234' : room.id;
  const content = '# Dispatch\r\n🚚 weekend cutoff\n<img src=x>\nOwner elsewhere';
  const hash = 'sha256:'+createHash('sha256').update(content).digest('hex');
  const file = {product:room.product,id,path,revision:2,content,bytes:Buffer.byteLength(content),digest:hash};
  const comments = ['🚚 weekend','weekend cutoff','<img src=x>'].map((quote,index)=>{
    const start = content.indexOf(quote);
    return {start,end:start+quote.length,quote,text:'Note '+(index+1)};
  });
  if(invalidQuote) comments[0].quote='Not from the source';
  add(room,{action:'put_file',path});
  add(room,{action:'message',message:'<document-comments/>',document:{path,revision:2,hash,comments},
    ...(inherited ? {inherited:true,sourceId:id} : {})});
  add(room,{action:'move_file',path,destination:'verify/approved.md'});
  if(inherited) product.vrooms.push({...product.vrooms[0],id,title:'Original conversation'});
  const replies={file},requests=[];
  await page.route(origin + '/api',async route=>{
    const payload=route.request().postDataJSON();
    if (payload.tool!=='vroom.read'||!payload.args.path) return route.fallback();
    requests.push(payload);
    if (replies.wait) await replies.wait;
    if (replies.file) return route.fulfill({json:replies.file});
    return route.fulfill({status:403,json:{error:'Private source error'}});
  });
  await page.evaluate(()=>Object.defineProperty(navigator,'clipboard',{value:{writeText:async value=>window.copied=value}}));
  await page.locator('#refresh').click();
  const open=page.getByRole('button',{name:'Open reviewed version'});
  await open.waitFor();
  assert.deepEqual(requests,[]);
  return {page,room,product,open,file,replies,requests};
}

test('Markdown review opens the exact saved revision after a move and marks overlapping ranges safely',async t=>{
  const {page,room,open,file,requests}=await reviewedVersion(t,{mobile:true});
  await open.tap();
  const source=page.locator('#reviewed-source');
  await source.waitFor();
  assert.deepEqual(requests,[{tool:'vroom.read',product:room.product,args:{id:room.id,path:file.path,revision:2}}]);
  assert.equal(await source.textContent(),file.content);
  assert.equal(await source.locator('img').count(),0);
  assert.deepEqual(await source.locator('mark').allTextContents(),['🚚 ','weekend',' cutoff','<img src=x>']);
  const dialog=page.getByRole('dialog',{name:'Reviewed version'});
  assert.ok(await dialog.evaluate(el=>el.scrollWidth<=el.clientWidth));
  await dialog.getByRole('button',{name:'Passage 2'}).tap();
  assert.ok(await source.evaluate(el=>el===document.activeElement));
  await dialog.getByRole('button',{name:'Copy file reference'}).tap();
  assert.equal(await page.evaluate(()=>window.copied),'vroom://dispatch/'+room.id+'/file/2/'+file.path);
  await page.keyboard.press('Escape');
  await source.waitFor({state:'detached'});
  assert.equal(requests.length,1);
});

test('inherited Markdown reviews read only the original source and close when that room disappears',async t=>{
  const {page,room,open,file,product,requests}=await reviewedVersion(t,{inherited:true,copy:false});
  assert.notEqual(file.id,room.id);
  await open.click();
  await page.locator('#reviewed-source').waitFor();
  assert.equal(requests[0].args.id,file.id);
  assert.equal(await page.locator('#reviewed-version').getByRole('button',{name:'Copy file reference'}).count(),0);
  product.vrooms=product.vrooms.filter(r=>r.id!==file.id);
  await page.evaluate(()=>document.dispatchEvent(new Event('visibilitychange')));
  await page.locator('#reviewed-source').waitFor({state:'detached'});
  assert.doesNotMatch(await page.locator('body').textContent(),/Owner elsewhere/);
  await open.click();
  await page.getByText('This reviewed version is unavailable.').waitFor();
  assert.equal(requests.length,1);
});

test('Markdown review refuses mismatched bodies, identity fields and read denials without falling back',async t=>{
  const {page,open,file,replies,requests}=await reviewedVersion(t);
  // Same UTF-8 length, same claimed digest, changed text beyond the quotes.
  const forged=file.content.replace('elsewhere','somewhere');
  const changes=[{id:'other'},{product:'wrong'},{path:'plan/other.md'},{revision:4},
    {digest:digest('1')},{bytes:file.bytes+1},{content:forged},null];
  for (const change of changes) {
    replies.file=change?{...file,...change}:null;
    await open.click();
    await page.getByText('This reviewed version is unavailable.').waitFor();
    assert.equal(await page.locator('#reviewed-source').count(),0);
    assert.doesNotMatch(await page.locator('dialog').textContent(),/Owner|Private source error/);
    await page.locator('#dismiss').click();
  }
  assert.equal(requests.length,changes.length);
  assert.ok(requests.every(r=>r.args.revision===file.revision && r.args.path===file.path));
});

test('Markdown review refuses a mismatched quote even when the file itself verifies',async t=>{
  const {page,open}=await reviewedVersion(t,{invalidQuote:true});
  await open.click();
  await page.getByText('This reviewed version is unavailable.').waitFor();
  assert.equal(await page.locator('#reviewed-source').count(),0);
});

test('a late Markdown review cannot reopen the dialog after access is revoked',async t=>{
  const {page,product,open,replies}=await reviewedVersion(t);
  let release;
  replies.wait=new Promise(resolve=>{ release=resolve });
  const start=page.waitForRequest(req=>req.method()==='POST' && req.postDataJSON().args.path==='plan/goal.md');
  await open.click();
  await start;
  try {
    product.permissions=['map.view'];
    await page.evaluate(()=>document.dispatchEvent(new Event('visibilitychange')));
    await page.locator('#reviewed-version').waitFor({state:'detached'});
    await open.waitFor({state:'detached'});
  } finally {release()}
  await page.locator('#refresh').click();
  await page.locator('#canvas[aria-pressed=true]').waitFor();
  assert.equal(await page.locator('#reviewed-source').count(),0);
  assert.doesNotMatch(await page.locator('body').textContent(),/Owner elsewhere/);
});

// Keep the private selection out of the shared map snapshot and room.
// Only the settings read and explicit tool edits use this fixture.
async function toolRoom(t,mobile=false,providers=[modelProviders[0]]) {
  const f=await openVroom(t,mobile,providers);
  const {page,product,room,add}=f;
  product.plugins=pluginInventory(product);
  product.capabilities.agents[0].skills.push({name:'delivery_lookup',tools:['context.query']});
  await page.evaluate(()=>refresh(active,true));
  const reads=[],edits=[];
  const tool={name:'delivery_lookup',description:'Look up delivery records.',
    inputSchema:{type:'object',properties:{query:{type:'string'}},required:['query']}};
  const state={tools:[]};
  await page.route(origin+'/api',async route=>{
    const request=route.request().postDataJSON();
    const {args}=request;
    const {id,revision}=room;
    const deny=()=>route.fulfill({status:403,json:{error:'Request declined'}});
    if(request.tool==='vroom.read' && args.toolSetting) {
      reads.push(request);
      const result={id,revision,tools:state.tools,catalogReads:state.catalogReads};
      if(state.read) await state.read(result);
      return route.fulfill({json:result});
    }
    if(request.tool!=='vroom.write'||!['tool_search','clear_tools'].includes(args.action)) return route.fallback();
    edits.push(request);
    if(args.id!==id || args.revision!==revision || request.product!==product.id) return deny();
    const {action,requestId}=args;
    const receipt={action,id,requestId,product:product.id,revision:revision+1};
    state.tools=action==='tool_search'?[tool]:[];
    if(state.tools.length) receipt.result={
      details:{loaded:[tool.name]},control:{addTools:[tool.name]},
      output:[{type:'text',text:'Loaded 1 tool. They are available from your next call:\n- '+tool.name+': '+tool.description}]
    };
    add(room,{action,requestId});
    return route.fulfill({json:receipt});
  });
  const read={tool:'vroom.read',product:product.id,args:{id:room.id,toolSetting:true}};
  return {...f,state,tool,read,reads,edits};
}

for(const mobile of [false,true]) test((mobile?'mobile':'desktop')+
  ' dashboard tool search reviews the selected room in chat before loading or clearing',async t=>{
  const {page,room,btn,tool,read,reads,edits,calls}=await toolRoom(t,mobile);
  const layout=await dashboardPreferences(page);
  await btn('Dashboard').click();
  const host=page.locator('#dashboard-host');
  const chat=host.getByLabel('Dashboard command');
  const send=async text=>{
    await chat.fill(text);
    if(mobile) await host.getByLabel('Send command').tap();
    else await chat.press('Enter');
  };
  const reply=async (text,pattern)=>{
    const replies=host.locator('.log .reply').filter({hasText:pattern});
    const index=await replies.count();
    await send(text);
    const row=replies.nth(index);
    await row.waitFor();
    return row.innerText();
  };
  const review=async text=>{
    const before=reads.length;
    const response=await reply(text,/tools confirm/i);
    assert.match(response,/tools cancel/i);
    assert.deepEqual(reads.slice(before),[read]);
    if(mobile) {
      const buttons=host.locator('button:visible,input:visible,select:visible,a:visible,textarea:visible');
      assert.ok(await buttons.evaluateAll(items=>items.every(el=>el.closest('.composer,#chat-history'))));
      assert.equal(await host.locator('.log button,dialog[open]').count(),0);
      assert.equal(await host.getByRole('button',{name:/confirm|cancel|clear tools|find tools/i}).count(),0);
    }
    return response;
  };
  await host.locator('.tile').first().waitFor();
  await send('select Queue reliability');
  const panel=layout.tile('room:dispatch:'+room.id);
  await panel.waitFor();
  const empty=await reply(' /tools ',/tools find/i);
  assert.ok(!empty.includes(tool.name));
  assert.deepEqual(reads,[read]);
  if(mobile) {
    await review('tools find delivery');
    await reply('tools cancel',/selection canceled/i);
    await reply('tools confirm',/tools find/i);
    await review('/tools find delivery');
    // Returning to the same panel cannot revive a discarded proposal.
    await chat.press('Alt+ArrowRight');
    await panel.waitFor({state:'detached'});
    await chat.press('Alt+ArrowLeft');
    await panel.waitFor();
    await reply('tools confirm',/tools find/i);
  }
  assert.match(await review('/tools find delivery'),/delivery/i);
  assert.deepEqual(edits,[]);
  await reply('tools confirm',tool.name);
  assert.equal(edits.length,1);
  const {requestId}=edits[0].args;
  assert.match(requestId,/^[a-f0-9-]{36}$/);
  assert.deepEqual(edits[0],{tool:'vroom.write',product:'dispatch',
    args:{id:room.id,revision:1,requestId,action:'tool_search',query:'delivery'}});
  assert.match(await reply('tools',tool.name),/tools find/i);
  await review('tools clear');
  assert.equal(edits.length,1);
  await reply('/tools confirm',/selection is clear/i);
  assert.equal(edits.length,2);
  const next=edits[1].args.requestId;
  assert.match(next,/^[a-f0-9-]{36}$/);
  assert.notEqual(next,requestId);
  assert.deepEqual(edits[1],{tool:'vroom.write',product:'dispatch',
    args:{id:room.id,revision:2,requestId:next,action:'clear_tools'}});
  assert.ok(!(await reply('/tools',/tools find/i)).includes(tool.name));
  assert.ok(reads.every(item=>item.product==='dispatch'&&item.args.id===room.id));
  assert.equal(layout.requests.filter(r=>r.tool==='dashboard.save').length,0);
  assert.equal(room.messageCount,0);
  assert.ok(!calls.some(c=>c.tool==='vroom.generate'||c.tool==='vroom.run'));
});

test('dashboard tool search offers reviewed metadata to Ask model only by explicit opt-in',async t=>{
  const {page,room,btn,state,tool,read,reads,calls}=await toolRoom(t);
  const check=page.locator('.room-ask input[name=includeTools]');
  const ask=async text=>{
    await btn('Ask model').click();
    await page.locator('#vroom-prompt').fill(text);
    assert.ok(!await check.isChecked());
  };
  const generate=()=>calls.filter(c=>c.tool==='vroom.generate').map(c=>c.args);
  state.tools=[tool];
  await ask('Plain request');
  await btn('Generate response').click();
  await page.locator('.room-response').waitFor();
  assert.deepEqual(reads,[]);
  assert.equal(generate().length,1);
  assert.ok(!('includeTools' in generate()[0]));
  const revision=room.revision;
  await ask('Use approved tool descriptions');
  for(const change of [result=>{result.tools=[]},result=>{result.revision++}]) {
    state.read=change;
    await check.click();
    await page.locator('.room-ask input[name=includeTools]:not(:checked)').waitFor();
    assert.ok(!(await page.locator('.room-ask').innerText()).includes(tool.name));
  }
  const late=Promise.withResolvers();
  state.read=()=>late.promise;
  const started=page.waitForRequest(req=>req.url()===origin+'/api' && req.postDataJSON()?.args?.toolSetting);
  await check.click();
  await started;
  try {
    assert.ok(await btn('Generate response').isDisabled());
    await page.locator('.room-ask').evaluate(form=>form.requestSubmit());
    assert.equal(generate().length,1);
  } finally {late.resolve()}
  await page.locator('.room-ask').filter({hasText:tool.name}).waitFor();
  assert.deepEqual(reads,[read,read,read]);
  assert.ok(await check.isChecked());
  assert.ok(await page.locator('.room-ask input[name=allowToolCalls]').isHidden());
  await btn('Generate response').click();
  await page.locator('.room-response').nth(1).waitFor();
  assert.equal(generate().length,2);
  assert.deepEqual(generate()[1],{id:room.id,revision,provider:modelProviders[0].name,
    requestId:room.tasks[1].id,prompt:'Use approved tool descriptions',includeTools:true});
});

test('catalog read consent resets with the prompt, selection, model and reopened draft',async t=>{
  const {page,btn,room,state,tool,calls,add}=await toolRoom(t,false,[
    {...thinkingProvider(),maxToolCalls:1},{...modelProviders[1],maxToolCalls:'1'},
  ]);
  state.tools=[tool];
  const allow=page.getByLabel('Allow one catalog read for this prompt',{exact:true});
  const include=page.locator('.room-ask input[name=includeTools]');
  const provider=page.locator('#vroom-provider'),prompt=page.locator('#vroom-prompt');
  const enable=async()=>{
    await allow.waitFor();
    assert.ok(!await allow.isChecked());
    await allow.check();
  };
  await btn('Ask model').click();
  await provider.selectOption(optionA);
  await prompt.fill('Review active cases');
  assert.ok(await allow.isHidden());
  await include.check();
  await page.getByText(/The model receives names, descriptions and input schemas for delivery_lookup/).waitFor();
  assert.ok(await allow.isHidden());
  await include.uncheck();
  state.catalogReads=[tool.name];
  await include.check();
  await enable();
  await page.getByText(/receive its result · delivery_lookup/).waitFor();
  await provider.selectOption(optionB);
  await enable();
  await page.locator('#vroom-thinking-level').selectOption('off');
  await enable();
  await provider.selectOption(modelProviders[1].name);
  assert.ok(await allow.isHidden());
  await provider.selectOption(optionA);
  await enable();
  await prompt.fill('Review delivery');
  await enable();
  await include.uncheck();
  assert.ok(await allow.isHidden());
  await include.check();
  await enable();
  await btn('Close dialog').click();
  await btn('Ask model').click();
  assert.equal(await prompt.inputValue(),'Review delivery');
  assert.ok(!await include.isChecked());
  assert.ok(await allow.isHidden());
  await include.check();
  await allow.waitFor();
  assert.ok(!await allow.isChecked());
  await btn('Generate response').click();
  await page.locator('.room-response').waitFor();
  const sent=calls.filter(r=>r.tool==='vroom.generate').map(r=>r.args);
  assert.equal(sent.length,1);
  assert.equal(sent[0].includeTools,true);
  assert.ok(!('allowToolCalls' in sent[0]));
  const taskId=room.tasks[0].id;
  add(room,{action:'tool_intent',taskId});
  add(room,{action:'tool_result',taskId});
  await btn('Refresh').click();
  await page.getByText('Requested a catalog tool',{exact:true}).waitFor();
  await page.getByText('Recorded the tool result',{exact:true}).waitFor();
});

test('catalog read limits follow the provider and reset to a single read on each opt-in',async t=>{
  const invalid=['3',2.5,5].map((maxToolCalls,i)=>({name:'worker.invalid'+i,maxToolCalls}));
  const {page,btn,room,state,tool,calls}=await toolRoom(t,false,[
    {...modelProviders[0],maxToolCalls:4},{...modelProviders[1],maxToolCalls:2},...invalid,
  ]);
  state.tools=[tool];
  const allow=page.getByLabel('Allow catalog reads for this prompt',{exact:true});
  const limit=page.getByLabel('Maximum catalog reads',{exact:true});
  const include=page.locator('.room-ask input[name=includeTools]');
  const provider=page.locator('#vroom-provider'),prompt=page.locator('#vroom-prompt');
  const optIn=async values=>{
    await allow.waitFor();
    assert.ok(!await allow.isChecked());
    assert.ok(await limit.isHidden());
    await allow.check();
    assert.deepEqual(await limit.locator('option').evaluateAll(rows=>rows.map(row=>row.value)),values);
    assert.equal(await limit.inputValue(),'1');
  };
  await btn('Ask model').click();
  await provider.selectOption(modelProviders[0].name);
  await prompt.fill('Review delivery delays');
  state.catalogReads=['not_selected'];
  await include.check();
  await page.getByText(/input schemas for delivery_lookup/).waitFor();
  assert.ok(await allow.isHidden());
  await include.uncheck();
  state.catalogReads=[tool.name];
  await include.check();
  await optIn(['1','2','3','4']);
  await limit.selectOption('4');
  await prompt.fill('Review delivery exceptions');
  await optIn(['1','2','3','4']);
  await limit.selectOption('3');
  await provider.selectOption(modelProviders[1].name);
  await optIn(['1','2']);
  await limit.selectOption('2');
  await page.getByText('Hold',{exact:true}).click();
  await optIn(['1','2']);
  await page.getByText('Now',{exact:true}).click();
  for(const row of invalid) {
    await provider.selectOption(row.name);
    assert.ok(await page.locator('.room-ask input[name=allowToolCalls]').isHidden());
    assert.ok(await limit.isHidden());
  }
  await provider.selectOption(modelProviders[1].name);
  await optIn(['1','2']);
  await limit.evaluate(el=>el.add(new Option('3 reads','3')));
  await limit.selectOption('3');
  await optIn(['1','2']);
  await btn('Generate response').click();
  await page.locator('.room-response').waitFor();
  assert.deepEqual(calls.filter(r=>r.tool==='vroom.generate').map(r=>r.args),[{
    id:room.id,revision:1,requestId:room.tasks[0].id,provider:modelProviders[1].name,
    prompt:'Review delivery exceptions',includeTools:true,allowToolCalls:true}]);
});

async function catalogPrompt(t,maxToolCalls) {
  const f=await filePrompt(t,true,[{...modelProviders[0],maxToolCalls}]);
  const {page,room}=f;
  await page.route(origin+'/api',async route=>{
    const {tool,args}=route.request().postDataJSON();
    if(tool!=='vroom.read'||!args.toolSetting) return route.fallback();
    return route.fulfill({json:{id:room.id,revision:room.revision,tools:[{name:'delivery_lookup'}],catalogReads:['delivery_lookup']}});
  });
  return f;
}

test('mobile catalog read consent applies once to generation and stays out of file previews',async t=>{
  const {page,room,btn,load,pick,prompt,review,packets,generate,refs,submit}=await catalogPrompt(t,1);
  await btn('Ask model').tap();
  await prompt.fill('Check delivery requirements');
  await load();
  await pick(0);
  const revision=room.revision,attachments=refs(0);
  const include=page.locator('.room-ask input[name=includeTools]');
  const allow=page.getByLabel('Allow one catalog read for this prompt',{exact:true});
  await include.tap();
  await allow.waitFor();
  assert.ok(!await allow.isChecked());
  await allow.tap();
  assert.ok(await page.locator('.room-ask select[name=toolCallLimit]').isHidden());
  await wakeCapture(page,'Phone-catalog-read');
  await review();
  assert.deepEqual(packets.map(r=>r.args),[{id:room.id,revision,attachments,includeTools:true}]);
  assert.ok(await allow.isChecked());
  assert.ok(await page.locator('.room-ask').evaluate(el=>el.scrollWidth<=el.clientWidth));
  await submit.tap();
  await page.locator('.room-response').waitFor();
  assert.deepEqual(generate(),[{id:room.id,revision,requestId:room.tasks[0].id,
    prompt:'Check delivery requirements',provider:modelProviders[0].name,
    attachments,includeTools:true,allowToolCalls:true}]);
  await btn('Ask model').tap();
  assert.ok(!await include.isChecked());
  assert.ok(await allow.isHidden());
});

test('mobile catalog read limits apply only to the reviewed prompt and never its file preview',async t=>{
  const {page,room,btn,load,pick,prompt,review,packets,generate,refs,submit}=await catalogPrompt(t,3);
  const allow=page.getByLabel('Allow catalog reads for this prompt',{exact:true});
  const limit=page.getByLabel('Maximum catalog reads',{exact:true});
  const include=page.locator('.room-ask input[name=includeTools]');
  const text='Compare delivery exceptions across depots.';
  await btn('Ask model').tap();
  await prompt.fill(text);
  await include.tap();
  await allow.tap();
  await limit.selectOption('3');
  await page.getByText(/up to 3 reads.*delivery_lookup/).waitFor();
  await limit.scrollIntoViewIfNeeded();
  await wakeCapture(page,'Phone-catalog-reads');
  for(const width of [390,320]) {
    await page.setViewportSize({width,height:844});
    assert.ok(await page.locator('dialog[open],.room-ask,.room-attachments').evaluateAll(
      els=>els.length>=3&&els.every(el=>el.scrollWidth<=el.clientWidth)));
  }
  await load();
  await pick(0);
  assert.ok(!await allow.isChecked());
  assert.ok(await limit.isHidden());
  await allow.tap();
  assert.equal(await limit.inputValue(),'1');
  await limit.selectOption('2');
  const revision=room.revision,attachments=refs(0);
  await review();
  assert.deepEqual(packets.map(r=>r.args),[{id:room.id,revision,attachments,includeTools:true}]);
  assert.equal(await limit.inputValue(),'2');
  await submit.tap();
  await page.locator('.room-response').waitFor();
  assert.deepEqual(generate(),[{id:room.id,revision,requestId:room.tasks[0].id,
    prompt:text,provider:modelProviders[0].name,attachments,includeTools:true,allowToolCalls:true,toolCallLimit:2}]);
  await btn('Ask model').tap();
  assert.ok(!await include.isChecked());
  assert.ok(await limit.isHidden());
});

const discoveryProvider={...modelProviders[0],allowToolSearch:true,maxToolCalls:4};
const discoveryOffer={names:['find','delivery_lookup','get-record'],digest:digest('e')};
const combinedOffer={names:['delivery_lookup','find'],digest:digest('f')};
function discoveryFields(page,btn) {
  return {
    review:btn('Review available tools'),
    allow:page.getByLabel('Allow tool search for this prompt',{exact:true}),
    limit:page.getByLabel('Maximum tool calls',{exact:true}),
    saved:page.getByLabel('Include saved catalog tools',{exact:true}),
    save:page.getByLabel('Save matches to my tools',{exact:true}),
    include:page.locator('.room-ask input[name=includeTools]'),
  };
}

test('model tool discovery rejects malformed provider offers and stale or invalid tool lists',async t=>{
  const invalid=[{allowToolSearch:1},...[1,2.5,5,'3'].map(maxToolCalls=>({maxToolCalls}))]
    .map((fields,i)=>({...discoveryProvider,...fields,name:'worker.invalid'+i}));
  const {page,room,btn,state,reads,calls}=await toolRoom(t,false,[discoveryProvider,...invalid]);
  const {review,allow,limit}=discoveryFields(page,btn);
  const provider=page.locator('#vroom-provider');
  await btn('Ask model').click();
  await page.locator('#vroom-prompt').fill('Review operations.');
  for(const row of invalid) {
    await provider.selectOption(row.name);
    assert.ok(await review.isHidden());
  }
  await provider.selectOption(discoveryProvider.name);
  assert.deepEqual(reads,[]);
  const tooMany=Array.from({length:32},(_,n)=>'find_'+n);
  for(const patch of [
    {revision:room.revision+1},{id:randomUUID()},{tools:null},{toolSearch:undefined},
    ...[[],tooMany,['find','find'],['tool_search'],['find',null],['find.read'],['a'.repeat(65)]]
      .map(names=>({toolSearch:{...discoveryOffer,names}})),
    ...[digest('A'),digest('a')+'0',null].map(digest=>({toolSearch:{...discoveryOffer,digest}})),
  ]) {
    state.read=result=>Object.assign(result,{toolSearch:discoveryOffer},patch);
    await review.click();
    await page.getByText(/Tool search unavailable/).waitFor();
    assert.ok(await allow.isHidden());
    assert.ok(await limit.isHidden());
    assert.doesNotMatch(await page.locator('.room-ask').innerText(),/delivery_lookup|Available tools ·/);
  }
  await btn('Generate response').click();
  await page.locator('.room-response').waitFor();
  assert.deepEqual(calls.filter(c=>c.tool==='vroom.generate').map(c=>c.args),[{
    id:room.id,revision:1,provider:discoveryProvider.name,requestId:room.tasks[0].id,prompt:'Review operations.'}]);
});

test('model tool discovery abandons late offers and resets approval on edits, selection and reopen',async t=>{
  const alternate={...discoveryProvider,name:modelProviders[1].name,maxToolCalls:2};
  const {page,room,btn,state,tool,calls,edits,read,reads}=await toolRoom(t,false,[discoveryProvider,alternate]);
  const {review,allow,limit,include,save}=discoveryFields(page,btn);
  const submit=btn('Generate response'), prompt=page.locator('#vroom-prompt'), provider=page.locator('#vroom-provider');
  await btn('Ask model').click();
  await provider.selectOption(discoveryProvider.name);
  await prompt.fill('Check delivery history.');
  const started=Promise.withResolvers(), late=Promise.withResolvers();
  state.read=async result=>{
    result.toolSearch={names:['late_tool'],digest:digest('b')};
    started.resolve();
    await late.promise;
  };
  const enable=async()=>{
    assert.ok(await allow.isHidden());
    assert.ok(await save.isHidden());
    await review.click();
    await allow.waitFor();
    assert.ok(!await allow.isChecked());
    assert.ok(await limit.isHidden());
    assert.ok(await save.isHidden());
    await allow.check();
    assert.equal(await limit.inputValue(),'2');
    assert.ok(!await save.isChecked());
    await save.check();
  };
  await review.click();
  await started.promise;
  try {
    assert.ok(await submit.isDisabled());
    await page.locator('.room-ask').evaluate(el=>el.requestSubmit());
    assert.ok(!calls.some(c=>c.tool==='vroom.generate'));
    await prompt.fill('Summarize service delays.');
    assert.ok(await submit.isEnabled());
    state.read=result=>{result.toolSearch=discoveryOffer};
    await enable();
    await limit.selectOption('4');
    assert.ok(!await save.isChecked());
    await save.check();
  } finally {late.resolve()}
  await provider.selectOption(alternate.name);
  await enable();
  assert.equal(await limit.locator('option').count(),1);
  await page.getByText('Hold',{exact:true}).click();
  assert.ok(await allow.isHidden());
  await page.getByText('Now',{exact:true}).click();
  await enable();
  state.tools=[tool];
  await include.check();
  await page.getByText(/input schemas for delivery_lookup/).waitFor();
  assert.ok(await review.isHidden());
  assert.ok(await allow.isHidden());
  await include.uncheck();
  await enable();
  await prompt.fill('Review service delays.');
  await enable();
  assert.doesNotMatch(await page.locator('.room-ask').innerText(),/late_tool/);
  assert.doesNotMatch(await page.evaluate(()=>JSON.stringify([...vrooms.drafts.values()])),
    /delivery_lookup|toolSearch|allowTool|toolCallLimit|sha256:|includeTools|saveToolMatches/);
  await btn('Close dialog').click();
  await btn('Ask model').click();
  assert.equal(await prompt.inputValue(),'Review service delays.');
  assert.ok(await allow.isHidden());
  assert.ok(await save.isHidden());
  assert.ok(await limit.isHidden());
  assert.ok(!await include.isChecked());
  await submit.click();
  await page.locator('.room-response').waitFor();
  assert.deepEqual(calls.filter(c=>c.tool==='vroom.generate').map(c=>c.args),[{
    id:room.id,revision:1,provider:alternate.name,requestId:room.tasks[0].id,prompt:'Review service delays.'}]);
  assert.deepEqual(reads,reads.map(()=>read));
  assert.deepEqual(edits,[]);
});

test('model tool discovery defaults to two calls and drops reviewed names on provider revocation',async t=>{
  const {page,room,btn,state,product,calls}=await toolRoom(t,false,[{...discoveryProvider,maxToolCalls:2}]);
  const {review,allow}=discoveryFields(page,btn);
  const names=['a'.repeat(64),...Array.from({length:30},(_,n)=>'find_'+n)];
  state.read=result=>{result.toolSearch={names,digest:discoveryOffer.digest}};
  const ask=async()=>{
    await btn('Ask model').click();
    await page.locator('#vroom-prompt').fill('Review the delivery queue.');
    await review.click();
    await page.getByText(/Available tools · .*find_29/).waitFor();
    await allow.check();
  };
  await ask();
  await btn('Generate response').click();
  await page.locator('.room-response').waitFor();
  await ask();
  product.providers=[modelProviders[0]];
  await page.evaluate(()=>refresh(active,true));
  await page.locator('dialog[open]').waitFor({state:'hidden'});
  assert.doesNotMatch(await page.locator('body').textContent(),/find_29/);
  await btn('Ask model').click();
  assert.ok(await review.isHidden());
  assert.deepEqual(calls.filter(c=>c.tool==='vroom.generate').map(c=>c.args),[{
    id:room.id,revision:1,provider:discoveryProvider.name,requestId:room.tasks[0].id,
    prompt:'Review the delivery queue.',allowToolSearch:true,toolSearchDigest:discoveryOffer.digest,
    includeTools:true,allowToolCalls:true,toolCallLimit:2}]);
});

test('model tool discovery invalidates approval on an alias-only refresh',async t=>{
  const {page,btn,state,tool,product,calls,reads}=await toolRoom(t,false,[discoveryProvider]);
  const {review,allow,limit,saved}=discoveryFields(page,btn);
  const agent=product.capabilities.agents[0];
  agent.skills.push({name:'find',tools:['context.query']});
  const refreshScope=()=>page.evaluate(()=>refresh(active,true));
  await refreshScope();
  state.read=result=>{
    result.toolSearch={names:agent.skills.map(skill=>skill.name),digest:digest(agent.skills.length===2?'b':'c')};
    if(result.toolSearch.names.includes(tool.name)) {
      result.tools=[tool];
      result.catalogReads=[tool.name];
      result.toolSearch.withSaved={names:[tool.name],digest:digest('f')};
    }
  };
  const prompt=page.locator('#vroom-prompt');
  await btn('Ask model').click();
  await prompt.fill('Review service coverage.');
  await review.click();
  await page.getByText('Available tools · delivery_lookup, find',{exact:false}).waitFor();
  await allow.check();
  await limit.selectOption('3');
  await saved.check();
  await refreshScope();
  assert.ok(await allow.isChecked());
  assert.ok(await saved.isChecked());
  // Keep the same provider, account, operation permissions and room revision.
  agent.skills=agent.skills.filter(skill=>skill.name!==tool.name);
  await refreshScope();
  await page.locator('dialog[open]').waitFor({state:'hidden'});
  assert.doesNotMatch(await page.locator('dialog').textContent(),/delivery_lookup/);
  await btn('Ask model').click();
  assert.equal(await prompt.inputValue(),'Review service coverage.');
  assert.ok(await allow.isHidden());
  assert.ok(await limit.isHidden());
  await review.click();
  await page.getByText('Available tools · find.',{exact:false}).waitFor();
  assert.ok(!await allow.isChecked());
  await allow.check();
  assert.ok(await saved.isHidden());
  assert.equal(reads.length,2);
  assert.ok(!calls.some(c=>c.tool==='vroom.generate'));
});

test('model tool discovery can save matches only with fresh approval for the reviewed settings',async t=>{
  const {page,room,btn,state,calls,edits}=await toolRoom(t,false,[discoveryProvider]);
  const {review,allow,save,saved}=discoveryFields(page,btn);
  state.tools=combinedOffer.names.map(name=>({name}));
  state.catalogReads=combinedOffer.names;
  state.read=result=>{result.toolSearch={...discoveryOffer,withSaved:combinedOffer}};
  await btn('Ask model').click();
  await page.locator('#vroom-prompt').fill('Review depot coverage.');
  await review.click();
  await allow.check();
  await save.check();
  await allow.uncheck();
  assert.ok(await save.isHidden());
  await allow.check();
  assert.ok(!await save.isChecked());
  await save.check();
  await review.click();
  await allow.waitFor();
  assert.ok(!await allow.isChecked());
  await allow.check();
  assert.ok(!await save.isChecked());
  await save.check();
  assert.ok(!await saved.isChecked());
  await saved.check();
  await saved.uncheck();
  assert.ok(await save.isChecked());
  await save.uncheck();
  await btn('Generate response').click();
  await page.locator('.room-response').waitFor();
  assert.deepEqual(calls.filter(c=>c.tool==='vroom.generate').map(c=>c.args),[{
    id:room.id,revision:1,provider:discoveryProvider.name,requestId:room.tasks[0].id,
    prompt:'Review depot coverage.',allowToolSearch:true,toolSearchDigest:discoveryOffer.digest,
    includeTools:true,allowToolCalls:true,toolCallLimit:2}]);
  assert.deepEqual(edits,[]);
});

test('model tool discovery excludes inconsistent saved offers without changing ordinary search',async t=>{
  const {page,room,btn,state,calls}=await toolRoom(t,false,[discoveryProvider]);
  const {review,allow,saved}=discoveryFields(page,btn);
  state.tools=[{name:'delivery_lookup'},{name:'private_note'},{name:'find'}];
  state.catalogReads=combinedOffer.names;
  await btn('Ask model').click();
  await page.locator('#vroom-prompt').fill('Review shipping options.');
  for(const [withSaved,patch] of [
    [undefined],[null],[{}],
    ...[null,[],['find'],['delivery_lookup','delivery_lookup'],['find','delivery_lookup'],['private_note'],
      ['delivery_lookup','find','get-record']].map(names=>[{...combinedOffer,names}]),
    ...[null,discoveryOffer.digest,digest('F'),digest('f')+'0'].map(digest=>[{...combinedOffer,digest}]),
    [combinedOffer,{catalogReads:null}],[combinedOffer,{catalogReads:['delivery_lookup']}],
    [combinedOffer,{catalogReads:['delivery_lookup','find','unknown']}],
    [combinedOffer,{catalogReads:['delivery_lookup','find','find']}],
    [combinedOffer,{tools:[...state.tools,{name:'find'}]}],
    [combinedOffer,{tools:[{name:'find'}]}],
  ]) {
    state.read=result=>Object.assign(result,{toolSearch:{...discoveryOffer,withSaved}},patch);
    await review.click();
    await allow.check();
    assert.ok(await saved.isHidden());
    assert.doesNotMatch(await page.locator('.room-ask').innerText(),/private_note|Available from the first call/);
  }
  await btn('Generate response').click();
  await page.locator('.room-response').waitFor();
  assert.deepEqual(calls.filter(c=>c.tool==='vroom.generate').map(c=>c.args),[{
    id:room.id,revision:1,provider:discoveryProvider.name,requestId:room.tasks[0].id,
    prompt:'Review shipping options.',allowToolSearch:true,toolSearchDigest:discoveryOffer.digest,
    includeTools:true,allowToolCalls:true,toolCallLimit:2}]);
});

test('model tool discovery reviews saved aliases separately on each prompt and each edit',async t=>{
  const {page,room,btn,state,calls,edits}=await toolRoom(t,false,[discoveryProvider]);
  const {review,allow,limit,saved,save,include}=discoveryFields(page,btn);
  const prompt=page.locator('#vroom-prompt');
  state.tools=[{name:'delivery_lookup'},{name:'private_note'},{name:'find'}];
  state.catalogReads=combinedOffer.names;
  state.read=result=>{result.toolSearch={...discoveryOffer,withSaved:combinedOffer}};
  const enable=async()=>{
    await review.click();
    await allow.waitFor();
    assert.ok(await saved.isHidden());
    await allow.check();
    assert.ok(!await saved.isChecked());
    assert.ok(await saved.getAttribute('aria-describedby'));
    await page.getByText('Available from the first call · delivery_lookup, find',{exact:true}).waitFor();
    assert.doesNotMatch(await page.locator('.room-ask').innerText(),/private_note/);
    await saved.check();
    assert.ok(!await include.isChecked());
    assert.ok(!await save.isChecked());
  };
  await btn('Ask model').click();
  await prompt.fill('Compare delivery times.');
  await enable();
  await save.check();
  await limit.selectOption('3');
  assert.ok(!await saved.isChecked());
  assert.ok(!await save.isChecked());
  await saved.check();
  await allow.uncheck();
  assert.ok(await saved.isHidden());
  await allow.check();
  assert.ok(!await saved.isChecked());
  await saved.check();
  await prompt.fill('Check delivery times.');
  assert.ok(await saved.isHidden());
  await enable();
  assert.doesNotMatch(await page.evaluate(()=>JSON.stringify([...vrooms.drafts.values()])),
    /delivery_lookup|toolSearch|allowTool|sha256:|includeTools|includeSavedTools|saveToolMatches/);
  await btn('Close dialog').click();
  await btn('Ask model').click();
  assert.ok(await saved.isHidden());
  await enable();
  await save.check();
  await save.uncheck();
  assert.ok(await saved.isChecked());
  await btn('Generate response').click();
  await page.locator('.room-response').waitFor();
  assert.deepEqual(calls.filter(c=>c.tool==='vroom.generate').map(c=>c.args),[{
    id:room.id,revision:1,provider:discoveryProvider.name,requestId:room.tasks[0].id,
    prompt:'Check delivery times.',allowToolSearch:true,toolSearchDigest:combinedOffer.digest,
    includeSavedTools:true,includeTools:true,allowToolCalls:true,toolCallLimit:2}]);
  assert.deepEqual(edits,[]);
});

async function mobileDiscovery(t,tools=[],withSaved) {
  const f=await filePrompt(t,true,[discoveryProvider]);
  const {page,room}=f;
  const reads=[];
  await page.route(origin+'/api',async route=>{
    const {tool,args}=route.request().postDataJSON();
    if(tool!=='vroom.read'||!args.toolSetting) return route.fallback();
    reads.push(args);
    return route.fulfill({json:{id:room.id,revision:room.revision,tools,
      catalogReads:withSaved?.names,toolSearch:{...discoveryOffer,withSaved}}});
  });
  return {...f,reads};
}

test('mobile model tool discovery can share and save independently under one call limit',async t=>{
  const {page,room,btn,load,pick,prompt,review,packets,generate,refs,submit}=
    await mobileDiscovery(t,combinedOffer.names.map(name=>({name})),combinedOffer);
  const {review:inspect,allow,limit,saved,save}=discoveryFields(page,btn);
  const text='Compare depot coverage and find related tools.';
  await btn('Ask model').tap();
  await prompt.fill(text);
  await inspect.tap();
  await allow.tap();
  await saved.tap();
  await save.tap();
  await saved.tap();
  assert.ok(await save.isChecked());
  await saved.tap();
  for(const width of [320,390]) {
    await page.setViewportSize({width,height:844});
    assert.ok(await page.locator('dialog[open],.room-ask,.room-attachments').evaluateAll(
      els=>els.length>=3&&els.every(el=>el.scrollWidth<=el.clientWidth)));
  }
  await saved.scrollIntoViewIfNeeded();
  await wakeCapture(page,'Phone-saved-discovery');
  await load();
  await pick(0);
  assert.ok(await saved.isHidden());
  await inspect.tap();
  await allow.tap();
  await limit.selectOption('3');
  assert.ok(!await saved.isChecked());
  assert.ok(!await save.isChecked());
  await saved.tap();
  await save.tap();
  const revision=room.revision,attachments=refs(0);
  await review();
  assert.deepEqual(packets.map(r=>r.args),[{id:room.id,revision,attachments}]);
  await submit.tap();
  await page.locator('.room-response').waitFor();
  assert.deepEqual(generate(),[{id:room.id,revision,requestId:room.tasks[0].id,prompt:text,
    provider:discoveryProvider.name,attachments,allowToolSearch:true,toolSearchDigest:combinedOffer.digest,
    includeTools:true,allowToolCalls:true,toolCallLimit:3,includeSavedTools:true,saveToolMatches:true}]);
  await btn('Ask model').tap();
  assert.ok(await saved.isHidden());
  await inspect.tap();
  await allow.tap();
  assert.ok(!await saved.isChecked());
  assert.ok(!await save.isChecked());
});

test('mobile model tool discovery shares one limit without saved tools or private preview fields',async t=>{
  const {page,room,btn,load,pick,prompt,review,packets,generate,refs,submit,reads}=await mobileDiscovery(t);
  const {review:inspect,allow,limit,include}=discoveryFields(page,btn);
  const text='Find the latest delivery records for each depot.';
  await btn('Ask model').tap();
  await prompt.fill(text);
  assert.deepEqual(reads,[]);
  await inspect.tap();
  await page.getByText(/find, delivery_lookup, get-record.*share one limit/).waitFor();
  assert.ok(!await allow.isChecked());
  await allow.tap();
  assert.ok(!await include.isChecked());
  assert.deepEqual(await limit.locator('option').evaluateAll(rows=>rows.map(row=>row.value)),['2','3','4']);
  await limit.selectOption('3');
  for(const width of [320,390]) {
    await page.setViewportSize({width,height:844});
    assert.ok(await page.locator('dialog[open],.room-ask,.room-attachments').evaluateAll(
      els=>els.length>=3&&els.every(el=>el.scrollWidth<=el.clientWidth)));
  }
  await limit.scrollIntoViewIfNeeded();
  await wakeCapture(page,'Phone-tool-discovery');
  await load();
  await pick(0);
  assert.ok(await allow.isHidden());
  await inspect.tap();
  await allow.tap();
  assert.equal(await limit.inputValue(),'2');
  await limit.selectOption('3');
  const revision=room.revision,attachments=refs(0);
  await review();
  assert.deepEqual(packets.map(r=>r.args),[{id:room.id,revision,attachments}]);
  await submit.tap();
  await page.locator('.room-response').waitFor();
  assert.deepEqual(generate(),[{id:room.id,revision,requestId:room.tasks[0].id,prompt:text,
    provider:discoveryProvider.name,attachments,allowToolSearch:true,toolSearchDigest:discoveryOffer.digest,
    includeTools:true,allowToolCalls:true,toolCallLimit:3}]);
  assert.deepEqual(reads,[{id:room.id,toolSetting:true},{id:room.id,toolSetting:true}]);
});

test('mobile model tool discovery can save matches for one generation, never during preview',async t=>{
  const {page,room,btn,load,pick,prompt,review,packets,generate,refs,submit,add}=
    await mobileDiscovery(t,[{name:'find'}]);
  const {review:inspect,allow,limit,save}=discoveryFields(page,btn);
  const text='Find delivery tools for the operations review.';
  await btn('Ask model').tap();
  await prompt.fill(text);
  const enable=async()=>{
    await inspect.tap();
    await allow.tap();
    await limit.selectOption('3');
    assert.ok(!await save.isChecked());
    await save.tap();
    assert.ok(await save.isChecked());
  };
  await enable();
  const note=page.getByText(/saved privately in this Vroom as they load.*requires your approval/);
  await note.scrollIntoViewIfNeeded();
  assert.ok(await page.locator('.room-ask').evaluate(el=>el.scrollWidth<=el.clientWidth));
  await wakeCapture(page,'Phone-save-matches');
  await load();
  await pick(0);
  assert.ok(await save.isHidden());
  await enable();
  const revision=room.revision,attachments=refs(0);
  await review();
  assert.deepEqual(packets.map(r=>r.args),[{id:room.id,revision,attachments}]);
  assert.deepEqual(generate(),[]);
  await submit.tap();
  await page.locator('.room-response').waitFor();
  const requestId=room.tasks[0].id;
  assert.deepEqual(generate(),[{id:room.id,revision,requestId,prompt:text,provider:discoveryProvider.name,
    attachments,includeTools:true,allowToolCalls:true,toolCallLimit:3,allowToolSearch:true,
    toolSearchDigest:discoveryOffer.digest,saveToolMatches:true}]);
  add(room,{action:'tool_load',taskId:requestId,target:'private_alias'});
  await btn('Refresh').tap();
  await page.getByText('Loaded matching tools',{exact:true}).waitFor();
  assert.doesNotMatch(await page.locator('body').innerText(),/private_alias|delivery_lookup/);
  await btn('Ask model').tap();
  assert.ok(await save.isHidden());
  await inspect.tap();
  await allow.tap();
  assert.ok(!await save.isChecked());
});

async function modelPanel(t,mobile=true,providers=[...modelProviders]) {
  const f=await openVroom(t,mobile,providers);
  const {page,btn,room,calls}=f;
  const layout=await dashboardPreferences(page);
  await btn('Dashboard').click();
  const host=page.locator('#dashboard-host');
  const chat=host.getByLabel('Dashboard command');
  const command=async text=>{await chat.fill(text);await chat.press('Enter')};
  const panel='room:dispatch:'+room.id;
  await host.locator('.tile').first().waitFor();
  await command('select Queue reliability');
  await layout.tile(panel).waitFor();
  const writes=()=>calls.filter(r=>r.args.action==='set_provider');
  const list=async()=>{
    const results=host.locator('.log .reply').filter({hasText:/Default provider ·/});
    const before=await results.count();
    await command('/model');
    await results.nth(before).waitFor();
    return results.nth(before).innerText();
  };
  return {...f,chat,command,host,layout,writes,list};
}

test('Vroom provider menu binds mobile search numbers to the reviewed subset',async t=>{
  const {room,command,writes,host,calls}=await modelPanel(t);
  room.modelMatches=[{provider:'worker.operations'}];
  await command('/model find OPs/4.1');
  const reply=host.locator('.log .reply').filter({hasText:'1. worker.operations'});
  await reply.waitFor();
  assert.doesNotMatch(await reply.innerText(),/worker.summary/);
  assert.deepEqual(calls.at(-1).args,{id:room.id,providerSetting:true,query:'OPs/4.1'});
  await command('model 1');
  await host.getByText(/Set worker.operations as the default/).waitFor();
  assert.equal(writes().length,0);
  await command('model confirm');
  await host.getByText('Default provider saved for new prompts.').waitFor();
  assert.deepEqual(writes().map(w=>w.args.provider),['worker.operations']);
});

test('Vroom provider menu clears proposals on empty or duplicate search results',async t=>{
  const {room,command,writes,host,list}=await modelPanel(t,false);
  await list();
  await command('model 1');
  await host.getByText(/Set worker.summary as the default/).waitFor();
  room.modelMatches=[];
  await command('/model find nothing');
  await host.getByText(/No matching models/).waitFor();
  await command('model confirm');
  assert.deepEqual(writes(),[]);
  room.modelMatches=[{provider:'worker.summary'},{provider:'worker.summary'}];
  await command('/model find summary');
  await host.getByText(/Provider list unavailable or changed/).waitFor();
  assert.deepEqual(writes(),[]);
});

test('Vroom provider menu saves a shared choice only after explicit mobile confirmation',async t=>{
  const {page,room,command,list,writes,host,btn,calls,layout}=await modelPanel(t);
  assert.match(await list(),/Default provider · None[\s\S]*1\. worker.summary[\s\S]*2\. worker.operations/);
  assert.deepEqual(calls.at(-1),{tool:'vroom.read',product:'dispatch',args:{id:room.id,providerSetting:true}});
  await command('model 2');
  await host.getByText(/Set worker.operations as the default for Dispatch · Queue reliability/).waitFor();
  assert.equal(writes().length,0);
  await command('model confirm');
  await host.getByText('Default provider saved for new prompts.').waitFor();
  const {requestId}=writes()[0].args;
  assert.deepEqual(writes(),[{tool:'vroom.write',product:'dispatch',
    args:{id:room.id,revision:1,action:'set_provider',provider:'worker.operations',requestId}}]);
  assert.equal(layout.requests.filter(r=>r.tool==='dashboard.save').length,0);
  assert.match(await list(),/Default provider · worker.operations/);
  await command('open');
  await btn('Ask model').click();
  assert.equal(await page.locator('#vroom-provider').inputValue(),'worker.operations');
  await page.getByText(/Vroom default · worker.operations/).waitFor();
  assert.equal(room.messageCount,0);
  assert.equal(room.tasks.length,0);
  assert.ok(!calls.some(c=>c.tool==='vroom.generate'));
});

test('Vroom provider menu rejects missing lists, invalid numbers, canceled and switched proposals',async t=>{
  const {command,list,writes,chat,host}=await modelPanel(t);
  await command('model 2');
  await command('model confirm');
  for(const invalid of ['model 0','model 3','model -1','model 1 anything','model 4294967297','model clear now']) {
    await list();
    await command(invalid);
    await command('model confirm');
  }
  await list();
  await command('model 2');
  await command('model cancel');
  await command('model confirm');
  await list();
  await command('model 1');
  await chat.press('Alt+ArrowRight');
  await chat.press('Alt+ArrowLeft');
  await command('model confirm');
  await host.getByText(/Type model to list providers/).last().waitFor();
  assert.deepEqual(writes(),[]);
});

test('Vroom provider menu invalidates a stale list on registry reorder and access loss',async t=>{
  const {page,command,list,writes,host,product,room,layout,calls}=await modelPanel(t,false);
  await list();
  await command('model 2');
  product.providers.reverse();
  await page.getByRole('button',{name:'Refresh',exact:true}).click();
  await host.getByText('Dashboard updated.').waitFor({state:'attached'});
  await command('model confirm');
  assert.match(await list(),/2\. worker.summary/);
  await command('model 1');
  const proposal=host.getByText(/Set worker.operations as the default/);
  await proposal.waitFor();
  product.permissions=product.permissions.filter(p=>p!=='vroom.generate');
  await page.getByRole('button',{name:'Refresh',exact:true}).click();
  // Revocation destroys the previous dashboard. Its replacement exposes
  // the composer before dashboard.read has restored the tiles.
  await proposal.waitFor({state:'detached'});
  await host.locator('.tile').first().waitFor();
  await command('model confirm');
  const denied=host.getByText(/Select a Vroom panel with model access/);
  await denied.waitFor();
  // A remount may select the product tile. Recheck the actual room too.
  await command('select Queue reliability');
  assert.equal(await layout.tile('room:dispatch:'+room.id).getAttribute('aria-pressed'),'true');
  const reads=calls.filter(r=>r.args.providerSetting).length;
  await command('/model');
  await denied.nth(1).waitFor();
  assert.equal(calls.filter(r=>r.args.providerSetting).length,reads);
  assert.equal(await host.getByText(/worker.operations|worker.summary/).count(),0);
  assert.deepEqual(writes(),[]);
});

test('Vroom provider menu clears explicitly on desktop and preserves the model in an existing draft',async t=>{
  const {page,command,room,host,btn,list,writes}=await modelPanel(t,false);
  await list();
  await command('model 2');
  await command('model confirm');
  await host.getByText('Default provider saved for new prompts.').waitFor();
  await command('open');
  await btn('Open Vroom').click();
  await btn('Ask model').click();
  const input=page.locator('#vroom-prompt');
  await input.fill('Existing private draft');
  await page.keyboard.press('Escape');
  await btn('Dashboard').click();
  await host.locator('.tile').first().waitFor();
  await command('select Queue reliability');
  await list();
  await command('model clear');
  assert.equal(writes().length,1);
  await command('model confirm');
  await host.getByText('Default provider cleared.').waitFor();
  assert.equal(writes()[1].args.provider,'');
  assert.equal(room.defaultProvider,undefined);
  await command('open');
  await btn('Open Vroom').click();
  await btn('Ask model').click();
  assert.equal(await input.inputValue(),'Existing private draft');
  assert.equal(await page.locator('#vroom-provider').inputValue(),'worker.operations');
});

test('Vroom provider menu cannot redirect a revoked default to the only available worker',async t=>{
  const {page,command,room,btn,product,list,host}=await modelPanel(t);
  room.providerUnavailable=true;
  product.providers.splice(1,1);
  await page.evaluate(()=>document.dispatchEvent(new Event('visibilitychange')));
  await host.getByText('Dashboard updated.').waitFor({state:'attached'});
  assert.match(await list(),/Default provider · Unavailable/);
  await command('open');
  await btn('Ask model').click();
  await page.getByText(/saved provider is unavailable/).waitFor();
  assert.equal(await page.locator('#vroom-provider').inputValue(),'');
  await page.locator('#vroom-prompt').fill('No fallback');
  await btn('Generate response').click();
  assert.equal(room.tasks.length,0);
});

test('Vroom provider menu binds the reviewed revision and never automatically retries a conflict',async t=>{
  const {room,host,command,list,add,writes}=await modelPanel(t);
  await list();
  await command('model 1');
  add(room,{action:'rename',title:'Edited by a colleague'});
  await command('model confirm');
  await host.getByText('Change unconfirmed. Type model to check the current default.').waitFor();
  assert.equal(writes().length,1);
  assert.equal(writes()[0].args.revision,1);
  assert.equal(room.defaultProvider,undefined);
  assert.match(await list(),/Edited by a colleague · Revision 2/);
});

const modelA='org/Atlas:7b@Q4', modelB='org/atlas:7b@Q4';
const multiProvider=()=>({...modelProviders[0],modelIds:[modelA,modelB]});
const optionA='worker.summary / '+modelA, optionB='worker.summary / '+modelB;

test('Vroom provider menu validates exact filtered IDs and denies unlisted names',async t=>{
  const {room,command,writes,host}=await modelPanel(t,true,[multiProvider()]);
  room.modelMatches=[{provider:'worker.summary',modelId:modelB}];
  await command('/model find Atlas:7b@Q4');
  await host.getByText('1. '+optionB,{exact:false}).waitFor();
  await command('model 1');
  await host.getByText('Set '+optionB+' as the default',{exact:false}).waitFor();
  room.modelMatches=[{provider:'worker.summary',modelId:'not-offered'}];
  await command('/model find other');
  await host.getByText(/Provider list unavailable or changed/).waitFor();
  assert.equal(await host.getByText(/not-offered/).count(),0);
  await command('model confirm');
  assert.deepEqual(writes(),[]);
});

test('Vroom model IDs bind a reviewed menu number and preselect the exact case-sensitive model',async t=>{
  const {page,room,product,command,list,writes,host,btn,calls}=await modelPanel(t,true,[multiProvider(),modelProviders[1]]);
  const listRows=async()=> (await list()).split('\n').slice(1,5);
  assert.deepEqual(await listRows(),['Default provider · None','1. '+optionA,'2. '+optionB,'3. worker.operations']);
  await command('model 2');
  await host.getByText('Set '+optionB+' as the default',{exact:false}).waitFor();
  product.providers[0].modelIds.reverse();
  await page.evaluate(()=>document.dispatchEvent(new Event('visibilitychange')));
  await host.getByText('Dashboard updated.').waitFor({state:'attached'});
  await command('model confirm');
  assert.deepEqual(writes(),[]);
  assert.deepEqual(await listRows(),['Default provider · None','1. '+optionB,'2. '+optionA,'3. worker.operations']);
  await command('model 1');
  await command('model confirm');
  await host.getByText('Default provider saved for new prompts.').waitFor();
  assert.deepEqual(writes()[0].args,{id:room.id,revision:1,action:'set_provider',provider:'worker.summary',
    modelId:modelB,requestId:writes()[0].args.requestId});
  assert.equal((await listRows())[0],'Default provider · '+optionB);
  await command('open');
  await btn('Ask model').click();
  const picker=page.locator('#vroom-provider');
  assert.deepEqual(await picker.locator('option').allTextContents(),['Choose a provider',optionB,optionA,'worker.operations']);
  assert.equal(await picker.inputValue(),optionB);
  await page.getByText('Vroom default · '+optionB,{exact:false}).waitFor();
  await picker.selectOption(optionA);
  await page.locator('#vroom-prompt').fill('Check only this model.');
  await btn('Generate response').click();
  await page.locator('.room-response').waitFor();
  assert.deepEqual(calls.filter(c=>c.tool==='vroom.generate').map(c=>c.args),[{id:room.id,revision:2,
    requestId:room.tasks[0].id,provider:'worker.summary',modelId:modelA,prompt:'Check only this model.'}]);
  await page.getByText('Model · '+optionA,{exact:true}).waitFor();
  assert.equal(room.defaultModelId,modelB);
  await btn('Dashboard').click();
  await host.locator('.tile').first().waitFor();
  await command('select Queue reliability');
  await list();
  await command('model clear');
  await command('model confirm');
  await host.getByText('Default provider cleared.').waitFor();
  assert.deepEqual(writes()[1].args,{id:room.id,revision:4,action:'set_provider',provider:'',requestId:writes()[1].args.requestId});
  assert.equal(room.defaultModelId,undefined);
});

test('Vroom model IDs keep a draft across reordering and block a revoked ID even with a valid default',async t=>{
  const {page,room,product,btn,calls}=await openVroom(t,false,[multiProvider()]);
  const picker=page.locator('#vroom-provider'), prompt=page.locator('#vroom-prompt');
  await btn('Ask model').click();
  assert.equal(await picker.inputValue(),'');
  await picker.selectOption(optionA);
  await prompt.fill('Do not redirect this draft.');
  room.defaultProvider='worker.summary';
  room.defaultModelId=modelB;
  product.providers[0].modelIds.reverse();
  const refresh=async()=>{
    await page.evaluate(()=>document.dispatchEvent(new Event('visibilitychange')));
    await picker.waitFor({state:'detached'});
    await btn('Ask model').click();
    assert.equal(await prompt.inputValue(),'Do not redirect this draft.');
  };
  await refresh();
  assert.equal(await picker.inputValue(),optionA);
  product.providers[0].modelIds=[modelB];
  await refresh();
  await page.getByText('Vroom default · '+optionB,{exact:false}).waitFor();
  assert.equal(await picker.inputValue(),'');
  assert.equal(await picker.locator('option').count(),2);
  await btn('Generate response').click();
  assert.equal(calls.filter(c=>c.tool==='vroom.generate').length,0);
  await picker.selectOption(optionB);
  await btn('Generate response').click();
  await page.locator('.room-response').waitFor();
  assert.equal(room.tasks[0].modelId,modelB);
});

test('Vroom model IDs keep queued follow-ups on the parent model and deny revoked task controls',async t=>{
  const fixture=await openVroom(t,false,[multiProvider()]);
  const {page,room,btn,calls,product,add}=fixture;
  room.defaultProvider='worker.summary';
  room.defaultModelId=modelA;
  const previous=scheduleRetry(fixture,Date.now(),60000);
  previous.modelId=modelB;
  await btn('Refresh').click();
  await btn('Queue follow-up').click();
  const picker=page.locator('#vroom-provider'), prompt=page.locator('#vroom-prompt');
  assert.ok(await picker.isDisabled());
  assert.equal(await picker.inputValue(),optionB);
  await prompt.fill('Follow the original model.');
  await picker.evaluate((el,value)=>{el.value=value},optionA);
  await page.locator('dialog').getByRole('button',{name:'Queue follow-up'}).click();
  await page.getByText('Queued follow-up',{exact:true}).waitFor();
  assert.deepEqual(calls.filter(c=>c.tool==='vroom.generate').map(c=>c.args),[{id:room.id,revision:4,
    requestId:room.tasks[1].id,provider:previous.provider,modelId:modelB,prompt:'Follow the original model.',afterTaskId:previous.id}]);
  await btn('Queue follow-up').click();
  await prompt.fill('Keep privately when unavailable.');
  product.providers[0].modelIds=[modelA];
  const held={id:randomUUID(),actor:previous.actor,kind:'generation',provider:previous.provider,modelId:modelB,
    status:'sleeping',attempt:0,waitForRelease:true,prompt:'Held for approval'};
  room.tasks.push(held);
  add(room,{action:'hold',taskId:held.id,provider:held.provider,waitForRelease:true});
  await page.evaluate(()=>document.dispatchEvent(new Event('visibilitychange')));
  await picker.waitFor({state:'detached'});
  await page.getByText('Unsent follow-up',{exact:true}).click();
  await page.getByText('Keep privately when unavailable.',{exact:true}).waitFor();
  for(const action of ['Resume generation','Queue follow-up','Release prompt']) assert.equal(await btn(action).count(),0);
  assert.equal(await btn('Abort generation').count(),2);
  assert.ok(!calls.some(c=>c.tool==='vroom.run'));
});

test('Vroom model IDs reject a stored default missing its ID and a follow-up draft with a changed parent ID',async t=>{
  const fixture=await openVroom(t,false,[{...multiProvider(),modelIds:[modelA]}]);
  const {page,room,product,btn,calls}=fixture;
  const previous=scheduleRetry(fixture,Date.now(),60000);
  previous.modelId=modelA;
  room.defaultProvider=previous.provider;
  await btn('Refresh').click();
  await btn('Queue follow-up').waitFor();
  await btn('Ask model').click();
  await page.getByText(/saved provider is unavailable/).waitFor();
  assert.equal(await page.locator('#vroom-provider').inputValue(),'');
  await btn('Close dialog').click();
  await btn('Queue follow-up').click();
  await page.locator('#vroom-prompt').fill('Keep the exact target.');
  product.providers[0].modelIds.push(modelB);
  previous.modelId=modelB;
  await page.evaluate(()=>document.dispatchEvent(new Event('visibilitychange')));
  await page.locator('#vroom-provider').waitFor({state:'detached'});
  await btn('Queue follow-up').click();
  await page.getByText('Follow-up unavailable',{exact:true}).waitFor();
  await page.getByText('Keep the exact target.',{exact:true}).waitFor();
  assert.ok(!calls.some(c=>c.tool==='vroom.generate'));
});

test('Vroom model IDs recheck a redacted default when its approval returns at the same revision',async t=>{
  const {page,room,product,command,list,btn,calls}=await modelPanel(t,true,[{...multiProvider(),modelIds:[modelA]}]);
  room.providerUnavailable=true;
  assert.match(await list(),/Default provider · Unavailable/);
  await command('open');
  await btn('Ask model').click();
  const picker=page.locator('#vroom-provider');
  assert.equal(await picker.inputValue(),'');
  const revision=room.revision;
  product.providers[0].modelIds.push(modelB);
  delete room.providerUnavailable;
  room.defaultProvider='worker.summary';
  room.defaultModelId=modelB;
  const reads=()=>calls.filter(c=>c.tool==='vroom.read' && !c.args.providerSetting).length;
  const before=reads();
  await page.evaluate(()=>document.dispatchEvent(new Event('visibilitychange')));
  await picker.waitFor({state:'detached'});
  await btn('Ask model').click();
  assert.equal(await picker.inputValue(),optionB);
  assert.equal(room.revision,revision);
  assert.equal(reads(),before+1);
  assert.ok(!calls.some(c=>c.tool==='vroom.generate'));
});

const thinkingProvider=()=>({...multiProvider(),thinkingLevels:{[modelA]:['off'],[modelB]:['off','high']}});

for (const mobile of [true,false]) test('automatic model suggestion and cache review on '+(mobile?'mobile':'desktop'),async t=>{
  const {page,room,calls,command,list,btn,writes}=await modelPanel(t,mobile,[thinkingProvider(),modelProviders[1]]);
  room.suggestedModel={provider:'worker.summary',modelId:modelB,thinkingLevel:'medium',runThinkingLevel:'high'};
  room.suggestionSource=mobile?'catalog':'policy';
  room.promptCaches={'worker.summary':{retention:'long',warm:true,models:{[modelB]:{ttlMs:3600000,refreshAfterMs:3240000}}}};
  const menu=await list();
  assert.ok(menu.includes(mobile?'None · Suggested · '+optionB:'None · Product default · '+optionB));
  assert.ok(menu.includes('Prompt cache · long · 3600 s · Warming allowed'));
  await command('open');
  if (!mobile)await btn('Open Vroom').click();
  await btn('Ask model').click();
  const provider=page.locator('#vroom-provider');
  assert.equal(await provider.inputValue(),optionB);
  assert.equal(await page.locator('#vroom-thinking-level').inputValue(),'medium');
  assert.match(await page.locator('.room-ask').innerText(),/Prompt cache · long · 3600 s/);
  assert.deepEqual(writes(),[]);
  assert.equal(calls.filter(c=>c.tool==='vroom.generate').length,0);
  await provider.selectOption(optionA);
  assert.doesNotMatch(await page.locator('.room-ask').innerText(),/Prompt cache/);
  await page.locator('#vroom-prompt').fill('Review the launch.');
  await btn('Generate response').click();
  await page.locator('.room-response').waitFor();
  const sent=calls.find(c=>c.tool==='vroom.generate').args;
  assert.equal(sent.modelId,modelA);
  assert.equal(sent.runThinkingLevel,'off');
  assert.equal('promptCache' in sent,false);
  assert.equal(room.defaultProvider,undefined);
});

test('mobile thinking menu reviews requested and effective levels, remembers the request and clears both',async t=>{
  const {room,product,host,writes,command,list}=await modelPanel(t,true,[thinkingProvider(),modelProviders[1]]);
  const options=await list();
  assert.ok(options.includes('1. '+optionA+' · Supports off\n2. '+optionB+' · Supports off, high\n3. worker.operations\n'));
  await command('model 2');
  await host.getByText(/Thinking · requested medium · effective high/).waitFor();
  await command('model 1 minimal');
  await host.getByText(/Thinking · requested minimal · effective off/).waitFor();
  assert.deepEqual(writes(),[]);
  await command('model confirm');
  await host.getByText('Default provider saved for new prompts.').waitFor();
  assert.deepEqual(writes()[0].args,{id:room.id,revision:1,action:'set_provider',provider:'worker.summary',
    modelId:modelA,thinkingLevel:'minimal',runThinkingLevel:'off',requestId:writes()[0].args.requestId});
  assert.ok((await list()).includes('Default provider · '+optionA+' · Thinking · requested minimal · effective off'));
  await command('model 2');
  const secondProposal=host.getByText(/Thinking · requested minimal · effective high/);
  await secondProposal.waitFor();
  await command('model confirm');
  // Refresh clears the old log. Wait for it before matching the same save acknowledgement again.
  await secondProposal.waitFor({state:'detached'});
  await host.getByText('Default provider saved for new prompts.').waitFor();
  assert.deepEqual(writes()[1].args,{id:room.id,revision:2,action:'set_provider',provider:'worker.summary',
    modelId:modelB,thinkingLevel:'minimal',runThinkingLevel:'high',requestId:writes()[1].args.requestId});
  assert.ok((await list()).includes('Default provider · '+optionB+' · Thinking · requested minimal · effective high'));
  assert.doesNotMatch(JSON.stringify([product.vrooms,room.entries]),/thinkingLevel|runThinkingLevel/i);
  await command('model clear');
  await command('model confirm');
  await host.getByText('Default provider cleared.').waitFor();
  assert.deepEqual(writes()[2].args,{id:room.id,revision:3,action:'set_provider',provider:'',requestId:writes()[2].args.requestId});
  assert.equal(room.defaultThinkingLevel,undefined);
  assert.equal(room.defaultRunThinkingLevel,undefined);
});

test('desktop thinking menu refuses malformed commands and invalidates a proposal when offers change',async t=>{
  const namedOnly={name:'worker.named',modelIds:['named']};
  const {page,room,product,host,writes,command,list,btn}=await modelPanel(t,false,[thinkingProvider(),modelProviders[1],namedOnly]);
  for(const invalid of ['model 1 unknown','model 1 off extra','model clear medium','model 3 high','model 4 high']){
    await list();
    await command(invalid);
    await command('model confirm');
  }
  assert.deepEqual(writes(),[]);
  await list();
  await command('model 2 max');
  const proposal=host.getByText(/Thinking · requested max · effective high/);
  await proposal.waitFor();
  product.providers[0].thinkingLevels[modelB]=['off'];
  await btn('Refresh').click();
  await proposal.waitFor({state:'detached'});
  await command('model confirm');
  assert.deepEqual(writes(),[]);
  await list();
  await command('model 4');
  await command('model confirm');
  await host.getByText('Default provider saved for new prompts.').waitFor();
  assert.deepEqual(writes()[0].args,{id:room.id,revision:1,action:'set_provider',provider:'worker.named',
    modelId:'named',requestId:writes()[0].args.requestId});
  await command('open');
  await btn('Open Vroom').click();
  await btn('Ask model').click();
  assert.ok(await page.locator('#vroom-thinking-level').isHidden());
});

test('mobile thinking picker restores a draft and sends both requested and effective levels',async t=>{
  const {page,room,host,calls,command,list,btn}=await modelPanel(t,true,[thinkingProvider(),modelProviders[1]]);
  await list();
  await command('model 2 medium');
  await command('model confirm');
  await host.getByText('Default provider saved for new prompts.').waitFor();
  await command('open');
  await btn('Ask model').click();
  const level=page.getByLabel('Thinking level',{exact:true}), provider=page.locator('#vroom-provider');
  const note=page.locator('#vroom-thinking-preview');
  assert.equal(await provider.inputValue(),optionB);
  assert.equal(await level.inputValue(),'medium');
  assert.deepEqual(await level.locator('option').allTextContents(),thinkingNames);
  assert.equal(await note.innerText(),'Thinking · requested medium · effective high · Supports off, high');
  await level.selectOption('off');
  assert.match(await note.innerText(),/requested off · effective off/);
  await level.selectOption('xhigh');
  await provider.selectOption(optionA);
  assert.match(await note.innerText(),/requested xhigh · effective off/);
  await provider.selectOption('worker.operations');
  assert.ok(await level.isHidden());
  await provider.selectOption(optionB);
  assert.match(await note.innerText(),/requested xhigh · effective high/);
  await page.locator('#vroom-prompt').fill('Review this queue.');
  await btn('Close dialog').click();
  await btn('Ask model').click();
  assert.equal(await level.inputValue(),'xhigh');
  assert.equal(await page.locator('#vroom-prompt').inputValue(),'Review this queue.');
  assert.ok(await page.locator('dialog').evaluate(el=>el.scrollWidth<=el.clientWidth));
  await btn('Generate response').click();
  await page.locator('.room-response').waitFor();
  assert.deepEqual(calls.filter(c=>c.tool==='vroom.generate').map(c=>c.args),[{id:room.id,revision:2,
    requestId:room.tasks[0].id,provider:'worker.summary',modelId:modelB,thinkingLevel:'xhigh',runThinkingLevel:'high',
    prompt:'Review this queue.'}]);
  await page.locator('.room-task').getByText(/Thinking · requested xhigh · effective high/).waitFor();
  assert.equal(room.defaultThinkingLevel,'medium');
});

test('desktop thinking picker refuses a draft with a stale effective level and keeps legacy calls unchanged',async t=>{
  const {page,product,calls,room,btn}=await openVroom(t,false,[thinkingProvider(),modelProviders[1]]);
  const level=page.locator('#vroom-thinking-level'),provider=page.locator('#vroom-provider');
  await btn('Ask model').click();
  await provider.selectOption(optionB);
  assert.equal(await level.inputValue(),'medium');
  await page.locator('#vroom-prompt').fill('Keep my prompt.');
  product.providers[0].thinkingLevels[modelB]=['off','medium','high'];
  await page.evaluate(()=>document.dispatchEvent(new Event('visibilitychange')));
  await provider.waitFor({state:'detached'});
  await btn('Ask model').click();
  assert.equal(await provider.inputValue(),'');
  assert.equal(await page.locator('#vroom-prompt').inputValue(),'Keep my prompt.');
  await btn('Generate response').click();
  assert.ok(!calls.some(c=>c.tool==='vroom.generate'));
  await provider.selectOption(optionB);
  await page.locator('#vroom-thinking-preview').getByText(/requested medium · effective medium/).waitFor();
  await level.evaluate(el=>{el.value='high'});
  await btn('Generate response').click();
  await page.getByText('Review the provider and thinking level before submitting.').waitFor();
  assert.ok(!calls.some(c=>c.tool==='vroom.generate'));
  await provider.selectOption('worker.operations');
  await btn('Generate response').click();
  await page.locator('.room-response').waitFor();
  assert.deepEqual(calls.filter(c=>c.tool==='vroom.generate').map(c=>c.args),[{id:room.id,revision:1,
    requestId:room.tasks[0].id,provider:'worker.operations',prompt:'Keep my prompt.'}]);
});

test('thinking follow-ups bind both levels to the parent and lose controls after a changed offer',async t=>{
  const fixture=await openVroom(t,false,[thinkingProvider()]);
  const {page,room,btn,calls,product}=fixture;
  const parent=scheduleRetry(fixture,Date.now(),60000);
  Object.assign(parent,{modelId:modelB,thinkingLevel:'minimal',runThinkingLevel:'high'});
  await btn('Refresh').click();
  await btn('Queue follow-up').click();
  const level=page.locator('#vroom-thinking-level');
  assert.ok(await level.isDisabled());
  assert.equal(await level.inputValue(),'minimal');
  await page.locator('#vroom-prompt').fill('Same request.');
  await level.evaluate(el=>{el.value='off'});
  await page.locator('dialog').getByRole('button',{name:'Queue follow-up'}).click();
  await page.getByText('Queued follow-up',{exact:true}).waitFor();
  assert.deepEqual(calls.filter(c=>c.tool==='vroom.generate').map(c=>c.args),[{id:room.id,revision:4,
    requestId:room.tasks[1].id,provider:parent.provider,modelId:modelB,thinkingLevel:'minimal',runThinkingLevel:'high',
    prompt:'Same request.',afterTaskId:parent.id}]);
  await btn('Queue follow-up').click();
  await page.locator('#vroom-prompt').fill('Preserve without retargeting.');
  product.providers[0].thinkingLevels[modelB]=['off','medium','high'];
  await page.evaluate(()=>document.dispatchEvent(new Event('visibilitychange')));
  await level.waitFor({state:'detached'});
  await page.getByText('Unsent follow-up',{exact:true}).click();
  await page.getByText('Preserve without retargeting.',{exact:true}).waitFor();
  assert.equal(await btn('Resume generation').count(),0);
  assert.equal(await btn('Queue follow-up').count(),0);
  assert.ok(!calls.some(c=>c.tool==='vroom.run'));
});

test('thinking offers reject malformed declarations and stale effective defaults without fallback',async t=>{
  const invalid=[
    {bad:['off','off']},{bad:['max','off']},{bad:['fast']},{bad:[]},{missing:['off']},{bad:['high'],extra:['low']},null,
  ].map((thinkingLevels,i)=>({name:'invalid.'+i,modelIds:['bad'],thinkingLevels}));
  const active={name:'active',modelIds:['approved'],thinkingLevels:{approved:['off','high']}};
  const {room,host,page,command,list,btn,writes,calls}=await modelPanel(t,true,[...invalid,active]);
  const rows=await list();
  assert.match(rows,/1\. active \/ approved · Supports off, high/);
  assert.doesNotMatch(rows,/invalid\./);
  Object.assign(room,{defaultProvider:'active',defaultModelId:'approved',defaultThinkingLevel:'medium',
    defaultRunThinkingLevel:'off'});
  await command('model');
  await host.getByText('Provider list unavailable or changed. Type model to check again.').waitFor();
  await command('model 1 high');
  await command('model confirm');
  assert.deepEqual(writes(),[]);
  await command('open');
  await btn('Ask model').click();
  await page.getByText(/saved provider is unavailable/).waitFor();
  const picker=page.locator('#vroom-provider');
  assert.equal(await picker.inputValue(),'');
  assert.deepEqual(await picker.locator('option').allTextContents(),['Choose a provider','active / approved']);
  await page.locator('#vroom-prompt').fill('No fallback.');
  await btn('Generate response').click();
  assert.ok(!calls.some(c=>c.tool==='vroom.generate'));
});

async function filePrompt(t,mobile=false,providers=[modelProviders[0]]) {
  const f=await openFileRoom(t,mobile,providers);
  const {page,room,files,commit,btn,calls}=f;
  const paths=['plan/goal.md','design/flow.txt','build/component.json','verify/'+'r'.repeat(54)+'.md','operate/risk.txt'];
  const source=['<img src=x> Review owner.\n','\uFEFFFirst line\r\nSecond line','{"count":3}',
    'alert\n'.repeat(120)+'Omitted text','📌'.repeat(1024)];
  paths.forEach((path,i)=>commit({action:'put_file',path,content:source[i]}));
  const refresh=async()=>{
    await btn('Refresh').click();
    await page.waitForFunction(rev=>vrooms.current?.revision===rev,room.revision);
  };
  await refresh();
  const hooks={}, packets=[];
  const refs=(...slots)=>slots.map(i=>({path:paths[i],revision:room.revision,digest:files.get(paths[i]).digest}));
  await page.route(origin+'/api',async route=>{
    const req=route.request().postDataJSON(),{tool,args}=req;
    if(tool==='vroom.read' && args.files && hooks.index){
      const {id,product,revision,archived}=room;
      const index={id,product,revision,archived,directories:lifecycleStages,
        files:[...files.values()].map(({content,...rest})=>rest)};
      await hooks.index(index);
      return route.fulfill({json:index});
    }
    if(tool!=='vroom.context' || !args.attachments) return route.fallback();
    packets.push(req);
    const attachments=args.attachments.map(ref=>{
      const file=files.get(ref.path);
      const rows=file.content.replace(/^\uFEFF/,'').split('\n');
      return {...ref,bytes:file.bytes,content:rows.slice(0,120).join('\n'),lines:Math.min(rows.length,120),
        truncated:rows.length>120,trust:'untrusted'};
    });
    const packet={id:room.id,product:room.product,revision:room.revision,attachments,digest:digest('b'),bytes:12500,trust:'untrusted'};
    await hooks.packet?.(packet);
    return route.fulfill({json:packet});
  });
  const picker=page.locator('#vroom-attachment'),preview=page.locator('#vroom-file-previews');
  const load=async()=>{await btn('Attach files').click();await picker.waitFor()};
  const pick=async i=>{await picker.selectOption(paths[i]);await btn('Add file').click()};
  const review=async()=>{await btn('Preview files').click();await preview.locator('pre').first().waitFor()};
  const prompt=page.locator('#vroom-prompt'),submit=btn('Generate response');
  const generate=()=>calls.filter(c=>c.tool==='vroom.generate').map(c=>c.args);
  return {...f,paths,source,hooks,packets,refs,picker,preview,prompt,submit,generate,refresh,load,pick,review};
}

function inlineParts(field) {
  return field.evaluate(el=>[...el.childNodes].map(n=>n.nodeType===3?n.data:{file:n.textContent}));
}

for (const mobile of [false,true]) test((mobile?'mobile':'desktop')+
  ' inline prompt edits across one chip, preserves the other and submits only reviewed references',async t=>{
  const {page,btn,prompt,paths,refs,preview,submit,review,generate}=await filePrompt(t,mobile);
  await btn('Ask model').click();
  await btn('Edit inline').click();
  const field=page.locator('#vroom-inline-prompt');
  assert.ok(await prompt.isHidden());
  await page.keyboard.insertText('🖊 Review @goal');
  const menu=page.locator('#vroom-file-mentions');
  await menu.getByRole('option',{name:paths[0]}).waitFor();
  await field.press('Enter');
  await page.keyboard.insertText(' versus @flow');
  await menu.getByRole('option',{name:paths[1]}).waitFor();
  await field.press('Tab');
  await page.keyboard.insertText(' now.');
  assert.deepEqual(await inlineParts(field),['🖊 Review ',{file:'@'+paths[0]},' versus ',{file:'@'+paths[1]},' now.']);
  await review();
  assert.ok(await submit.isEnabled());
  await field.evaluate(el=>{
    el.focus();
    getSelection().setBaseAndExtent(el.firstChild,3,el.childNodes[2],7);
  });
  await page.keyboard.insertText('Confirm');
  assert.deepEqual(await inlineParts(field),['🖊 Confirm ',{file:'@'+paths[1]},' now.']);
  assert.ok(await field.evaluate(el=>getSelection().anchorNode===el.firstChild && getSelection().anchorOffset===10));
  assert.ok(await preview.isHidden());
  assert.ok(await submit.isDisabled());
  await field.press('Enter');
  assert.deepEqual(generate(),[]);
  await field.press('Control+End');
  await field.press(mobile?'Enter':'Shift+Enter');
  await page.keyboard.insertText('What changed?');
  await review();
  await field.focus();
  for(const event of [{isComposing:true},{keyCode:229},{repeat:true},{ctrlKey:true}]) {
    await field.dispatchEvent('keydown',{key:'Enter',...event});
  }
  assert.deepEqual(generate(),[]);
  assert.ok(await page.locator('dialog').evaluate(el=>el.scrollWidth<=el.clientWidth));
  const attachments=refs(1);
  const text=mobile?'🖊 Confirm\n ':'🖊 Confirm ';
  assert.deepEqual(await inlineParts(field),[text,{file:'@'+paths[1]},' now.\nWhat changed?']);
  if (mobile) await submit.click();
  else await field.press('Enter');
  await page.locator('.room-response').waitFor();
  assert.equal(generate().length,1);
  assert.equal(generate()[0].prompt,text+'@'+paths[1]+' now.\nWhat changed?');
  assert.deepEqual(generate()[0].attachments,attachments);
  assert.ok(!('inline' in generate()[0]));
});

test('inline prompt restores only trusted mentions and keeps pasted labels as literal text',async t=>{
  const {page,btn,prompt,paths,submit,load,pick,generate}=await filePrompt(t);
  await btn('Ask model').click();
  await prompt.fill('Review');
  await load();
  await pick(0);
  await btn('Edit inline').click();
  const field=page.locator('#vroom-inline-prompt');
  await page.keyboard.insertText(' please');
  await page.keyboard.press('Escape');
  await btn('Ask model').click();
  assert.deepEqual(await inlineParts(field),['Review ',{file:'@'+paths[0]},' please']);
  assert.ok(await submit.isDisabled());
  await btn('Remove '+paths[0]).click();
  await field.press('Control+End');
  await field.evaluate(el=>{
    const data=new DataTransfer();
    data.setData('text/plain',' @plan/goal.md ');
    data.setData('text/html','<span class="prompt-file" contenteditable="false">@plan/goal.md</span>');
    // Firefox discards the supplied DataTransfer on synthetic paste events.
    const paste=new ClipboardEvent('paste',{cancelable:true});
    Object.defineProperty(paste,'clipboardData',{value:data});
    el.dispatchEvent(paste);
  });
  assert.deepEqual(await inlineParts(field),['Review  please @plan/goal.md ']);
  await submit.click();
  await page.locator('.room-response').waitFor();
  assert.ok(!('attachments' in generate()[0]));
});

async function dropPromptFile(target,name,text) {
  await target.evaluate((el,{name,text})=>{
    const dataTransfer=new DataTransfer();
    dataTransfer.items.add(new File([typeof text==='string'?text:new Uint8Array(text)],name));
    el.dispatchEvent(new DragEvent('drop',{dataTransfer,bubbles:true,cancelable:true}));
  },{name,text});
}

test('composer upload recovers a lost receipt once, pins prior files and requires a fresh preview',async t=>{
  const {page,room,files,commit,btn,prompt,paths,preview,submit,load,pick,review,generate,packets,refs}=await filePrompt(t);
  const uploads=[], revision=room.revision, name='Risk.md', path='verify/risk.md', content='\uFEFFfile ⚑\r\nnext';
  let release, receipt;
  const pause=new Promise(resolve=>{release=resolve});
  await page.route(origin+'/api',async route=>{
    const {tool,product,args}=route.request().postDataJSON();
    if(tool!=='vroom.upload') return route.fallback();
    uploads.push({product,args});
    if(uploads.length===1){
      commit({...args,action:'put_file'});
      receipt={product,id:room.id,requestId:args.requestId,path,revision:room.revision,digest:files.get(path).digest};
      await pause;
      return route.fulfill({status:503,json:{error:'private upload detail'}});
    }
    return route.fulfill({json:receipt});
  });
  await btn('Ask model').click();
  await prompt.fill('Review');
  await load();
  await pick(0);
  await review();
  await btn('Edit inline').click();
  const field=page.locator('#vroom-inline-prompt');
  await dropPromptFile(field,name,content);
  await page.getByText(/Risk.md .*Local only/).waitFor();
  assert.deepEqual(uploads,[]);
  assert.ok(await preview.isHidden());
  assert.ok(await submit.isDisabled());
  await page.locator('form.room-ask').evaluate(form=>form.requestSubmit());
  assert.deepEqual(generate(),[]);
  const input=page.getByLabel('New file path');
  await input.fill(path);
  await btn('Save and attach').click();
  await page.getByText('Saving file…').waitFor();
  assert.ok(await submit.isDisabled());
  release();
  await btn('Retry upload').waitFor();
  assert.doesNotMatch(await page.locator('dialog').textContent(),/private upload detail/);
  assert.deepEqual(generate(),[]);
  assert.equal(packets.length,1);
  await btn('Retry upload').click();
  await btn('Remove '+path).waitFor();
  assert.equal(uploads.length,2);
  assert.deepEqual(uploads[0],uploads[1]);
  assert.deepEqual(uploads[0],{product:room.product,args:{id:room.id,revision,requestId:receipt.requestId,path,content}});
  assert.equal(room.revision,revision+1);
  assert.deepEqual(await inlineParts(field),['Review ',{file:'@'+paths[0]},' ',{file:'@'+path}]);
  assert.ok(await submit.isDisabled());
  await review();
  assert.deepEqual(await preview.locator('pre').allTextContents(),[files.get(paths[0]).content,content.slice(1)]);
  await submit.click();
  await page.locator('.room-response').waitFor();
  assert.equal(generate().length,1);
  assert.deepEqual(generate()[0].attachments,[{...refs(0)[0],revision:revision+1},{path,revision:revision+1,digest:receipt.digest}]);
  assert.equal(generate()[0].prompt,'Review @'+paths[0]+' @'+path);
  assert.ok(!JSON.stringify(generate()).includes('file ⚑'));
});

test('composer upload rejects invalid bytes and occupied paths without sending or losing the draft',async t=>{
  const {page,btn,prompt,submit,load,generate}=await filePrompt(t,true);
  const uploads=[];
  await page.route(origin+'/api',async route=>{
    const {tool,args}=route.request().postDataJSON();
    if(tool!=='vroom.upload') return route.fallback();
    uploads.push(args);
    return route.fulfill({json:{}});
  });
  await btn('Ask model').click();
  await prompt.fill('Keep my draft');
  await load();
  for(const [name,text] of [['x.txt',''],['a.txt','🍁'.repeat(1025)],['x.exe','invalid']]){
    await dropPromptFile(prompt,name,text);
    assert.ok(await btn('Save and attach').isDisabled());
    assert.ok(await submit.isDisabled());
    await btn('Cancel upload').click();
  }
  await dropPromptFile(prompt,'x.md',[0xff]);
  await btn('Save and attach').click();
  await page.getByText(/Choose a UTF-8 file/).waitFor();
  await btn('Cancel upload').click();
  await dropPromptFile(prompt,'goal.md','new');
  await btn('Save and attach').click();
  await page.getByText(/Choose an unused path/).waitFor();
  assert.deepEqual(uploads,[]);
  await page.getByLabel('New file path').fill('plan/other.md');
  await btn('Save and attach').click();
  await btn('Retry upload').waitFor();
  assert.equal(uploads.length,1);
  assert.ok(await submit.isDisabled());
  await btn('Cancel upload').click();
  assert.deepEqual(generate(),[]);
  assert.ok(await submit.isEnabled());
  assert.equal(await prompt.inputValue(),'Keep my draft');
});

for(const mobile of [true,false]) test((mobile?'mobile':'desktop')+
  ' file mentions search locally and add only the explicitly chosen path for review',async t=>{
  const {page,room,btn,requests,paths,preview,prompt,submit,refs,packets,review,generate}=await filePrompt(t,mobile);
  const menu=page.getByRole('listbox',{name:'Saved file suggestions'});
  const rows=menu.getByRole('option');
  const active=menu.locator('[aria-selected=true]');
  await btn('Ask model').click();
  for (const text of ['Mail a@example.org','status@plan','ping @@goal','Do not read @../secrets','Literal @ ']) {
    await prompt.fill(text);
    assert.ok(await menu.isHidden());
  }
  assert.deepEqual(requests,[]);
  const prefix='📦 Review ', suffix=', then follow up with a@example.org.';
  await prompt.fill(prefix+suffix);
  await prompt.evaluate((el,start)=>el.setSelectionRange(start,start),prefix.length);
  await page.keyboard.insertText('@');
  await menu.waitFor();
  assert.deepEqual(await rows.allTextContents(),[...paths].sort());
  assert.equal(await prompt.getAttribute('aria-autocomplete'),'list');
  assert.equal(await prompt.getAttribute('aria-controls'),await menu.getAttribute('id'));
  assert.equal(await prompt.getAttribute('aria-activedescendant'),await active.getAttribute('id'));
  assert.equal(await active.textContent(),paths[2]);
  await prompt.press('ArrowUp');
  assert.equal(await active.textContent(),paths[3]);
  await prompt.press('ArrowDown');
  assert.equal(await active.textContent(),paths[2]);
  assert.ok(await page.locator('dialog').evaluate(el=>el.scrollWidth<=el.clientWidth));
  await page.keyboard.insertText('fwt');
  assert.deepEqual(await rows.allTextContents(),[paths[1]]);
  assert.deepEqual(requests,[{tool:'vroom.read',args:{id:room.id,files:true},product:room.product}]);
  if (mobile) {
    // A canceled touch pointerdown suppresses the click on WebKit even
    // when Chromium still dispatches it. Check the native event as well.
    await page.evaluate(()=>document.addEventListener('pointerdown',event=>{
      window.touchStart = [event.pointerType,event.defaultPrevented];
    },{once:true}));
    await rows.first().tap();
    assert.deepEqual(await page.evaluate(()=>window.touchStart),['touch',false]);
  } else await prompt.press('Enter');
  await btn('Remove '+paths[1]).waitFor();
  assert.ok(await menu.isHidden());
  assert.equal(await prompt.getAttribute('aria-activedescendant'),null);
  assert.equal(await prompt.inputValue(),prefix+suffix);
  assert.deepEqual(await prompt.evaluate(el=>[document.activeElement===el,el.selectionStart,el.selectionEnd]),
    [true,prefix.length,prefix.length]);
  assert.equal(await preview.locator('pre').count(),0);
  assert.ok(await submit.isDisabled());
  assert.deepEqual(packets,[]);
  assert.deepEqual(generate(),[]);
  await page.keyboard.insertText('@PLAN/');
  await menu.waitFor();
  assert.deepEqual(await rows.allTextContents(),[paths[0]]);
  await prompt.press('Tab');
  assert.equal(await prompt.inputValue(),prefix+suffix);
  await btn('Remove '+paths[0]).waitFor();
  assert.deepEqual(packets,[]);
  const attachments=refs(1,0);
  await review();
  assert.deepEqual(packets[0].args,{id:room.id,revision:room.revision,attachments});
  assert.equal(await preview.locator('pre').count(),2);
  await submit.click();
  await page.locator('.room-response').waitFor();
  assert.equal(generate().length,1);
  assert.equal(generate()[0].prompt,prefix+suffix);
  assert.deepEqual(generate()[0].attachments,attachments);
  assert.equal(requests.length,1);
});

test('file mentions preserve literal text and ignore composition, stale selections and dismissed searches',async t=>{
  const {page,btn,prompt,paths,requests,packets,generate}=await filePrompt(t,true);
  const menu=page.locator('#vroom-file-mentions'),status=page.locator('#vroom-mention-status');
  await btn('Ask model').click();
  await prompt.focus();
  await prompt.evaluate(el=>{
    el.dispatchEvent(new CompositionEvent('compositionstart'));
    el.value='Hold @plan';
    el.dispatchEvent(new InputEvent('input',{isComposing:true}));
  });
  assert.deepEqual(requests,[]);
  assert.ok(await menu.isHidden());
  await prompt.dispatchEvent('compositionend');
  await menu.waitFor();
  for (const guard of [{isComposing:true},{keyCode:229},{shiftKey:true},{ctrlKey:true},{metaKey:true}]) {
    await prompt.dispatchEvent('keydown',{key:'Enter',...guard});
    assert.ok(await menu.isVisible());
  }
  assert.equal(await prompt.inputValue(),'Hold @plan');
  await prompt.press('Escape');
  assert.ok(await menu.isHidden());
  assert.ok(await prompt.isVisible());
  assert.equal(await prompt.inputValue(),'Hold @plan');
  await prompt.fill('Hold @plan/');
  await menu.waitFor();
  const stale=await menu.getByRole('option').elementHandle();
  await prompt.evaluate(el=>el.setSelectionRange(0,4));
  await stale.evaluate(el=>el.click());
  assert.ok(await menu.isHidden());
  assert.equal(await prompt.inputValue(),'Hold @plan/');
  await prompt.fill('Hold @zzz');
  await status.filter({hasText:'No matching files.'}).waitFor();
  await btn('Close suggestions').tap();
  assert.ok(await status.isHidden());
  assert.equal(await prompt.inputValue(),'Hold @zzz');
  await prompt.fill('Review @goal');
  await menu.waitFor();
  await page.locator('dialog').evaluate(el=>el.requestClose());
  assert.ok(await menu.isHidden());
  assert.ok(await prompt.isVisible());
  assert.equal(await prompt.inputValue(),'Review @goal');
  assert.equal(await btn('Remove '+paths[0]).count(),0);
  assert.equal(requests.length,1);
  assert.deepEqual(packets,[]);
  assert.deepEqual(generate(),[]);
});

test('file mentions limit long menus, ignore stale options and retain a single manifest per form',async t=>{
  const {page,btn,prompt,requests,commit,refresh,packets,generate}=await filePrompt(t,true);
  for(let i=0;i<22;i++)commit({action:'put_file',path:'plan/review-'+(i+10)+'.md',content:'Note '+i});
  await refresh();
  await page.setViewportSize({width:320,height:360});
  await btn('Ask model').tap();
  const rows=page.locator('#vroom-file-mentions').getByRole('option');
  await prompt.fill('Review @plan/');
  await rows.first().waitFor();
  assert.equal(await rows.count(),20);
  assert.ok(await page.locator('dialog').evaluate(el=>el.scrollWidth<=el.clientWidth));
  assert.ok(await rows.first().evaluate(el=>el.getBoundingClientRect().height>=44));
  const stale=await rows.first().elementHandle();
  await prompt.press('ArrowUp');
  const last=await rows.last().evaluate(el=>{
    const r=el.getBoundingClientRect(), menu=el.parentNode.getBoundingClientRect();
    return {selected:el.getAttribute('aria-selected'),bottom:r.bottom,limit:menu.bottom,height:innerHeight};
  });
  assert.equal(last.selected,'true');
  assert.ok(last.bottom<=last.limit+1 && last.bottom<=last.height,JSON.stringify(last));
  await page.keyboard.insertText('review-31');
  assert.deepEqual(await rows.allTextContents(),['plan/review-31.md']);
  await stale.evaluate(el=>el.click());
  assert.equal(await prompt.inputValue(),'Review @plan/review-31');
  await prompt.press('Enter');
  await btn('Remove plan/review-31.md').waitFor();
  await btn('Remove plan/review-31.md').tap();
  assert.ok(await btn('Attach files').evaluate(el=>el===document.activeElement));
  await btn('Attach files').tap();
  await page.locator('#vroom-attachment').waitFor();
  assert.equal(requests.length,1);
  assert.deepEqual(packets,[]);
  assert.deepEqual(generate(),[]);
});

test('file mentions recheck the current prefix and cancel slow reads on dismissal',async t=>{
  const {page,btn,prompt,paths,hooks,submit,packets,generate}=await filePrompt(t);
  const rows=page.locator('#vroom-file-mentions').getByRole('option');
  const start=Promise.withResolvers(), release=Promise.withResolvers();
  let reads=0;
  hooks.index=async()=>{reads++;start.resolve();await release.promise};
  await btn('Ask model').click();
  await prompt.fill('Audit @');
  await start.promise;
  try {
    await prompt.pressSequentially('plan/g');
    assert.equal(reads,1);
    assert.ok(await submit.isDisabled());
  } finally {release.resolve()}
  await rows.first().waitFor();
  assert.deepEqual(await rows.allTextContents(),[paths[0]]);
  await prompt.press('Escape');
  await btn('Close dialog').click();
  await btn('Ask model').click();
  assert.equal(await prompt.inputValue(),'Audit @plan/g');
  assert.equal(reads,1);
  assert.equal(await rows.count(),0);
  const next=Promise.withResolvers(), late=Promise.withResolvers();
  hooks.index=async()=>{reads++;next.resolve();await late.promise};
  await prompt.fill('Notes @design');
  await next.promise;
  try {
    await prompt.press('Escape');
    assert.ok(await submit.isEnabled());
    hooks.index=null;
    await prompt.fill('Notes @operate/');
    await rows.first().waitFor();
  } finally {late.resolve()}
  assert.deepEqual(await rows.allTextContents(),[paths[4]]);
  assert.equal(await prompt.inputValue(),'Notes @operate/');
  assert.deepEqual(packets,[]);
  assert.deepEqual(generate(),[]);
});

test('file mentions stop after invalid manifests and allow explicit recovery through Attach files',async t=>{
  const {page,btn,prompt,hooks,load,paths,requests,packets,generate}=await filePrompt(t);
  const rows=page.locator('#vroom-file-mentions').getByRole('option');
  let reads=0;
  hooks.index=index=>{reads++;index.revision--};
  await btn('Ask model').click();
  await prompt.fill('Audit @');
  await page.getByText(/File list unavailable/).waitFor();
  await prompt.pressSequentially('plan/goal');
  assert.equal(reads,1);
  assert.equal(await rows.count(),0);
  assert.equal(await prompt.inputValue(),'Audit @plan/goal');
  hooks.index=null;
  await load();
  await prompt.fill('Audit @goal');
  assert.deepEqual(await rows.allTextContents(),[paths[0]]);
  assert.equal(requests.length,1);
  assert.deepEqual(packets,[]);
  assert.deepEqual(generate(),[]);
});

for(const change of ['grant','revision']) test('file mentions discard a late index on '+change+' change',async t=>{
  const {page,btn,prompt,room,product,add,hooks,requests,packets,generate}=await filePrompt(t,true);
  const start=Promise.withResolvers(), late=Promise.withResolvers();
  hooks.index=async()=>{start.resolve();await late.promise};
  await btn('Ask model').tap();
  await prompt.fill('Review @plan/');
  await start.promise;
  try {
    if(change==='grant') product.permissions=product.permissions.filter(x=>x!=='vroom.context');
    else add(room,{action:'message',message:'Advanced'});
    await page.evaluate(()=>document.dispatchEvent(new Event('visibilitychange')));
    await page.locator('dialog[open]').waitFor({state:'detached'});
    await page.waitForFunction(({change,revision})=>vrooms.current?.revision===revision &&
      (change==='revision' || !product.permissions.includes('vroom.context')),{change,revision:room.revision});
    await btn('Ask model').tap();
  } finally {late.resolve()}
  if(change==='grant') {
    await prompt.fill('Access removed @plan/');
    assert.equal(await prompt.getAttribute('aria-controls'),null);
    assert.ok(await btn('Attach files').isHidden());
  }
  assert.equal(await page.locator('#vroom-file-mentions [role=option]').count(),0);
  assert.doesNotMatch(await page.locator('dialog').textContent(),/plan\/goal.md/);
  assert.deepEqual(requests,[]);
  assert.deepEqual(packets,[]);
  assert.deepEqual(generate(),[]);
});

test('file mentions share manual choices, revoke a previous preview and enforce the four-file limit',async t=>{
  const {page,btn,prompt,paths,preview,picker,packets,requests,submit,load,pick,review,generate}=await filePrompt(t);
  const menu=page.locator('#vroom-file-mentions');
  await btn('Ask model').click();
  await prompt.fill('Plan a review.');
  await load();await pick(0);await review();
  assert.ok(await submit.isEnabled());
  await prompt.fill('Plan a review. @');
  await menu.waitFor();
  assert.equal(await menu.getByRole('option',{name:paths[0]}).count(),0);
  for (const i of [2,1,4]) {
    await prompt.fill('Plan a review. @'+paths[i]);
    await menu.getByRole('option',{name:paths[i]}).click();
    assert.ok(await submit.isDisabled());
    assert.equal(await preview.locator('pre').count(),0);
    assert.equal(await btn('Remove '+paths[i]).count(),1);
  }
  await prompt.fill('Plan a review. @verify/');
  await page.getByText(/Four files selected/).waitFor();
  assert.equal(await menu.getByRole('option').count(),0);
  assert.ok(await picker.isDisabled());
  await prompt.press('Escape');
  await btn('Remove '+paths[2]).click();
  await prompt.fill('Plan a review. @verify/r');
  await menu.waitFor();
  await prompt.press('Enter');
  await btn('Remove '+paths[3]).waitFor();
  assert.equal(requests.length,1);
  assert.equal(packets.length,1);
  assert.deepEqual(generate(),[]);
});

test('inline prompt Backspace reverts a mention and Alt+Enter queues only the selected follow-up',async t=>{
  const f=await filePrompt(t,true);
  const {page,btn,refresh,paths,generate}=f;
  const parent=scheduleRetry(f,Date.now(),60000);
  await refresh();
  await btn('Queue follow-up').click();
  await btn('Edit inline').click();
  const field=page.locator('#vroom-inline-prompt');
  await page.keyboard.insertText('Check @goal');
  await page.locator('#vroom-file-mentions').getByRole('option',{name:paths[0]}).waitFor();
  await field.press('Tab');
  assert.deepEqual(await inlineParts(field),['Check ',{file:'@'+paths[0]}]);
  await field.press('Backspace');
  assert.deepEqual(await inlineParts(field),['Check @'+paths[0]]);
  await page.keyboard.insertText(' as text.');
  await field.press('Alt+Enter');
  await page.getByText('Queued follow-up',{exact:true}).waitFor();
  const [sent]=generate();
  assert.equal(sent.afterTaskId,parent.id);
  assert.equal(sent.prompt,'Check @'+paths[0]+' as text.');
  assert.ok(!('attachments' in sent));
});

test('composer upload clears local bytes on dismissal and hides inline file names after revocation',async t=>{
  const {page,btn,prompt,paths,product,generate,load,pick}=await filePrompt(t);
  const requests=[];
  await page.route(origin+'/api',async route=>{
    const req=route.request().postDataJSON();
    requests.push(req);
    await route.fallback();
  });
  await btn('Ask model').click();
  await prompt.fill('Keep this');
  await load();
  await pick(0);
  await btn('Edit inline').click();
  await dropPromptFile(page.locator('#vroom-inline-prompt'),'private.md','local marker');
  await page.getByText(/private.md .*Local only/).waitFor();
  await page.keyboard.press('Escape');
  await btn('Ask model').click();
  const editor=page.locator('#vroom-inline-prompt');
  assert.deepEqual(await inlineParts(editor),['Keep this ',{file:'@'+paths[0]}]);
  assert.doesNotMatch(await page.locator('dialog').textContent(),/private.md|local marker/);
  await dropPromptFile(editor,'private.md','local marker');
  await page.getByText(/private.md .*Local only/).waitFor();
  product.permissions=product.permissions.filter(x=>x!=='vroom.context');
  await page.evaluate(()=>document.dispatchEvent(new Event('visibilitychange')));
  await page.locator('dialog[open]').waitFor({state:'detached'});
  // Revocation clears the old product before the new room read completes.
  await page.waitForFunction(id=>product?.id===id && !product.permissions.includes('vroom.context'),product.id);
  await btn('Ask model').click();
  assert.ok(await btn('Upload file').isHidden());
  assert.ok(await btn('Edit inline').isHidden());
  assert.doesNotMatch(await page.locator('dialog').textContent(),/plan\/goal.md|private.md|local marker/);
  assert.equal(await prompt.inputValue(),'');
  assert.ok(!requests.some(r=>r.tool==='vroom.upload'));
  assert.doesNotMatch(JSON.stringify(await page.evaluate(()=>[...vrooms.drafts.values()])),/private.md|local marker|Keep this/);
  assert.deepEqual(generate(),[]);
});

test('queued file mentions choose fresh references without previewing or inheriting the parent files',async t=>{
  const f=await filePrompt(t,true);
  const {page,btn,refresh,paths,refs,prompt,packets,review,generate}=f;
  const parent=scheduleRetry(f,Date.now(),60000);
  parent.attachments=refs(0);
  await refresh();
  await btn('Queue follow-up').click();
  const send=page.locator('dialog').getByRole('button',{name:'Queue follow-up'});
  await prompt.fill('@DESIGN/fl');
  await page.locator('#vroom-file-mentions').getByRole('option',{name:paths[1]}).tap();
  assert.equal(await prompt.inputValue(),'');
  await prompt.fill('Check the route.');
  assert.ok(await send.isDisabled());
  assert.deepEqual(packets,[]);
  assert.deepEqual(generate(),[]);
  await review();
  const selected=refs(1);
  assert.deepEqual(packets[0].args.attachments,selected);
  await send.tap();
  await page.getByText('Queued follow-up',{exact:true}).waitFor();
  assert.deepEqual(generate()[0].attachments,selected);
  assert.equal(generate()[0].afterTaskId,parent.id);
});

for(const mobile of [true,false]) test((mobile?'mobile':'desktop')+
  ' file attachments require a complete review and submit only ordered current references',async t=>{
  const {page,room,btn,requests,paths,source,picker,preview,prompt,submit,refs,packets,load,pick,review,generate}=await filePrompt(t,mobile);
  await btn('Ask model').click();
  await prompt.fill('Review these records.');
  assert.deepEqual(requests,[]);
  assert.deepEqual(packets,[]);
  await load();
  assert.deepEqual(requests,[{tool:'vroom.read',args:{id:room.id,files:true},product:room.product}]);
  await pick(1);
  assert.ok(await submit.isDisabled());
  assert.equal(await picker.locator('option').filter({hasText:paths[1]}).count(),0);
  // Reinsert an already selected option. Enforce uniqueness in the handler too.
  await picker.evaluate((el,path)=>{
    el.add(new Option(path,path));el.value=path;el.dispatchEvent(new Event('change'));
  },paths[1]);
  await btn('Add file').click();
  assert.equal(await btn('Remove '+paths[1]).count(),1);
  for (const i of [0,3,2]) await pick(i);
  assert.ok(await picker.isDisabled());
  assert.ok(await btn('Add file').isDisabled());
  await page.locator('.room-ask').evaluate(el=>el.requestSubmit());
  await page.getByText('Preview the selected files before submitting.').waitFor();
  assert.deepEqual(generate(),[]);
  await review();
  assert.deepEqual(packets,[{tool:'vroom.context',product:room.product,
    args:{id:room.id,revision:room.revision,attachments:refs(1,0,3,2)}}]);
  assert.deepEqual(await preview.locator('pre').allTextContents(),[source[1].slice(1),source[0],
    'alert\n'.repeat(119)+'alert',source[2]]);
  assert.equal(await preview.locator('img').count(),0);
  assert.doesNotMatch(await preview.textContent(),/Omitted text/);
  await preview.getByText('Clipped · '+Buffer.byteLength(source[3])+' bytes total · 120 lines shown').waitFor();
  assert.equal(await preview.getByText(/Untrusted file/).count(),4);
  assert.ok(await page.locator('dialog').evaluate(el=>el.scrollWidth<=el.clientWidth));
  assert.ok(await submit.isEnabled());
  await btn('Remove '+paths[2]).click();
  assert.equal(await preview.locator('pre').count(),0);
  assert.ok(await submit.isDisabled());
  await pick(4);
  await review();
  assert.equal(await preview.locator('pre').last().textContent(),source[4]);
  const attachments=refs(1,0,3,4), revision=room.revision;
  const draft=await page.evaluate(()=>vrooms.drafts.get(vrooms.draftKey(vrooms.current,'generate')));
  assert.deepEqual(draft.attachments,attachments);
  assert.doesNotMatch(JSON.stringify(draft),/Review owner|Omitted text|First line|alert/);
  await submit.click();
  await page.locator('.room-response').waitFor();
  assert.deepEqual(generate(),[{id:room.id,revision,requestId:room.tasks[0].id,
    prompt:'Review these records.',provider:modelProviders[0].name,attachments}]);
  assert.equal(requests.length,1);
});

test('file attachment drafts require fresh review after reopening and explicit reselection after a conflict',async t=>{
  const {page,btn,room,load,pick,review,paths,prompt,submit,preview,requests,packets,commit,generate,refs}=await filePrompt(t);
  await btn('Ask model').click();
  await prompt.fill('Preserve my draft.');
  await load();await pick(0);await review();
  const before=refs(0);
  await btn('Close dialog').click();
  await btn('Ask model').click();
  assert.equal(await prompt.inputValue(),'Preserve my draft.');
  assert.equal(await preview.locator('pre').count(),0);
  assert.equal(requests.length,1);
  assert.equal(packets.length,1);
  assert.ok(await submit.isDisabled());
  await load();await review();
  assert.equal(packets.length,2);
  commit({action:'put_file',path:paths[0],content:'Changed record'});
  await submit.click();
  await page.getByText(/Review the current revision before retrying/).waitFor();
  assert.deepEqual(generate()[0].attachments,before);
  assert.equal(await prompt.inputValue(),'Preserve my draft.');
  await load();
  await page.getByText(/Remove outdated files/).waitFor();
  assert.ok(await btn('Preview files').isDisabled());
  assert.ok(await submit.isDisabled());
  await btn('Remove '+paths[0]).click();
  assert.ok(await submit.isEnabled());
  await pick(0);await review();
  assert.equal(await preview.locator('pre').textContent(),'Changed record');
  const current=refs(0);
  assert.equal(current[0].revision,room.revision);
  await submit.click();
  await page.locator('.room-response').waitFor();
  assert.deepEqual(generate()[1].attachments,current);
  assert.notEqual(generate()[1].requestId,generate()[0].requestId);
});

test('file attachment previews reject malformed packets as a batch and never expose unverified text',async t=>{
  const {page,btn,load,pick,hooks,prompt,submit,preview,generate}=await filePrompt(t);
  await btn('Ask model').click();
  await prompt.fill('Verify first.');
  await load();await pick(0);await pick(1);
  const mutations=[
    packet=>packet.product='returns',
    packet=>packet.revision--,
    packet=>packet.trust='trusted',
    packet=>packet.attachments.pop(),
    packet=>packet.attachments.reverse(),
    packet=>packet.attachments[1]=packet.attachments[0],
    packet=>packet.attachments[1].digest=digest('c'),
    packet=>packet.attachments[1].revision--,
    packet=>packet.attachments[1].trust='trusted',
    packet=>packet.attachments[1].bytes++,
    packet=>packet.attachments[1].content=packet.attachments[1].content.replace('First','Other'),
    packet=>packet.attachments[1].lines++,
    packet=>packet.attachments[1].truncated=true,
    packet=>packet.attachments[1].content='x'.repeat(4097),
  ];
  for (const mutate of mutations) {
    hooks.packet=mutate;
    await btn('Preview files').click();
    await page.getByText(/Preview unavailable/).waitFor();
    assert.ok(await submit.isDisabled());
    assert.equal(await preview.locator('pre').count(),0);
    assert.doesNotMatch(await page.locator('dialog').textContent(),/Review owner|First line|Other line/);
  }
  await page.locator('.room-ask').evaluate(el=>el.requestSubmit());
  assert.deepEqual(generate(),[]);
});

test('file attachment previews cannot bypass pending review or overwrite a newer selection',async t=>{
  const {page,btn,load,pick,review,hooks,paths,prompt,submit,preview,generate}=await filePrompt(t);
  await btn('Ask model').click();
  await prompt.fill('Use the latest files.');
  await load();await pick(0);
  const started=Promise.withResolvers(), late=Promise.withResolvers(), done=Promise.withResolvers();
  hooks.packet=async()=>{started.resolve();await late.promise;done.resolve()};
  await btn('Preview files').click();
  await started.promise;
  try {
    assert.ok(await submit.isDisabled());
    await page.locator('.room-ask').evaluate(el=>el.requestSubmit());
    assert.deepEqual(generate(),[]);
    await btn('Remove '+paths[0]).click();
    hooks.packet=null;
    await pick(1);await review();
  } finally {late.resolve()}
  await done.promise;
  assert.equal(await preview.locator('pre').textContent(),'First line\r\nSecond line');
  assert.ok(await submit.isEnabled());
  assert.deepEqual(generate(),[]);
});

test('file attachment controls reject duplicate or stale indexes and ignore late replies after closing',async t=>{
  const {page,btn,hooks,picker,preview,submit,packets}=await filePrompt(t);
  await btn('Ask model').click();
  for(const malformed of [index=>index.files.push(index.files[0]),index=>index.revision--]){
    hooks.index=malformed;
    await btn('Attach files').click();
    await page.getByText(/File list unavailable/).waitFor();
    assert.ok(await picker.isHidden());
  }
  const started=Promise.withResolvers(), late=Promise.withResolvers();
  hooks.index=async()=>{started.resolve();await late.promise};
  await btn('Attach files').click();
  await started.promise;
  try {
    assert.ok(await submit.isDisabled());
    await btn('Close dialog').click();
    await btn('Ask model').click();
  } finally {late.resolve()}
  await btn('Attach files').waitFor();
  assert.equal(await picker.locator('option').count(),0);
  assert.equal(await preview.locator('pre').count(),0);
  assert.deepEqual(packets,[]);
});

for (const change of ['grant','plugin','revision']) test('file attachment review closes on '+change+' change before a late reply',async t=>{
  const {page,btn,room,product,prompt,load,pick,hooks,add,generate,preview}=await filePrompt(t,true);
  const started=Promise.withResolvers(), late=Promise.withResolvers();
  hooks.packet=async()=>{started.resolve();await late.promise};
  await btn('Ask model').click();
  await prompt.fill('Watch access.');
  await load();await pick(0);
  await btn('Preview files').click();
  await started.promise;
  try {
    if (change==='grant') product.permissions=product.permissions.filter(k=>k!=='vroom.context');
    if (change==='plugin') product.plugins=pluginInventory(product,1,['pi.context']);
    if (change==='revision') add(room,{action:'message',message:'Revision advanced.'});
    await page.evaluate(()=>document.dispatchEvent(new Event('visibilitychange')));
    await page.locator('dialog[open]').waitFor({state:'detached'});
    await page.waitForFunction(({change,revision})=>vrooms.current?.revision===revision &&
      (change==='revision'||!canAttachFiles(product)),{change,revision:room.revision});
  } finally {late.resolve()}
  await btn('Ask model').click();
  assert.equal(await preview.locator('pre').count(),0);
  assert.doesNotMatch(await page.locator('dialog').textContent(),/Review owner/);
  if(change==='revision'){
    assert.equal(await prompt.inputValue(),'Watch access.');
    await page.getByText(/Remove outdated files/).waitFor();
    assert.ok(await btn('Generate response').isDisabled());
  } else {
    assert.ok(await btn('Attach files').isHidden());
    assert.doesNotMatch(await page.locator('dialog').textContent(),/plan\/goal.md/);
  }
  assert.deepEqual(generate(),[]);
});

test('file attachments on a queued follow-up are independent of both the parent and its next child',async t=>{
  const f=await filePrompt(t);
  const {page,btn,room,refresh,load,pick,review,prompt,generate,paths,refs}=f;
  const first=refs(0);
  const previous=scheduleRetry(f,Date.now(),60000);
  previous.attachments=first;
  await refresh();
  await page.locator('.room-task-files').getByText(new RegExp(paths[0])).waitFor();
  await btn('Queue follow-up').click();
  assert.equal(await btn('Remove '+paths[0]).count(),0);
  await prompt.fill('Use the second file.');
  await load();await pick(1);await review();
  const chosen=refs(1);
  const confirm=page.locator('dialog').getByRole('button',{name:'Queue follow-up'});
  await confirm.click();
  await page.getByText('Queued follow-up',{exact:true}).waitFor();
  assert.deepEqual(generate()[0].attachments,chosen);
  assert.equal(generate()[0].afterTaskId,previous.id);
  assert.deepEqual(previous.attachments,first);
  await btn('Queue follow-up').click();
  await prompt.fill('No files this time.');
  await confirm.click();
  await page.getByText('Queued follow-up',{exact:true}).nth(1).waitFor();
  assert.equal(generate()[1].afterTaskId,room.tasks[1].id);
  assert.ok(!('attachments' in generate()[1]));
});

test('mobile file attachments show metadata at release and hide task controls when context is revoked',async t=>{
  const {page,btn,product,refresh,load,pick,review,prompt,paths,refs,generate}=await filePrompt(t,true);
  await btn('Ask model').click();
  await prompt.fill('Hold the review.');
  await load();await pick(0);await review();
  const chosen=refs(0);
  await page.getByText('Hold',{exact:true}).tap();
  await btn('Hold prompt').tap();
  await btn('Release prompt').waitFor();
  assert.deepEqual(generate()[0].attachments,chosen);
  await btn('Release prompt').tap();
  const confirmation=page.locator('dialog');
  await confirmation.locator('.room-task-files').getByText(new RegExp(paths[0])).waitFor();
  assert.doesNotMatch(await confirmation.textContent(),/Review owner/);
  assert.ok(await confirmation.evaluate(el=>el.scrollWidth<=el.clientWidth));
  await btn('Keep on hold').tap();
  product.permissions=product.permissions.filter(k=>k!=='vroom.context');
  await refresh();
  await btn('Release prompt').waitFor({state:'detached'});
  assert.equal(await page.locator('.room-task-files').count(),0);
  await btn('Abort generation').waitFor();
});

async function attachedVersion(t,mobile=false) {
  const {page,room,product,paths,btn,refs,files,commit,refresh}=await filePrompt(t,mobile);
  const [ref]=refs(0),{id,revision}=room;
  const file={...files.get(ref.path),id,product:room.product,revision};
  room.tasks.push({id:randomUUID(),kind:'generation',status:'completed',provider:modelProviders[0].name,
    inputRevision:revision,attachments:[ref],attempt:1});
  commit({action:'put_file',path:paths[0],content:'Newer and unrelated text.'});
  const reads=[],replies={file};
  await page.route(origin+'/api',async route=>{
    const req=route.request().postDataJSON();
    if(req.tool!=='vroom.read' || !req.args.path) return route.fallback();
    reads.push(req);
    if(replies.wait) await replies.wait;
    return route.fulfill({json:replies.file});
  });
  await refresh();
  const open=btn('Open attached '+ref.path+' at revision '+revision);
  await open.waitFor();
  assert.deepEqual(reads,[]);
  return {page,room,product,btn,file,open,replies,reads};
}

test('completed tasks reopen the pinned attachment as text after an edit',async t=>{
  const {page,room,open,file,reads,btn}=await attachedVersion(t,true);
  await open.tap();
  const view=page.getByRole('dialog',{name:'Attached file'}),source=view.locator('#attached-source');
  await source.waitFor();
  assert.deepEqual(reads,[{tool:'vroom.read',product:room.product,args:{id:room.id,path:file.path,revision:file.revision}}]);
  assert.equal(await source.textContent(),file.content);
  assert.equal(await view.locator('img').count(),0);
  assert.doesNotMatch(await view.textContent(),/Newer and unrelated/);
  assert.ok(await view.evaluate(el=>el.scrollWidth<=el.clientWidth));
  await btn('Close dialog').tap();
  await source.waitFor({state:'detached'});
});

test('attachment viewer withholds mismatched sources and corrupted bytes',async t=>{
  const {page,open,file,replies,btn}=await attachedVersion(t);
  for(const change of [{id:randomUUID()},{product:'returns'},{path:'plan/other.md'},
    {revision:file.revision+1},{digest:digest('d')},{bytes:1},{content:file.content.replace('owner','other')}]) {
    replies.file={...file,...change};
    await open.click();
    await page.getByText('This attached file is unavailable.').waitFor();
    assert.equal(await page.locator('#attached-source').count(),0);
    assert.doesNotMatch(await page.locator('dialog').textContent(),/Review (owner|other)/);
    await btn('Close dialog').click();
  }
});

test('revoking context during a file read closes the attachment viewer and discards late text',async t=>{
  const {page,product,open,replies}=await attachedVersion(t);
  let release;
  replies.wait=new Promise(resolve=>{release=resolve});
  const start=page.waitForRequest(req=>req.method()==='POST' && req.postDataJSON().args.path==='plan/goal.md');
  await open.click();
  await start;
  try {
    product.permissions=product.permissions.filter(p=>p!=='vroom.context');
    await page.evaluate(()=>document.dispatchEvent(new Event('visibilitychange')));
    await page.locator('#reviewed-version').waitFor({state:'detached'});
    await open.waitFor({state:'detached'});
  } finally { release() }
  await page.locator('#refresh').click();
  assert.equal(await page.locator('#attached-source').count(),0);
  assert.doesNotMatch(await page.locator('body').textContent(),/Review owner/);
});

for (const mobile of [false,true]) test('personal transcript detail syncs privately on '+(mobile?'mobile':'desktop'),async t=>{
  const state={key:'pi.transcript.detail',version:1,value:2,revision:0};
  const {page,room,btn,add,product,calls}=await openVroom(t,mobile,[modelProviders[0]],undefined,state);
  const writes=[];
  let drop=false;
  await page.route(origin+'/api',async route=>{
    const req=route.request(), request=req.postDataJSON();
    if (request.tool!=='preferences.save') return route.fallback();
    assert.equal(req.headers()['x-hashish-map'],secret);
    assert.deepEqual(Object.keys(request).sort(),['args','tool']);
    writes.push(request.args);
    if (request.args.revision!==state.revision) {
      return route.fulfill({status:403,json:{error:'Personal preference changed'}});
    }
    state.revision++;
    state.value=request.args.value;
    if (drop) return route.abort();
    return route.fulfill({json:state});
  });
  const provider=modelProviders[0].name,taskId=randomUUID();
  room.tasks.push({id:taskId,kind:'generation',actor:'mapper@'+product.user,provider,status:'running',attempt:1,
    preview:{model:'test',text:'Review in progress'},
    streamSteps:{before:[{kind:'thought',streaming:true}],after:[{kind:'call',name:'lookup'}]}});
  add(room,{action:'generate',taskId,provider,message:'Review release readiness.'});
  add(room,{action:'claim',taskId,attempt:1});
  add(room,{action:'tool_intent',taskId});
  add(room,{action:'tool_result',taskId});
  await btn('Refresh').click();
  const control=page.getByRole('combobox',{name:'Transcript detail'});
  const status=page.locator('#notice');
  const preview=page.locator('.room-live-preview');
  const draft=page.locator('#vroom-message');
  await preview.getByText('Thinking…').waitFor();
  assert.equal(await control.inputValue(),'2');
  await draft.fill('Unsent private draft');
  await control.selectOption('1');
  await preview.locator('summary').waitFor();
  assert.equal(await preview.locator('summary').textContent(),'Activity');
  assert.ok(await preview.getByText('Thinking…').isHidden());
  assert.ok(await preview.getByText('Review in progress').isVisible());
  assert.equal(await page.locator('.room-entries > details summary').textContent(),'3 steps');
  assert.deepEqual(writes,[{key:state.key,version:1,value:1,revision:0}]);
  await preview.locator('summary').click();
  await preview.getByText('Thinking…').waitFor();
  await control.selectOption('3');
  await preview.getByText('Thinking status',{exact:true}).waitFor();
  assert.ok(await preview.getByText('Preparing tool · lookup').isVisible());
  assert.equal(await page.locator('.room-entries > details summary').textContent(),'2 steps');
  // A stale save must refresh to the other session's choice, including
  // when no product revision has changed.
  Object.assign(state,{revision:3,value:4});
  await control.selectOption('2');
  await status.filter({hasText:'changed elsewhere'}).waitFor();
  assert.equal(await control.inputValue(),'4');
  assert.equal(await page.locator('.room-entries > details').count(),0);
  assert.ok(await preview.getByText('Thinking…').isVisible());
  assert.equal(await draft.inputValue(),'Unsent private draft');
  drop=true;
  await control.selectOption('1');
  await status.filter({hasText:'Could not confirm'}).waitFor();
  assert.equal(await control.inputValue(),'1');
  assert.equal(state.revision,4);
  assert.equal(writes.length,4);
  assert.equal(await draft.inputValue(),'Unsent private draft');
  // A quiet refresh compares the private revision even if the product,
  // map, permissions and room revision did not change.
  Object.assign(state,{revision:5,value:3});
  await page.clock.fastForward(21000);
  await preview.getByText('Thinking status',{exact:true}).waitFor();
  assert.equal(await control.inputValue(),'3');
  assert.equal(await draft.inputValue(),'Unsent private draft');
  assert.equal(writes.length,4);
  state.version=2;
  await btn('Refresh').click();
  await control.waitFor({state:'detached'});
  // The preference control is removed during render. LiveRows delivers
  // the fallback preview on the next frame for a reader following the end.
  await preview.getByText('Review in progress',{exact:true}).waitFor({state:'visible'});
  assert.ok(await preview.getByText('Thinking…',{exact:true}).isVisible());
  assert.equal(await preview.locator('summary').count(),0);
  assert.equal(await control.count(),0);
  assert.equal(await draft.inputValue(),'Unsent private draft');
  assert.equal(calls.filter(r=>r.tool==='vroom.write' && r.args.action!=='create').length,0);
  assert.ok(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth));
});

for (const mobile of [false,true]) test('account language keeps drafts and reconciles without replay on '+(mobile?'mobile':'desktop'),async t=>{
  const profile={key:'pi.chrome.language',version:1,value:'nl-NL',revision:3};
  const detail={key:'pi.transcript.detail',version:1,value:2,revision:0};
  const presentation={locale:'en',dir:'ltr',formats:'en-US',scheme:'system',labels:{
    'pi.chrome.unavailable':'{tag} (unavailable)','pi.chrome.browserLanguage':'Browser language',
    'vroom.changed':'Settings changed elsewhere.','vroom.failed':'Could not confirm the change.',
  },settings:{selected:'nl-NL',language:profile,theme:{key:'pi.chrome.theme',version:1,value:'system',revision:0},
    unavailable:true,options:[{value:'de',label:'Deutsch'},{value:'ja',label:'日本語'}]}};
  const {page,calls}=await openVroom(t,mobile,[],undefined,detail,presentation);
  const box=page.locator('#vroom-message'), sheet=page.locator('#personal-settings');
  const choice=page.locator('[data-preference-choice="pi.chrome.language"]');
  const writes=[];
  await page.route(origin+'/api',async route=>{
    const request=route.request().postDataJSON();
    if (request.tool!=='preferences.save') return route.fallback();
    writes.push(request);
    if (writes.length===1) {
      Object.assign(profile,{revision:4,value:'de'});
      Object.assign(presentation.settings,{selected:'de',unavailable:false});
      presentation.locale='de';
      return route.fulfill({status:403,json:{error:'Personal preference changed'}});
    }
    Object.assign(profile,{revision:5,value:null});
    Object.assign(presentation.settings,{selected:'',unavailable:false});
    presentation.locale='en';
    return route.abort();
  });
  await box.fill('Private draft · <strong>not markup</strong>');
  await page.locator('#preferences').click();
  assert.equal(await choice.locator('strong').textContent(),'nl-NL (unavailable)');
  await choice.click();
  await page.locator('[data-pick-option="ja"]').click();
  await page.locator('#problem').filter({hasText:'changed elsewhere'}).waitFor();
  assert.equal(await choice.locator('strong').textContent(),'Deutsch');
  assert.equal(await page.locator('html').getAttribute('lang'),'de');
  await choice.click();
  await page.locator('[data-pick-option=""]').click();
  await page.locator('#problem').filter({hasText:'Could not confirm'}).waitFor();
  assert.equal(await choice.locator('strong').textContent(),'Browser language');
  assert.equal(await page.locator('html').getAttribute('lang'),'en');
  assert.deepEqual(writes,[
    {tool:'preferences.save',args:{key:profile.key,version:1,value:'ja',revision:3}},
    {tool:'preferences.save',args:{key:profile.key,version:1,value:null,revision:4}},
  ]);
  await choice.click();
  delete presentation.settings;
  await page.clock.fastForward(21000);
  await sheet.waitFor({state:'detached'});
  assert.ok(await page.locator('#preferences').isHidden());
  assert.equal(await box.inputValue(),'Private draft · <strong>not markup</strong>');
  assert.equal(writes.length,2);
  assert.equal(calls.filter(r=>r.tool==='vroom.write' && r.args.action!=='create').length,0);
});

registerFacetTests({openMap,dispatch,returns,origin});
registerPageSlotTests({openMap,dispatch,returns});
