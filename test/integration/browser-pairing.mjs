import {readFileSync} from 'node:fs';
import {join} from 'node:path';
import assert from 'node:assert/strict';

// Keep both launcher and browser credentials out of screenshots, assertion
// diagnostics and Playwright navigation logs, including on failed requests.
export async function exerciseBrowserPairing(mapper,user,root,readEvents) {
  const { chromium } = await import('playwright');
  const browser = await chromium.launch({executablePath:process.env.CHROMIUM_PATH});
  const {origin,hash} = new URL(mapper.href);
  const errors = [];
  try {
    async function profile(href) {
      const page = await browser.newPage({serviceWorkers:'block'});
      page.setDefaultTimeout(12000);
      page.on('pageerror',e => errors.push(e.name));
      await page.context().route('**/*',route => {
        const request = route.request();
        const url = new URL(request.url());
        if (url.origin !== origin || url.search || url.hash ||
            /vroom-(pair|tab)\./.test(request.postData() || '')) {
          errors.push('Unexpected request');
          return route.abort();
        }
        return route.continue();
      });
      try { await page.goto(href); } catch { throw new Error('Could not open local Vroom'); }
      return page;
    }
    async function verify(page) {
      await page.locator('#preferences').waitFor();
      assert.ok(page.url() === origin+'/');
      const [response] = await Promise.all([
        page.waitForResponse(r=>r.url()===origin+'/api' && r.request().postDataJSON()?.tool==='map.view'),
        page.click('#refresh'),
      ]);
      assert.equal(response.status(),200);
      assert.equal((await response.json()).products[0].user,user);
      assert.ok(await page.evaluate(()=>!localStorage.length && !sessionStorage.length && !document.cookie));
      return response.request().headers()['x-hashish-map'];
    }
    const primary = await profile(mapper.href);
    assert.ok(await verify(primary) === hash.slice(1));
    await primary.click('#preferences');
    const issue = async () => {
      await primary.click('#pair-browser');
      const link = primary.locator('#pair-link');
      await link.waitFor();
      const url = await link.inputValue();
      assert.ok(url.startsWith(origin+'/#vroom-pair.') && !url.includes(hash.slice(1)));
      return url;
    };
    const offer = await issue();
    const child = await profile(offer);
    const key = await verify(child);
    assert.ok(/^vroom-tab\.[a-f0-9]{64}$/.test(key));
    await child.click('#preferences');
    await child.getByText('Paired browser',{exact:true}).waitFor();
    assert.equal(await child.locator('#pair-browser,#disconnect-browsers').count(),0);
    await child.click('#dismiss');
    for (const action of ['issue','revoke']) {
      const response = await fetch(origin+'/pair/'+action,{method:'POST',body:'{}',
        headers:{origin,'content-type':'application/json','x-hashish-map':key}});
      assert.equal(response.status,403);
    }
    async function reject(url) {
      const replay = await profile(url);
      await replay.locator('#notice.error').waitFor();
      assert.ok(replay.url() === origin+'/');
      assert.ok((await replay.locator('#notice').textContent()).includes('Browser link unavailable'));
      assert.ok(await replay.locator('main').isHidden());
      await replay.context().close();
    }
    await reject(offer);
    const pending = await issue();
    await primary.click('#disconnect-browsers');
    await primary.locator('.pairing-controls [role=status]').filter({hasText:'disconnected'}).waitFor();
    assert.ok(!await primary.locator('#pair-link').inputValue());
    await reject(pending);
    await child.click('#refresh');
    await child.locator('#notice.error').waitFor();
    assert.ok(await child.locator('main').isHidden());
    assert.ok(!await child.locator('#identity').textContent());
    await primary.click('#dismiss');
    assert.ok(await verify(primary) === hash.slice(1));
    const events = await readEvents();
    for (const action of ['issue','redeem','check','revoke']) {
      assert.ok(events.some(e=>e.action==='map.pair.'+action && e.agent==='mapper'
        && e.user===user && e.outcome==='success'),action);
    }
    const audit = readFileSync(join(root,'.hashstack/audit.sqlite'),'latin1');
    for (const token of [hash.slice(1),new URL(offer).hash.slice(1),new URL(pending).hash.slice(1),key]) {
      assert.ok(!audit.includes(token) && !JSON.stringify(events).includes(token));
    }
    assert.deepEqual(errors,[]);
  } finally {
    await browser.close();
  }
}
