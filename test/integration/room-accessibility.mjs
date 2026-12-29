// Browser-side checks for the accessibility tree presented to screen
// readers. No credentials or requests outside the map fixture.
import assert from 'node:assert/strict';
import test from 'node:test';
import {execFileSync} from 'node:child_process';

// Only the dedicated runner starts Xvfb and an isolated session bus. DOM
// events alone can move Chromium's focus without moving desktop focus.
export const screenReader = process.env.HASHISH_ROOM_ORCA === '1';
function keys(page) {
  if (!screenReader) return page.keyboard;
  assert.match(process.env.XAUTHORITY || '', /\/xvfb-run\.[^/]+\/Xauthority$/);
  assert.match(process.env.DISPLAY || '', /^:\d+$/);
  const send = (...args) => execFileSync('xdotool',args,{timeout:5000});
  return {
    async press(key) {
      const action = key==='Enter' || key==='Escape';
      if (action) await page.waitForTimeout(800);
      send('key','--clearmodifiers',({Enter:'Return','Control+a':'ctrl+a'})[key] || key);
      await page.waitForTimeout(action ? 1800 : key==='Tab' ? 900 : 160);
    },
    async type(text) {
      send('type','--clearmodifiers','--delay','85',text);
      await page.waitForTimeout(245);
    }
  };
}

async function tabTo(page, target, limit) {
  await target.waitFor();
  for (let i=0; i<=limit; i++) {
    if (await target.evaluate(el=>document.activeElement===el)) return i;
    if (i<limit) await keys(page).press('Tab');
  }
  assert.fail('Focus did not reach '+target+' from '+await page.evaluate(()=>document.activeElement.outerHTML.slice(0,120)));
}

async function create(page,card,btn) {
  if (screenReader) {
    await page.bringToFront();
    const session = await page.context().newCDPSession(page);
    await session.send('Emulation.setFocusEmulationEnabled',{enabled:false});
    // Allow the desktop reader to attach to the foreground Chromium window.
    await page.waitForTimeout(2200);
    for (let i=0; i<5 && !await page.evaluate(()=>document.hasFocus()); i++) {
      await keys(page).press('F6');
      await page.waitForTimeout(480);
    }
    assert.ok(await page.evaluate(()=>document.hasFocus()),'Desktop focus did not reach the map');
  }
  await tabTo(page,card,64);
  await keys(page).press('Enter');
  await tabTo(page,btn('New Vroom'),1);
  await keys(page).press('Enter');
  await page.getByRole('dialog',{name:'Create Vroom'}).waitFor();
  const title = page.getByRole('textbox',{name:'Vroom title'});
  await tabTo(page,title,0);
  await keys(page).type('   ');
  await keys(page).press('Enter');
  await page.getByRole('alert').filter({hasText:'Enter a title'}).waitFor();
  assert.equal(await title.inputValue(),'   ');
  await tabTo(page,title,0);
  await keys(page).press('Control+a');
  await keys(page).type('Queue reliability');
  await tabTo(page,btn('Create Vroom'),1);
  await keys(page).press('Enter');
}

