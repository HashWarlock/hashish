// Browser-side checks for the accessibility tree presented to screen
// readers. No credentials or requests outside the map fixture.
import assert from 'node:assert/strict';
import test from 'node:test';

async function tabTo(page, target, limit) {
  await target.waitFor();
  for (let i=0; i<=limit; i++) {
    if (await target.evaluate(el=>document.activeElement===el)) return i;
    if (i<limit) await page.keyboard.press('Tab');
  }
  assert.fail('Focus did not reach '+target+' from '+await page.evaluate(()=>document.activeElement.outerHTML.slice(0,120)));
}

async function create(page,card,btn) {
  await tabTo(page,card,64);
  await page.keyboard.press('Enter');
  await tabTo(page,btn('New Vroom'),1);
  await page.keyboard.press('Enter');
  await page.getByRole('dialog',{name:'Create Vroom'}).waitFor();
  const title = page.getByRole('textbox',{name:'Vroom title'});
  await tabTo(page,title,0);
  await page.keyboard.type('   ');
  await page.keyboard.press('Enter');
  await page.getByRole('alert').filter({hasText:'Enter a title'}).waitFor();
  assert.equal(await title.inputValue(),'   ');
  await tabTo(page,title,0);
  await page.keyboard.press('Control+a');
  await page.keyboard.type('Queue reliability');
  await tabTo(page,btn('Create Vroom'),1);
  await page.keyboard.press('Enter');
}

export function registerRoomAccessTests(roomFixture) {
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
    await page.keyboard.press('Enter');
    await page.getByRole('status').filter({hasText:'Context changed. Try again.'}).waitFor();
    assert.ok(failed);
    await page.locator('#build-vroom-context:focus').waitFor();
    await page.keyboard.press('Enter');
    const dialog = page.getByRole('dialog',{name:'Vroom context'});
    await dialog.waitFor();
    await tabTo(page,btn('Close dialog'),0);
    const shown = await visibleNodes();
    assert.ok(shown.some(n=>n.role.value==='dialog' && n.name.value==='Vroom context'));
    assert.ok(shown.some(n=>n.role.value==='heading' && n.name.value===room.title));
    assert.ok(shown.some(n=>n.name?.value?.includes('Bounded queue')));
    assert.ok(!shown.some(n=>n.role.value==='textbox' && n.name.value==='Vroom message'));
    await page.keyboard.press('Escape');
    await dialog.waitFor({state:'hidden'});
    await page.locator('#build-vroom-context:focus').waitFor();
    await tabTo(page,build,0);
    assert.equal(calls.filter(c=>c.tool==='vroom.context').length,1);
    assert.deepEqual(calls.find(c=>c.tool==='vroom.context').args,{id:room.id,revision:room.revision});
    t.diagnostic('Composer to context · '+tabs+' Tab presses');
  });
}
