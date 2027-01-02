// German page assertions extracted from the two pinned Pi tests. Run them
// against a signed-in Vroom app. The production key never leaves the tab.
import assert from 'node:assert/strict';
import {createRequire} from 'node:module';
import {desktop,phone} from './pi-translation-pages.mjs';

export async function translatedPages({start,first,peer}) {
  const {chromium}=createRequire(import.meta.url)('playwright');
  const app=await start(first), other=await start(peer);
  const browser=await chromium.launch({executablePath:process.env.CHROMIUM_PATH});
  const origin=new URL(app.href).origin;
  const errors=[],server=[];
  async function launch(locale,mobile){
    const page=await browser.newPage({locale,serviceWorkers:'block',isMobile:mobile,hasTouch:mobile,
      viewport:mobile?{width:390,height:844}:{width:1360,height:880}});
    page.setDefaultTimeout(15000);
    page.on('pageerror',e=>errors.push(e.name));
    page.on('response',r=>{if (!r.ok()) server.push(r.status());});
    await page.route('**/*',route=>{
      if (new URL(route.request().url()).origin===origin) return route.continue();
      errors.push('Unexpected origin');
      return route.abort();
    });
    await page.goto(app.href);
    await page.locator('#preferences:not([hidden])').waitFor();
    assert.equal(page.url(),origin+'/');
    assert.equal(await page.evaluate(()=>navigator.languages[0]),locale);
    return page;
  }
  try {
    const wide=await launch('de-DE',false);
    await wide.locator('#preferences').click();
    await wide.locator('[data-sign-in-out]').waitFor();
    await wide.evaluate(desktop,errors);
    const leave=wide.locator('[data-sign-in-out]');
    assert.ok(await leave.evaluate(el=>el===document.activeElement));
    await leave.click();
    const confirm=wide.locator('[data-confirm-sign-out]');
    await confirm.waitFor();
    assert.equal(await wide.locator('#heading').textContent(),'In diesem Browser abmelden?');
    assert.equal(await confirm.evaluate(el=>el===document.activeElement),false);
    await wide.locator('#content .link').click();
    assert.ok(await leave.evaluate(el=>el===document.activeElement));
    console.log('Pinned German desktop preferences, current browser, accessible sign-out and cancellation passed');
    let locale='',tab;
    await phone({assert,owner:first.HASHSTACK_AGENT,PHONE:'phone',meOver:(_,section)=>section,
      async openPage(){
        return {
          browser:{
            errors,
            // Use real browser locale contexts in place of overriding Navigator.
            call(method,{source}){
              assert.equal(method,'Page.addScriptToEvaluateOnNewDocument');
              const found=source.match(/=> \["(de-DE|en-US)"\]/);
              assert.ok(found);
              locale=found[1];
            },
            async wait(expression){
              // Vroom goes directly to the product map without a first-run intro.
              if(expression.includes('[data-home-view=')) return tab.locator('.product-node').first().waitFor();
              // Playwright compiles string predicates inside the page for
              // waitForFunction. Keep CSP intact and poll from the test runner.
              const deadline=Date.now()+10000;
              while(!await tab.evaluate(expression)){
                assert.ok(Date.now()<deadline,`Timed out waiting for ${expression}`);
                await new Promise(resolve=>setTimeout(resolve,50));
              }
            },
            click:sel=>tab.locator(sel).click(),
            evaluate:expr=>tab.evaluate(expr)
          },
          server:{errors:server},
          async open(section){
            assert.ok(['/','preferences','sign-ins'].includes(section));
            await tab?.close();
            tab=await launch(locale,true);
            if(section!=='/') await tab.locator('#preferences').click();
            if(section==='sign-ins') await tab.locator('[data-me-section="sign-ins"]').click();
            if(section==='/'){
              assert.equal(locale,'en-US');
              assert.equal(await tab.locator('html').getAttribute('lang'),'de');
            }
          },
          async close(){await tab?.close();}
        };
      }
    });
    console.log('Pinned German phone choice and coding tile over a fresh English browser passed');
    // The first tab can sign out after the preference changed in a second tab.
    await wide.locator('#dismiss').click();
    await wide.locator('#refresh').click();
    await wide.locator('#refresh:enabled').waitFor();
    await wide.locator('#preferences').click();
    await wide.locator('[data-preference-choice="pi.chrome.language"] strong').filter({hasText:'Deutsch'}).waitFor();
    await leave.click();
    await Promise.all([wide.waitForEvent('domcontentloaded'),confirm.click()]);
    await wide.locator('#notice.error').waitFor();
    assert.equal(await wide.locator('.product-node').count(),0);
    assert.equal(await wide.locator('#preferences').isVisible(),false);
    assert.equal(await wide.evaluate(()=>location.hash),'');
    const check=async client=>(await client.post('map.view',{uiLanguages:['en-US']})).presentation.locale;
    assert.equal(await check(app),'de');
    assert.equal(await check(other),'en');
    assert.deepEqual(errors,[]);
    assert.deepEqual(server,[]);
    console.log('Tab exit, surviving private settings and second principal isolation passed');
  } finally {await browser.close();}
}