export function registerRoomAccessTests(roomFixture) {
  // A screen reader may activate a control without moving DOM focus to it.
  // Exercise that event sequence separately from actual browser touch input.
  for (const mode of ['tap','unfocused activation']) test('Phone Vroom recovery by '+mode,async t=>{
    const activate = control => mode==='tap' ? control.tap() : control.evaluate(el=>el.click());
    const {page,btn,room,calls} = await roomFixture(t,{mobile:true,async create(page,card,btn) {
      await activate(card);
      await activate(btn('New Vroom'));
      const title = page.getByRole('textbox',{name:'Vroom title'});
      await title.fill('   ');
      await activate(btn('Create Vroom'));
      await page.getByRole('alert').filter({hasText:'Enter a title'}).waitFor();
      assert.equal(await title.inputValue(),'   ');
      assert.ok(await title.evaluate(el=>el===document.activeElement));
      await title.fill('Queue reliability');
      await activate(btn('Create Vroom'));
    }});
    const message = page.getByRole('textbox',{name:'Vroom message'});
    await message.waitFor();
    const focused = control => control.evaluate(el=>el===document.activeElement);
    assert.ok(await focused(message),'Focus the new room composer');
    assert.equal(calls.filter(c=>c.tool==='vroom.write').length,1);
    let attempts = 0;
    await page.route('**/api',async route=>{
      if (route.request().postDataJSON()?.tool==='vroom.context' && ++attempts===1) {
        return route.fulfill({status:409,json:{error:'Context changed. Try again.'}});
      }
      await route.fallback();
    });
    const build = btn('Build Vroom context');
    await activate(build);
    await page.getByRole('status').filter({hasText:'Context changed. Try again.'}).waitFor();
    assert.ok(await focused(build),'Focus the retry action');
    assert.equal(await build.getAttribute('aria-describedby'),'notice');
    await activate(build);
    const preview = page.getByRole('dialog',{name:'Vroom context'});
    await preview.getByRole('heading',{name:room.title}).waitFor();
    await preview.locator('.fact').filter({hasText:'Bounded queue'}).waitFor();
    assert.ok(await focused(btn('Close dialog')));
    await activate(btn('Close dialog'));
    await preview.waitFor({state:'hidden'});
    await page.locator('#build-vroom-context:focus').waitFor();
    assert.equal(await build.getAttribute('aria-describedby'),null);
    assert.equal(await page.locator('#notice').textContent(),'');
    assert.equal(attempts,2);
  });

  for (const change of ['account switch','grant withdrawal']) test('Phone Vroom recovery discards stale errors after '+change,async t=>{
    const {page,btn,product} = await roomFixture(t,{mobile:true});
    const next = 'sha256:'+'9'.repeat(64);
    const switchUser = change==='account switch';
    await page.route('**/api',async route=>{
      if (route.request().postDataJSON()?.tool!=='vroom.context') return route.fallback();
      if (switchUser) product.user = next;
      else product.permissions = product.permissions.filter(p=>p!=='vroom.context');
      await route.fulfill({status:409,json:{error:'Old account context changed.'}});
    });
    const build = btn('Build Vroom context');
    await build.evaluate(el=>el.click());
    await page.waitForFunction(({switchUser,next})=>!busy && product &&
      (switchUser ? product.user===next : !product.permissions.includes('vroom.context')),{switchUser,next});
    if (switchUser) {
      assert.equal(await build.evaluate(el=>el===document.activeElement),false);
      assert.equal(await build.getAttribute('aria-describedby'),null);
    } else assert.equal(await build.count(),0);
    assert.doesNotMatch(await page.locator('#notice').textContent(),/Old account/);
  });

  test('A successful report preserves a newer message error',async t=>{
    const {page,btn} = await roomFixture(t,{mobile:false});
    const build = btn('Build Vroom context');
    let fail = true;
    await page.route('**/api',async route=>{
      if (fail && route.request().postDataJSON()?.tool==='vroom.context') {
        fail = false;
        return route.fulfill({status:409,json:{error:'Context changed. Try again.'}});
      }
      return route.fallback();
    });
    await build.click();
    const status = page.locator('#notice');
    await status.filter({hasText:'Context changed. Try again.'}).waitFor();
    await page.locator('#vroom-message').fill('  ');
    await btn('Post message').click();
    await status.filter({hasText:'Enter a message'}).waitFor();
    await build.click();
    await btn('Close dialog').click();
    assert.equal(await status.textContent(),'Enter a message of 1 to 4,096 bytes.');
  });

  for (const mobile of [false,true]) test('Room accessibility tree and focus on '+(mobile?'phone viewport':'desktop'),async t=>{
    const {page,btn,calls,room} = await roomFixture(t,{mobile,create});
    const message = page.getByRole('textbox',{name:'Vroom message'});
    await tabTo(page,message,1);
    const build = btn('Build Vroom context');
    const tabs = await tabTo(page,build,32);
    const tree = await page.context().newCDPSession(page);
    await tree.send('Accessibility.enable');
    async function visibleNodes() {
      const {nodes} = await tree.send('Accessibility.getFullAXTree');
      return nodes.filter(n=>!n.ignored);
    }
    const before = await visibleNodes();
    assert.ok(before.some(n=>n.role.value==='button' && n.name.value==='Build Vroom context' &&
      n.properties.some(p=>p.name==='focused' && p.value.value)));
    assert.ok(before.some(n=>n.role.value==='status' && n.properties.some(p=>p.name==='live' && p.value.value==='polite')));
    // A rejected first request triggers an authenticated refresh and may
    // replace the original control. Retrying should require only Enter.
    let failed = false;
    await page.route('**/api',async route=>{
      if (!failed && route.request().postDataJSON()?.tool==='vroom.context') {
        failed = true;
        return route.fulfill({status:409,json:{error:'Context changed. Try again.'}});
      }
      await route.fallback();
    });
    await keys(page).press('Enter');
    await page.getByRole('status').filter({hasText:'Context changed. Try again.'}).waitFor();
    assert.ok(failed);
    await page.locator('#build-vroom-context:focus').waitFor();
    const retry = (await visibleNodes()).find(n=>n.role.value==='button' && n.name.value==='Build Vroom context');
    assert.equal(retry?.description?.value,'Context changed. Try again.');
    await keys(page).press('Enter');
    const dialog = page.getByRole('dialog',{name:'Vroom context'});
    await dialog.waitFor();
    await tabTo(page,btn('Close dialog'),0);
    const shown = await visibleNodes();
    assert.ok(shown.some(n=>n.role.value==='dialog' && n.name.value==='Vroom context'));
    assert.ok(shown.some(n=>n.role.value==='heading' && n.name.value===room.title));
    assert.ok(shown.some(n=>n.name?.value?.includes('Bounded queue')));
    assert.ok(!shown.some(n=>n.role.value==='textbox' && n.name.value==='Vroom message'));
    await keys(page).press('Escape');
    await dialog.waitFor({state:'hidden'});
    await page.locator('#build-vroom-context:focus').waitFor();
    await tabTo(page,build,0);
    assert.equal(await build.getAttribute('aria-describedby'),null);
    // Closing a modal exposes live regions again. Orca can announce the
    // old status even after the button has lost its description.
    assert.equal(await page.locator('#notice').textContent(),'');
    assert.ok(!(await visibleNodes()).some(n=>n.name?.value==='Context changed. Try again.'));
    assert.equal(calls.filter(c=>c.tool==='vroom.context').length,1);
    assert.deepEqual(calls.find(c=>c.tool==='vroom.context').args,{id:room.id,revision:room.revision});
    t.diagnostic('Composer to context · '+tabs+' Tab presses');
  });
}
