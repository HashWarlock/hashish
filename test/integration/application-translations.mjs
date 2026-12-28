import assert from 'node:assert/strict';
import {createRequire} from 'node:module';
import {readFileSync} from 'node:fs';
import {approved} from './page-slots.mjs';

// Exercise the compiled V host with two independent OS sign-ins for
// one person and a separate reader. Never copy launcher URLs into logs.
export async function exerciseLanguages(mapper,second,curator) {
  const {chromium}=createRequire(import.meta.url)('playwright');
  const browser=await chromium.launch({executablePath:process.env.CHROMIUM_PATH});
  const directory=new URL('../../hashish/internal/roomlocale/',import.meta.url);
  const {words}=JSON.parse(readFileSync(new URL('catalogs.json',directory)));
  const own=JSON.parse(readFileSync(new URL('vroom.json',directory)));
  const failures=[];
  const loads=new Map();
  async function approvedShortcut(page) {
    for (const action of ['coding','rooms']) await page.locator('[data-app-tile="'+action+'"]').first().waitFor();
    const responses=loads.get(page);
    assert.equal(responses.length,approved.length);
    for (const pinned of approved) {
      const response=responses.find(r=>new URL(r.url()).pathname===pinned.entry.url);
      assert.ok(response);
      assert.equal(response.status(),200);
      assert.equal(response.request().headers()['x-hashish-map'],undefined);
      assert.equal(response.headers()['cross-origin-resource-policy'],'same-origin');
      assert.equal(await response.text(),pinned.wrapper);
    }
  }
  const option=name=>'[data-pick-option="'+name+'"]';
  const control=name=>'[data-preference-choice="pi.chrome.'+name+'"]';
  async function open(app,locale,phone) {
    const page=await browser.newPage({locale,serviceWorkers:'block',isMobile:phone,hasTouch:phone,
      viewport:phone?{width:390,height:844}:{width:1360,height:880}});
    page.setDefaultTimeout(10000);
    loads.set(page,[]);
    page.on('response',response=>{
      if (new URL(response.url()).pathname.startsWith('/facets/')) loads.get(page).push(response);
    });
    const origin=new URL(app.href).origin;
    page.on('pageerror',e=>failures.push(e.name));
    await page.route('**/*',route=>{
      if (new URL(route.request().url()).origin===origin) return route.continue();
      failures.push('external request');
      return route.abort();
    });
    await page.goto(app.href);
    await page.locator('#preferences:not([hidden])').waitFor();
    assert.equal(page.url(),origin+'/');
    return page;
  }
  async function prefs(page) {
    await page.locator('#preferences').click();
    await page.locator(control('language')).waitFor();
  }
  async function choose(page,name,value) {
    await page.locator(control(name)).click();
    const item=page.locator(option(value));
    await item.waitFor();
    await item.click();
    await page.locator(control(name)).waitFor();
    assert.equal(await page.locator('#problem').textContent(),'');
  }
  async function assertPage(page,tag) {
    const chrome=words[tag].catalogs['pi.chrome'];
    assert.equal(await page.locator('html').getAttribute('lang'),tag);
    assert.equal(await page.locator('html').getAttribute('dir'),'ltr');
    assert.equal(await page.locator('#canvas').textContent(),own[tag].map);
    assert.equal(await page.locator('#refresh').getAttribute('aria-label'),own[tag].refresh);
    assert.equal(await page.locator('[data-sign-in-group="here"] h3').textContent(),chrome.thisBrowser);
    assert.equal(await page.locator(control('theme')+' > span:first-child').textContent(),chrome.theme);
    assert.equal(await page.locator(control('language')+' > span:first-child').textContent(),chrome.language);
    assert.ok(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth &&
      document.querySelector('dialog').scrollWidth<=document.querySelector('dialog').clientWidth));
  }
  try {
    const phone=await open(mapper,'de-DE',true);
    await prefs(phone);
    await assertPage(phone,'de');
    assert.equal(await phone.locator(control('language')+' strong').textContent(),'Browsersprache');
    await choose(phone,'language','de');
    assert.equal(await phone.locator(control('language')+' strong').textContent(),'Deutsch');
    await choose(phone,'theme','dark');
    assert.equal(await phone.locator('html').getAttribute('data-scheme'),'dark');
    // Reopen on a different browser and OS sign-in, with English device preferences.
    const desktop=await open(second,'en-US',false);
    await prefs(desktop);
    await assertPage(desktop,'de');
    assert.equal(await desktop.locator('html').getAttribute('data-scheme'),'dark');
    assert.equal(await desktop.locator(control('language')+' strong').textContent(),'Deutsch');
    assert.equal((await curator.post('map.view',{uiLanguages:['en-US']})).presentation.locale,'en');
    const before=await mapper.post('map.view');
    for (const tag of ['ja','ko','zh-Hans','zh-Hant','fr','es','en']) {
      await choose(desktop,'language',tag);
      await assertPage(desktop,tag);
      assert.equal(await desktop.locator(control('language')+' strong').textContent(),words[tag].name);
    }
    await choose(desktop,'theme','light');
    assert.equal(await desktop.locator('html').getAttribute('data-scheme'),'light');
    await choose(desktop,'theme','system');
    await choose(desktop,'language','');
    await desktop.locator('#dismiss').click();
    await phone.locator('#dismiss').click();
    await phone.locator('#refresh').click();
    await phone.locator('html[lang=de][data-scheme=system]').waitFor();
    await prefs(phone);
    assert.equal(await phone.locator(control('language')+' strong').textContent(),'Browsersprache');
    await phone.locator('#dismiss').click();
    await approvedShortcut(phone);
    await approvedShortcut(desktop);
    const coding=phone.locator('[data-app-tile="coding"]').first();
    assert.equal(await coding.textContent(),'Programmieren');
    await coding.click();
    await phone.locator('[data-section="components"][open]').waitFor();
    await phone.locator('.map-shortcuts summary').click();
    await phone.locator('[data-shortcut="vroom.components"]').uncheck();
    assert.equal(await coding.count(),0);
    assert.equal(await desktop.locator('[data-app-tile="coding"]').count(),1);
    const keys=await phone.evaluate(()=>Object.keys(localStorage).filter(k=>k.startsWith('pi.page-slot:')));
    assert.equal(keys.length,1);
    assert.match(keys[0],/^pi\.page-slot:[a-f0-9]{64}:vroom\.components\.visible:[a-f0-9]{64}$/);
    assert.ok(!keys[0].includes(before.products[0].user.slice(7)));
    await phone.locator('#close-panel').click();
    await phone.locator('[data-app-tile="rooms"]').click();
    assert.equal(await phone.locator('[aria-label="Vroom product"]').inputValue(),before.products[0].id);
    assert.equal((await mapper.post('map.view')).index.root,before.index.root);
    assert.deepEqual(failures,[]);
    console.log('Verified eight interface languages, themes, reset, isolated sign-ins and both approved shortcuts once per browser');
  } finally { await browser.close(); }
}
