import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {readFileSync} from 'node:fs';
import test from 'node:test';

const source=readFileSync(new URL('../../hashish/internal/canvas/rooms.js',import.meta.url),'utf8').replaceAll('\r\n','\n');
const digest=createHash('sha256').update(source).digest('hex');
const wrapper='chordFacet("vroom.rooms","sha256:'+digest+'",'+source+'\n);\n';
const rooms={entry:{name:'vroom.rooms',digest:'sha256:'+digest,url:'/facets/vroom.rooms/'+digest+'.js',
  integrity:'sha256-'+createHash('sha256').update(wrapper).digest('base64')},wrapper};
const coding=JSON.parse(readFileSync(new URL('../../hashish/internal/chord/testdata/pi-registered.json',import.meta.url))).cases[0];
export const approved=[coding,rooms];
const code=' [data-app-tile="coding"]', directory=' [data-app-tile="rooms"]';
const toggle='[data-shortcut="vroom.components"]';
function fixtures() {
  const ids=['dispatch','returns'];
  const presentation={locale:'en',scheme:'system',slotOwner:'c'.repeat(64),
    slotParts:{dispatch:'a'.repeat(64),returns:'b'.repeat(64)},
    facets:{'vroom.components':ids,'vroom.rooms':ids}};
  const facet=approved.map(({entry,wrapper})=>({entry:{...entry},script:wrapper,count:0}));
  const prepare=products=>products.forEach(p=>{p.permissions.push('vroom.read');p.vrooms=[];});
  return {presentation,facet,prepare};
}

export function registerPageSlotTests({openMap,dispatch,returns}) {
  for (const mobile of [false,true]) test('page slot hides one shortcut and restores it independently on '+(mobile?'touch':'desktop'),async t=>{
    const opts=fixtures();
    const {page,writes,open}=await openMap(t,{...opts,mobile});
    await page.locator(dispatch+code).click();
    await page.locator('.map-shortcuts summary').click();
    const first=page.locator(dispatch+code);
    const unrelated=await page.locator(returns+code).elementHandle();
    const other=await page.locator(dispatch+directory).elementHandle();
    await page.locator(toggle).uncheck();
    assert.equal(await first.count(),0);
    for (const el of [unrelated,other]) assert.ok(await el.evaluate(b=>b.isConnected));
    assert.deepEqual(await page.evaluate(()=>Object.keys(localStorage).map(key=>[key,JSON.parse(localStorage[key]).value])),
      [['pi.page-slot:'+'c'.repeat(64)+':vroom.components.visible:'+'a'.repeat(64),false]]);
    await page.locator(toggle).check();
    await first.waitFor();
    const visible=await first.elementHandle();
    const roomsToggle=page.locator('[data-shortcut="vroom.rooms"]');
    await roomsToggle.uncheck();
    assert.equal(await page.locator(dispatch+directory).count(),0);
    assert.ok(await visible.evaluate(b=>b.isConnected));
    assert.equal(await page.locator(returns+directory).count(),1);
    await roomsToggle.check();
    await page.locator(dispatch+directory).waitFor();
    await page.locator(toggle).uncheck();
    await open();
    await page.locator(returns+code).waitFor();
    assert.equal(await first.count(),0);
    assert.deepEqual(opts.facet.map(f=>f.count),[2,2]);
    await page.locator(dispatch+directory).click();
    assert.equal(await page.locator('[aria-label="Vroom product"]').inputValue(),'dispatch');
    assert.deepEqual(writes,[]);
  });

  test('page slot ignores retained buttons and controls after access changes',async t=>{
    const opts=fixtures();
    let products;
    const {page,writes}=await openMap(t,{...opts,prepare:list=>{products=list;opts.prepare(list);}});
    await page.locator(dispatch+code).click();
    await page.locator('.map-shortcuts summary').click();
    const checkbox=await page.locator('[data-shortcut="vroom.rooms"]').elementHandle();
    const stale=await page.locator(dispatch+directory).elementHandle();
    products[0].permissions=products[0].permissions.filter(p=>p!=='vroom.read');
    await page.locator('#refresh').click();
    await page.locator(dispatch+directory).waitFor({state:'detached'});
    await page.locator(returns+directory).waitFor();
    await page.locator(dispatch+code).waitFor();
    await stale.evaluate(b=>b.click());
    await checkbox.evaluate(b=>{b.checked=false;b.dispatchEvent(new Event('change'));});
    assert.equal(await page.evaluate(()=>localStorage.length),0);
    assert.equal(await page.locator('#rooms').getAttribute('aria-pressed'),'false');
    opts.presentation.facets={};
    await page.locator('#refresh').click();
    await page.locator('[data-app-tile]').first().waitFor({state:'detached'});
    assert.equal(await page.locator('[data-shortcut]').count(),0);
    assert.deepEqual(writes,[]);
  });

  test('page slot isolates another viewer on the same origin and validates the stored value',async t=>{
    const opts=fixtures();
    const {page,open}=await openMap(t,opts);
    await page.locator(dispatch+code).click();
    await page.locator('.map-shortcuts summary').click();
    await page.locator(toggle).uncheck();
    const first=opts.presentation.slotOwner;
    opts.presentation.slotOwner='d'.repeat(64);
    await page.locator('#refresh').click();
    await page.locator(dispatch+code).waitFor();
    opts.presentation.slotOwner=first;
    await page.locator('#refresh').click();
    await page.locator(returns+code).waitFor();
    await page.locator(dispatch+code).waitFor({state:'detached'});
    await page.evaluate(()=>{localStorage[localStorage.key(0)]='{"value":"false","version":1,"lastUse":1}';});
    await open();
    await page.locator(dispatch+code).waitFor();
  });

  test('page slot rejects a valid script that contributes the wrong action',async t=>{
    const opts=fixtures(),room=opts.facet[1];
    room.script=room.script.replace("action('rooms')","action('components')");
    room.entry.integrity='sha256-'+createHash('sha256').update(room.script).digest('base64');
    const {page}=await openMap(t,opts);
    await page.locator(dispatch+code).click();
    await page.waitForFunction(()=>!document.querySelector('script[src^="/facets/"]'));
    assert.equal(await page.locator(directory.trim()).count(),0);
    assert.equal(await page.locator('[data-shortcut="vroom.rooms"]').count(),0);
  });

  test('page slot keeps the current choice in memory on refused storage',async t=>{
    const {page,open,writes}=await openMap(t,fixtures());
    await page.evaluate(()=>{Storage.prototype.setItem=()=>{throw new DOMException('Full','QuotaExceededError');};});
    await page.locator(dispatch+code).click();
    await page.locator('.map-shortcuts summary').click();
    await page.locator(toggle).uncheck();
    assert.equal(await page.locator('.map-shortcuts [role=status]').textContent(),'Saved for this page only');
    await page.locator('#close-panel').click();
    await page.locator('#refresh').click();
    await page.locator(returns+code).waitFor();
    assert.equal(await page.locator(dispatch+code).count(),0);
    await open();
    await page.locator(dispatch+code).waitFor();
    assert.deepEqual(writes,[]);
  });
}
