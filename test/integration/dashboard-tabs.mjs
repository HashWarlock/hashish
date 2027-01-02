// One real signed-in map with a temporary V catalog and SQLite dashboard.
// No site, OIDC provider, remote user or browser extension is required.
import assert from 'node:assert/strict';
import {join} from 'node:path';

export async function checkDashboardTabs(page,request,switches) {
  const host=page.locator('#dashboard-host'),groups=host.locator('[data-pane-group]');
  const current=host.locator('.tab-group.current .group-tab[aria-selected=true]');
  const cards=host.locator('.tile:visible'),bar=host.locator('.divider').first();
  const input=host.getByLabel('Dashboard command');
  const get=()=>request('dashboard.read',{view:'panes'});
  const idle=()=>page.waitForFunction(()=>!dashboardView.view?.saving);
  // A final isConnected check misses a removed and reinserted frame.
  const watch=async element=>element.evaluate(el=>{
    el.dataset.draft='kept';
    const visitor=records=>{
      if(records.some(r=>[...r.removedNodes].some(n=>n===el||n.contains(el))))el.dataset.detached='yes';
    };
    const observer=new MutationObserver(visitor);
    observer.observe(el.getRootNode(),{subtree:true,childList:true});
    el.stopWatching=()=>{
      visitor(observer.takeRecords());observer.disconnect();
      return el.isConnected&&!el.dataset.detached&&el.dataset.draft==='kept';
    };
  });
  const chord=async key=>{
    await page.keyboard.press('Control+;');
    await page.keyboard.press(key);
    await idle();
  };
  const shot=async name=>{
    if(process.env.HASHISH_TAB_CAPTURES)
      await host.screenshot({path:join(process.env.HASHISH_TAB_CAPTURES,name+'.png'),animations:'disabled'});
  };
  const drag=async (from,to,u,v)=>{
    const a=await from.boundingBox(),b=await to.boundingBox();
    await page.mouse.move(a.x+a.width/2,a.y+a.height/2);
    await page.mouse.down();
    await page.mouse.move(b.x+u*b.width,b.y+v*b.height,{steps:14});
    await page.mouse.up();
    await idle();
  };
  await page.locator('#dashboard').click();
  await cards.first().waitFor();
  const flat=await request('dashboard.read');
  const shortcut=()=>request('dashboard.read',{view:'shortcuts'});
  const editor=async()=>{
    await host.getByRole('button',{name:'Keyboard shortcuts',exact:true}).click();
    await host.getByRole('button',{name:'Customize shortcuts'}).click();
    await host.locator('.key-action').first().waitFor();
  };
  const focused=()=>host.locator('.tile[aria-pressed=true]').first().focus();
  const chordKey=()=>page.keyboard.press('Control+Shift+k');
  const closeKeys=()=>host.locator('.dialog-head button').click();
  await editor();
  const chatKey=host.getByRole('combobox',{name:'Focus chat'});
  await host.getByPlaceholder('Find a command').fill('chat');
  assert.equal(await host.locator('.key-action').count(),1);
  await chatKey.selectOption('c');
  await host.locator('.key-status').filter({hasText:'Focus chat'}).waitFor();
  await host.getByPlaceholder('Find a command').clear();
  const split=host.getByRole('combobox',{name:'Split right'});
  const mine=await shortcut();
  assert.equal(mine.actions.find(row=>row.action==='chat').key,'c');
  assert.equal(await split.locator('option[value=c]').evaluate(el=>el.disabled),true);
  if(process.env.HASHISH_KEYS_CAPTURE)
    await host.locator('dialog').screenshot({path:process.env.HASHISH_KEYS_CAPTURE,animations:'disabled'});
  await closeKeys();
  await page.locator('#canvas').click();
  await page.locator('#dashboard').click();
  await cards.first().waitFor();
  await page.waitForFunction(()=>dashboardView.view?.shortcuts?.revision>0);
  await focused();
  await chordKey();
  await page.keyboard.press('c');
  assert.ok(await input.evaluate(e=>e.matches(':focus')));
  await chordKey();
  await page.keyboard.press('c');
  assert.equal(await input.inputValue(),'c');
  await input.clear();
  await focused();
  await chordKey();
  await input.focus();
  await focused();
  await page.keyboard.press('c');
  assert.ok(!await input.evaluate(e=>e.matches(':focus')));
  await editor();
  assert.equal(await chatKey.inputValue(),'c');
  await request('dashboard.save',{view:'shortcuts',revision:mine.revision,command:'vroom.dashboard.zoom',key:'z'});
  await split.selectOption('s');
  await host.locator('.key-status').filter({hasText:'Shortcuts changed'}).waitFor();
  assert.equal(await host.getByRole('combobox',{name:'Zoom or restore'}).inputValue(),'z');
  assert.equal(await split.inputValue(),'');
  await chatKey.selectOption('');
  await host.locator('.key-status').filter({hasText:'Shortcut removed'}).waitFor();
  await closeKeys();
  assert.equal((await shortcut()).actions.find(row=>row.action==='chat').key,'');
  assert.deepEqual(await request('dashboard.read'),flat);
  console.log('PASS custom shortcuts, focus, account persistence, conflicts and removal');
  await host.locator('.tabs-mode').click();
  await groups.first().waitFor();await idle();
  assert.equal(await groups.count(),1);
  const start=await get();
  assert.equal(start.revision,1);
  assert.ok(start.tree.tabs.length>=4);
  assert.equal(await host.getByRole('tab').count(),start.tree.tabs.length);
  assert.equal(await host.getByRole('tabpanel').count(),1);
  assert.equal(await host.locator('.tab-content').count(),start.tree.tabs.length);
  assert.equal(await cards.count(),1);
  await input.fill('Review the gateway rollout');
  await input.press('Control+a');
  assert.equal(await input.evaluate(e=>e.selectionEnd-e.selectionStart), 'Review the gateway rollout'.length);
  const kept=await cards.first().elementHandle();
  await watch(kept);
  await cards.first().click();
  await chord(']');
  assert.equal((await get()).tree.active,start.tree.tabs[1]);
  assert.equal(await kept.evaluate(el=>el.isConnected && !!el.closest('[hidden]')),true);
  await chord('1');
  assert.equal((await get()).tree.active,start.tree.tabs[0]);
  assert.equal(await kept.evaluate(el=>el.isConnected && !el.closest('[hidden]')),true);
  assert.ok(await kept.evaluate(el=>el.stopWatching()));
  await chord('3');
  const temporary=await cards.first().elementHandle();
  await temporary.evaluate(el=>el.querySelector('.window-head').dataset.filter='open');
  await chord('1');
  assert.equal(await temporary.evaluate(el=>el.isConnected),false);
  await chord('3');
  assert.equal(await cards.locator('.window-head').getAttribute('data-filter'),null);
  await chord('1');
  console.log('PASS product remained attached while hidden, metric and header remounted cleanly');
  await page.keyboard.press('Control+a');
  assert.ok(await host.evaluate(h=>window.getSelection().toString().trim().length>0 &&
    h.shadowRoot.querySelector('.tile[aria-pressed=true] .window-content').contains(window.getSelection().anchorNode)));
  await page.evaluate(()=>getSelection().removeAllRanges());
  await chord('\\');
  assert.equal(await groups.count(),2);
  await chord('ArrowLeft');
  assert.equal(await groups.first().locator('.tile:focus').count(),1);
  await chord('z');
  assert.equal(await groups.count(),1);
  await chord('ArrowRight');
  assert.equal(await groups.count(),2);
  assert.equal(await groups.last().locator('.tile:focus').count(),1);
  await chord('Shift+ArrowLeft');
  assert.equal(await groups.count(),1);
  assert.equal((await get()).tree.tabs.at(-1),start.tree.tabs[0]);
  await chord('-');
  assert.equal(await groups.count(),2);
  assert.equal(await bar.getAttribute('aria-orientation'),'horizontal');
  await bar.press('ArrowUp');await idle();
  assert.ok(Math.abs((await get()).tree.sizes[0]-.45)<1e-9);
  assert.equal(await bar.getAttribute('aria-valuenow'),'45');
  assert.equal(await bar.getAttribute('aria-valuemin'),'10');
  assert.equal(await bar.getAttribute('aria-valuemax'),'90');
  assert.equal(await input.inputValue(),'Review the gateway rollout');
  console.log('PASS durable tab focus, move, split, zoom and keyboard resize');
  // Split only the target group. The title of an inactive tab is a valid
  // drag source. A cancelled gesture must not select or move the tab.
  const first=groups.first(),tabs=first.getByRole('tab');
  const prior=(await get()).revision;
  const grabbed=await tabs.nth(2).boundingBox();
  await page.mouse.move(grabbed.x+5,grabbed.y+6);
  await page.mouse.down();
  await page.mouse.move(2,2,{steps:4});
  await page.mouse.up();
  await idle();
  assert.equal((await get()).revision,prior);
  assert.equal(await host.locator('[data-drop]').count(),0);
  await drag(tabs.nth(3),first.locator('.tab-body'),.96,.48);
  assert.equal(await groups.count(),3);
  assert.equal((await get()).revision,prior+1);
  assert.equal(await host.locator('.divider').count(),2);
  assert.equal(await host.locator('.division > .dock').count(),1);
  await groups.nth(1).getByRole('tab').first().click();
  await idle();
  const outside=groups.last().locator('.window-head');
  await outside.dispatchEvent('pointerdown',{button:2,isPrimary:true,pointerType:'mouse'});
  assert.equal(await groups.nth(1).locator('.tile[aria-pressed=true]').count(),1);
  await outside.click();
  assert.equal(await groups.last().locator('.tile[aria-pressed=true]').count(),1);
  await shot('desktop');
  await drag(groups.nth(1).getByRole('tab').first(),first.locator('.tab-body'),.47,.53);
  assert.equal(await groups.count(),2);
  const last=(await get()).tree.children[0].tabs.at(-1);
  await drag(tabs.last(),tabs.first(),.12,.5);
  assert.equal((await get()).tree.children[0].tabs[0],last);
  await first.locator('.tab-menu').click();
  await host.getByRole('button',{name:'Mark as preview'}).click();await idle();
  assert.equal((await get()).tree.children[0].pending,last);
  await first.locator('.preview .group-tab').dblclick();await idle();
  assert.equal((await get()).tree.children[0].pending,null);
  console.log('PASS tab drag, edge split, merge, reorder and preview retention');

  const before=await get();
  await host.locator('.pane-mode').click();
  await host.locator('.tab-group').first().waitFor({state:'detached'});
  assert.deepEqual(await request('dashboard.read'),flat);
  await host.locator('.tabs-mode').click();
  await groups.first().waitFor();await idle();
  assert.deepEqual(await get(),before);
  const changed=await request('dashboard.save',{view:'panes',revision:before.revision,
    edit:{kind:'activate',pane:before.tree.children[0].tabs[1]}});
  await tabs.first().focus();await chord('w');
  await host.getByText('Tabs reloaded.',{exact:false}).waitFor();
  assert.deepEqual(await get(),changed);
  // Commit a close, drop only its response, and allow the follow-up read.
  let saves=0;
  const intercept=async route=>{
    const {tool,args}=route.request().postDataJSON();
    if(tool==='dashboard.save'&&args.view==='panes') {
      saves++;
      const response=await route.fetch();
      assert.equal(response.status(),200);
      return route.abort('failed');
    }
    return route.continue();
  };
  await page.route('**/api',intercept);
  try {
    await cards.first().click();await chord('w');
    await host.getByText('Tabs reloaded.',{exact:false}).waitFor();
  } finally {await page.unroute('**/api',intercept)}
  assert.equal(saves,1);
  const closed=await get();
  assert.equal(closed.revision,changed.revision+1);
  assert.equal(closed.tree.children[0].tabs.length,changed.tree.children[0].tabs.length-1);
  assert.equal(await input.inputValue(),'Review the gateway rollout');
  assert.equal(await current.count(),1);
  console.log('PASS separate layouts, stale close, lost successful response and no duplicate request');
  // A deliberate refresh clears the lost-response warning.
  await host.locator('.tabs-mode').click();await idle();
  await page.setViewportSize({width:390,height:844});
  await host.locator('.frame.mobile .tile').first().waitFor();
  assert.equal(await host.getByRole('tab').count(),0);
  assert.equal(await host.locator('.divider').count(),0);
  await input.focus();
  await page.keyboard.press('Alt+2');
  assert.equal(await input.inputValue(),'Review the gateway rollout');
  assert.equal(await cards.count(),1);
  await input.press('Alt+5');
  const mobileProduct=await cards.first().elementHandle();
  assert.equal(await mobileProduct.getAttribute('data-kind'),'product');
  await watch(mobileProduct);
  await input.press('Alt+1');
  assert.equal(await mobileProduct.evaluate(el=>el.hidden),true);
  assert.equal(await host.locator('[data-pane-body]').count(),1);
  await input.press('Alt+5');
  assert.equal(await mobileProduct.evaluate(el=>el.stopWatching()&&!el.hidden),true);
  await input.press('End');
  await shot('phone');
  assert.deepEqual(await get(),closed);
  await page.setViewportSize({width:1440,height:972});
  await groups.first().waitFor();
  await page.locator('#canvas').click();
  await page.locator('#dashboard').click();
  await groups.first().waitFor();await idle();
  assert.deepEqual(await get(),closed);
  assert.deepEqual(await request('dashboard.read'),flat);
  await page.locator('#canvas').click();
  console.log('PASS mobile chat and panel selection, desktop layout recovered on re-entry');
  await page.locator('#dashboard').click();
  await groups.first().waitFor();await idle();
  // Hold an already authorized read until the second product withdraws
  // layout access. The late reply must not restore any previous panel.
  const {promise:intercepted,resolve:notify}=Promise.withResolvers();
  const {promise:resume,resolve:release}=Promise.withResolvers();
  const hold=async route=>{
    const {tool,args}=route.request().postDataJSON();
    if(tool!=='dashboard.read'||args.view!=='panes')return route.continue();
    const response=await route.fetch();
    notify(response.status());
    await resume;
    await route.fulfill({response});
  };
  await page.route('**/api',hold);
  const old=await cards.first().elementHandle();
  let guard;
  try {
    await host.locator('.tabs-mode').click();
    assert.equal(await Promise.race([intercepted,new Promise((_,reject)=>{
      guard=setTimeout(()=>reject(Error('Read was never intercepted')),12000);
    })]),200);
    const disabled=await switches('disable-tabs');
    assert.equal(disabled.tabsDisabled,true);
    await groups.first().waitFor({state:'detached'});
    assert.equal(await old.evaluate(el=>el.isConnected),false);
    const settled=page.waitForResponse(r=>r.url().endsWith('/api')&&
      r.request().postDataJSON().tool==='dashboard.read'&&r.request().postDataJSON().args.view==='panes');
    release();
    await (await settled).finished();
    await page.evaluate(()=>new Promise(resolve=>requestAnimationFrame(()=>requestAnimationFrame(resolve))));
    assert.equal(await groups.count(),0);
    assert.equal(await page.evaluate(()=>dashboardView.view.grouped),false);
  } finally {
    clearTimeout(guard);release();await page.unroute('**/api',hold);
  }
  console.log('PASS a delayed successful read cannot restore revoked tabs');
  assert.equal(await host.locator('.tabs-mode').isVisible(),false);
  await request('dashboard.read',{view:'panes'},403);
  await request('dashboard.save',{view:'panes',revision:closed.revision,edit:{kind:'zoom',pane:null}},403);
  assert.deepEqual(await request('dashboard.read'),flat);
  const enabled=await switches('enable-tabs');
  assert.equal(enabled.tabsDisabled,undefined);
  await host.locator('.tabs-mode').click();
  await groups.first().waitFor();await idle();
  assert.deepEqual(await get(),closed);
  await page.locator('#canvas').click();
  console.log('PASS policy withdrawal blocks tab reads and writes, re-enabling restores the same revision');
}
