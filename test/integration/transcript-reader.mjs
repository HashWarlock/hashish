// Serve the actual V canvas with a synthetic, read-only room. A launch
// credential stays in the pipe and the tab, never in the test log.
import assert from 'node:assert/strict';
import {spawn} from 'node:child_process';
import {once} from 'node:events';
import {resolve} from 'node:path';
import {createInterface} from 'node:readline';
import {chromium,firefox,webkit} from 'playwright';

const engine = process.env.HASHISH_READER_ENGINE || 'chromium';
const driver = {chromium,firefox,webkit}[engine];
const worker = spawn(resolve(process.argv[2] || 'bin/room-reader'),['--transcript'],
  {stdio:['ignore','pipe','inherit']});
const exited = once(worker,'exit');
const lines = createInterface({input:worker.stdout});
let browser;
try {
  const [address] = await Promise.race([once(lines,'line',{signal:AbortSignal.timeout(15000)}),
    exited.then(() => {throw Error('Reader fixture exited early')})]);
  assert.ok(/^http:\/\/127\.0\.0\.1:\d+\/#([0-9a-f]{64})$/.test(address));
  const origin = new URL(address).origin;
  browser = await driver.launch({headless:true,executablePath:
    engine === 'chromium' ? process.env.CHROMIUM_PATH : driver.executablePath()});
  for (const phone of [false,true]) {
    const errors = [];
    const page = await browser.newPage({viewport:phone ? {width:390,height:844} : {width:1366,height:900},
      isMobile:phone && engine !== 'firefox',hasTouch:phone,serviceWorkers:'block'});
    page.setDefaultTimeout(10000);
    page.on('pageerror',e => errors.push(e.name));
    page.on('dialog',async d => {errors.push('Unexpected dialog'); await d.dismiss()});
    await page.route('**/*',route => {
      const url = new URL(route.request().url());
      if (url.origin !== origin || url.pathname === '/x') {
        errors.push('Unexpected request');
        return route.abort();
      }
      return route.continue();
    });
    await page.goto(address).catch(() => {throw Error('Reader fixture navigation failed')});
    const activate = async el => phone ? el.tap() : el.click();
    await activate(page.getByRole('button',{name:'Dispatch · View product',exact:true}));
    assert.ok(page.url() === origin + '/');
    const reading = page.waitForResponse(res => res.url() === origin + '/api' &&
      res.request().headers()['x-hashish-transcript'] === '1');
    await activate(page.locator('.room-preview [data-room]'));
    const response = await reading;
    assert.equal(response.status(),200);
    const payload = await response.json();
    assert.equal(payload.view,'transcript-1');
    assert.deepEqual(payload.messages.map(m => m.index),[2,0]);
    const log = page.locator('.vroom-log');
    const quote = log.locator('blockquote[data-transcript-quoted]');
    await quote.first().waitFor();
    assert.deepEqual(await quote.allTextContents(),['Queue policy read_me 🧪','<img src=x onerror=alert(1)>']);
    assert.deepEqual(await log.locator('.room-post .body').allTextContents(),[
      'Queue policy read_me 🧪','Who owns the handoff?', '```text\n> code stays literal\n```',
      'Before','<img src=x onerror=alert(1)>','After','> Assistant output stays literal.',
    ]);
    assert.equal(await log.locator('.body :is(img,a,script),.room-response blockquote').count(),0);
    assert.equal(await page.locator('#vroom-message').count(),0);
    assert.ok(await log.evaluate(el => el.scrollWidth <= el.clientWidth + 1));
    const check = await page.evaluate(async () => {
      const {id,product} = vrooms.current;
      const before = await request('vroom.read',{id},product);
      const statuses = [];
      for (const [target,room] of [['other',id],[product,crypto.randomUUID()]]) {
        try {await request('vroom.read',{id:room},target,undefined,true); statuses.push(200)}
        catch (error) {statuses.push(error.status)}
      }
      return {before,statuses};
    });
    assert.deepEqual(check.before,payload.snapshot);
    assert.deepEqual(check.statuses,[403,403]);
    assert.equal(check.before.entries[0].message,'> **Queue** [policy](private)\n> `read_me` 🧪\n\nWho owns the handoff?');
    assert.deepEqual(errors,[]);
    console.log('PASS',engine,browser.version(),phone ? 'phone layout' : 'desktop',
      'authorized quotes, literal HTML, code fences, unmodified snapshot, room and product refusals');
    await page.close();
  }
} finally {
  lines.close();
  worker.kill();
  await browser?.close();
  await exited;
}
