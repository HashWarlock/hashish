import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {readFileSync} from 'node:fs';
import test from 'node:test';

const facetCases = JSON.parse(readFileSync(new URL('../../hashish/internal/chord/testdata/pi-registered.json',import.meta.url))).cases;
const componentAction = '[data-app-tile="coding"]';
function assetFixture(row) {
  return {entry:{...row.entry},script:row.actual,fail:row.label==='error',count:0};
}
function facetView(ids=['dispatch','returns']) {
  return {facets:{'vroom.components':ids},locale:'en',scheme:'system'};
}
async function settledAsset(page,fixture) {
  await page.waitForFunction(()=>!document.querySelector('script[src^="/facets/"]'));
  assert.equal(fixture.count,1);
}

// Use the same browser, map fixtures and CSP as the rest of the canvas tests.
export function registerFacetTests({openMap,dispatch,returns,origin}) {
  for (const row of facetCases) {
    test('registered facet matches Chord for '+row.label, async t => {
      const facet=assetFixture(row);
      const {page,writes}=await openMap(t,{facet,presentation:facetView()});
      await settledAsset(page,facet);
      const slot=page.locator(componentAction);
      assert.equal(await slot.count(),row.accepted ? 2 : 0);
      if (row.accepted) await slot.first().click();
      else await page.locator(dispatch+' .node-main').click();
      await page.locator('[data-section="components"]'+(row.accepted?'[open]':'')).waitFor();
      assert.equal(facet.count,1);
      assert.deepEqual(writes,[]);
    });
  }

  for (const mode of ['duplicate','different plugin then correct','invalid callback','wrong action','second action','integrity']) {
    test('registered facet refuses '+mode,async t=>{
      const facet=assetFixture(facetCases[0]);
      const published=facet.script;
      if (mode==='duplicate') facet.script+=published;
      if (mode==='different plugin then correct') facet.script=published.replace('vroom.components','other.web')+published;
      if (mode==='invalid callback') facet.script='chordFacet("vroom.components","'+facet.entry.digest+'",null);';
      if (mode==='wrong action') facet.script=published.replace("action('components')","action('write')");
      if (mode==='second action') facet.script=published.replace("slot => slot.action('components')",
        "slot => {slot.action('components');slot.action('components');}");
      if (mode==='integrity') facet.script='globalThis.untrustedFacetRan=true;\n'+published;
      else facet.entry.integrity='sha256-'+createHash('sha256').update(facet.script).digest('base64');
      const {page,writes}=await openMap(t,{facet,presentation:facetView(),mobile:true});
      await settledAsset(page,facet);
      assert.equal(await page.locator(componentAction).count(),0);
      assert.equal(await page.evaluate(()=>globalThis.untrustedFacetRan),undefined);
      await page.locator(dispatch+' .node-main').click();
      await page.locator('#overview').waitFor();
      assert.deepEqual(writes,[]);
    });
  }

  test('registered facet follows product access, retires old shortcuts and reloads after a failure',async t=>{
    const facet=assetFixture(facetCases[0]), presentation=facetView(['dispatch']);
    const {page,writes}=await openMap(t,{facet,presentation});
    const slot=page.locator(componentAction);
    await slot.waitFor();
    assert.equal(await page.locator(dispatch+' '+componentAction).count(),1);
    assert.equal(await page.locator(returns+' '+componentAction).count(),0);
    const original=await slot.elementHandle();
    presentation.facets={};
    await page.locator('#refresh').click();
    await slot.waitFor({state:'detached'});
    await original.evaluate(button=>button.click());
    assert.equal(await page.locator('[data-section="components"][open]').count(),0);
    presentation.facets=facetView(['returns']).facets;
    facet.fail=true;
    const failed=page.waitForEvent('requestfailed',r=>r.url()===origin+facet.entry.url);
    await page.locator('#refresh').click();
    await failed;
    await page.waitForFunction(()=>!document.querySelector('#refresh').disabled && !document.querySelector('script[src^="/facets/"]'));
    assert.equal(facet.count,2);
    assert.equal(await slot.count(),0);
    facet.fail=false;
    await page.locator('#refresh').click();
    await page.locator(returns+' '+componentAction).waitFor();
    assert.equal(await slot.count(),1);
    assert.equal(facet.count,3);
    assert.deepEqual(writes,[]);
  });

  test('registered facet late script cannot restore withdrawn controls',async t=>{
    const facet=assetFixture(facetCases[0]), presentation=facetView();
    let finish;
    facet.wait=new Promise(resolve=>{finish=resolve;});
    const {page,writes}=await openMap(t,{facet,presentation});
    try {
      await page.locator('script[src^="/facets/"]').waitFor({state:'attached'});
      presentation.facets={};
      await page.locator('#refresh').click();
      await page.waitForFunction(()=>!document.querySelector('script[src^="/facets/"]'));
      const response=page.waitForResponse(r=>r.url().includes('/facets/'));
      finish();
      await response;
      assert.equal(facet.count,1);
      await page.locator(dispatch+' .node-main').click();
      await page.locator('#overview').waitFor();
      assert.equal(await page.locator(componentAction).count(),0);
      assert.deepEqual(writes,[]);
    } finally {finish();}
  });

  test('registered facet never loads from a product supplied path or an absent approval',async t=>{
    const facet=assetFixture(facetCases[0]);
    const presentation=facetView([]);
    presentation.facets['other.web']=['dispatch'];
    presentation.facets.url='https://untrusted.invalid/plugin.js';
    const {page}=await openMap(t,{facet,presentation});
    await page.locator(dispatch+' .node-main').click();
    assert.equal(facet.count,0);
    assert.equal(await page.locator(componentAction).count(),0);
  });
}
