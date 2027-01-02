// Run from the repository root. The optional argument selects a prebuilt
// engine test executable. By default V compiles and runs the test.
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { once } from 'node:events';
import { existsSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { createInterface } from 'node:readline';
import { setTimeout as sleep } from 'node:timers/promises';
import { chromium } from 'playwright';
import { checkDashboardTabs } from './dashboard-tabs.mjs';

const dir = mkdtempSync(join(tmpdir(),'vroom-page-browser-'));
const binary = process.argv[2];
const args = binary ? [] : ['-cc','gcc','-cflags','-pipe','hashish/internal/engine/product_pages_test.v'];
const server = spawn(binary || process.env.VEXE || 'v',args,{
  stdio:['ignore','pipe','pipe'],
  env:{...process.env,HASHISH_PRODUCT_PAGE_CONTROL:dir,HASHISH_PRODUCT_PAGE_LIVE:'1'}
});
const signal = name => writeFileSync(join(dir,name),'1',{mode:0o600});
const redact = text => text.replace(/[a-f0-9]{64}/gi,'[redacted]');
let browser, address, exited, diagnostic = '';
const applied = new Set();
const done = once(server,'exit').then(([code])=>{exited=true; return code});
server.stderr.on('data',s=>{diagnostic = (diagnostic+s).slice(-1500)});
createInterface({input:server.stdout}).on('line',line=>{
  if (/^http:\/\/127\.0\.0\.1:\d+\/#[0-9a-f]{64}$/.test(line)) address = new URL(line);
  if (line.startsWith('applied ')) applied.add(line.slice(8));
});
async function until(check,label,timeout=15000) {
  const end = Date.now()+timeout;
  while (!check()) {
    if (exited || Date.now()>end) throw Error(label+' did not finish. '+redact(diagnostic));
    await sleep(50);
  }
}
try {
  await until(()=>address,'V host',420000);
  browser = await chromium.launch({executablePath:process.env.CHROMIUM_PATH});
  const page = await browser.newPage({viewport:{width:1440,height:972}});
  page.setDefaultTimeout(12000);
  const errors = [];
  page.on('pageerror',e=>errors.push(redact(e.message)));
  const request = async (tool,args={},status=200)=>{
    const data=tool==='map.view' || tool.startsWith('dashboard.') ? {tool,args} : {tool,args,product:'dispatch'};
    const response=await page.request.post(address.origin+'/api',{
      headers:{Origin:address.origin,'X-Hashish-Map':address.hash.slice(1)},data
    });
    assert.equal(response.status(),status,tool);
    return response.json();
  };
  const poll = async ()=>{
    const seen=page.waitForResponse(r=>r.url()===address.origin+'/api' && r.request().postDataJSON().tool==='map.view');
    await page.evaluate(()=>document.dispatchEvent(new Event('visibilitychange')));
    const response=await seen;
    assert.equal(response.status(),200);
    return (await response.json()).products[0];
  };
  const part = name => page.locator('#inspector .product-page[data-plugin="'+name+'"]');
  const release = part('release'), context=part('pi.context');
  const title = text => release.getByRole('heading',{name:text,exact:true}).waitFor();
  const initial=(await request('map.view')).products[0];
  const base = {plugin:'release',title:'Under review',lines:['Gateway <release> & API']};
  assert.equal(initial.pageComponents.length,1);
  const {form,...content}=initial.pageComponents[0];
  assert.deepEqual(content,base);
  assert.match(form.handle,/^[a-f0-9]{48}$/);
  assert.equal(form.summary,'No review saved');
  assert.deepEqual(form.buttons.map(b=>b.key),['save']);
  await page.goto(address.href);
  assert.equal(new URL(page.url()).hash,'');
  await page.locator('.product-node[data-product="dispatch"] .node-main').press('Enter');
  await title('Under review');
  assert.equal(await release.locator('release').count(),0);
  assert.equal(await release.locator('p').innerText(),'Gateway <release> & API');
  console.log('PASS signed-in product overview and text-only rendering');

  const open = release.getByRole('button',{name:'Review release'});
  const editor = page.locator('form.page-editor');
  const note = editor.getByLabel('Review note');
  const fields = {decision:'Approve',note:'<svg onload=alert(1)>',checked:'true'};
  const args = {handle:form.handle,action:'save',fields};
  const denied = await request('page.submit',{...args,action:'publish'},403);
  assert.ok(!JSON.stringify(denied).includes(fields.note));
  await request('page.submit',{...args,fields:{...fields,decision:'Bypass'}},403);
  await request('page.submit',{...args,fields:{...fields,checked:true}},403);
  await request('page.submit',{...args,fields:{...fields,extra:'yes'}},403);
  const duplicate = JSON.stringify({tool:'page.submit',product:'dispatch',args})
    .replace('"action":','"action":"publish","action":');
  const rejected = await page.request.post(address.origin+'/api',{
    headers:{Origin:address.origin,'X-Hashish-Map':address.hash.slice(1),'Content-Type':'application/json'},
    data:duplicate
  });
  assert.equal(rejected.status(),403);
  await open.press('Enter');
  await editor.getByLabel('Decision').selectOption('Approve');
  await note.fill(fields.note);
  await poll();
  assert.equal(await note.inputValue(),fields.note);
  assert.ok(await note.evaluate(el=>el===document.activeElement));
  const check = editor.getByLabel('I checked the release');
  await check.press('Space');
  assert.ok(await check.isChecked());
  const save = editor.getByRole('button',{name:'Save review'});
  await save.press('Enter');
  await editor.waitFor({state:'detached'});
  await release.getByText('Approve · '+fields.note,{exact:true}).waitFor();
  assert.equal(await release.locator('svg').count(),0);
  await request('page.submit',args,403);
  const current = (await request('map.view')).products[0].pageComponents[0].form;
  assert.notEqual(current.handle,form.handle);
  await open.click();
  assert.equal(await note.inputValue(),fields.note);
  await note.fill('Unsaved note');
  const peer = {...args,handle:current.handle,fields:{...fields,decision:'Hold',note:'Check gateway tests'}};
  assert.equal(await request('page.submit',peer),true);
  await poll();
  await editor.waitFor({state:'detached'});
  await release.getByText('Hold · Check gateway tests',{exact:true}).waitFor();
  await request('page.submit',peer,403);
  console.log('PASS keyboard review, escaped text, quiet poll, conflicting write, stale replay, forged and duplicate fields');

  const id=randomUUID();
  const write = (action,revision,fields)=>request('vroom.write',{action,revision,id,requestId:randomUUID(),...fields});
  await write('create',0,{title:'Gateway rollout'});
  await write('message',1,{message:'Private approval detail'});
  const card = await poll();
  assert.ok(!JSON.stringify(card.pageComponents).includes('Private approval detail'));
  await context.getByRole('heading',{name:'1 active Vroom'}).waitFor();
  await context.getByText('1 message · 0 pins',{exact:true}).waitFor();
  if (process.env.HASHISH_PRODUCT_PAGE_CAPTURE) {
    await page.locator('#inspector .room-preview').screenshot({
      path:process.env.HASHISH_PRODUCT_PAGE_CAPTURE, animations:'disabled'
    });
  }
  await request('plugins.save',{revision:card.plugins.revision,plugins:['pi.context'],on:false});
  await poll();
  await context.waitFor({state:'detached'});
  await title('Under review');
  console.log('PASS durable room and message counts, independent context switch');

  const latest = (await request('map.view')).products[0].pageComponents[0].form;
  await open.click();
  await note.fill('Replace this release');
  signal('broken');
  await until(()=>applied.has('broken'),'Failed release');
  const retained=await poll();
  await until(()=>existsSync(join(dir,'reported')),'Owner report');
  assert.deepEqual(retained.pageComponents,[base]);
  await editor.waitFor({state:'detached'});
  assert.equal(await open.count(),0);
  await request('page.submit',{...args,handle:latest.handle},403);
  assert.ok(!JSON.stringify(retained).includes('Internal setup failure'));
  await title('Under review');
  signal('ready');
  await until(()=>applied.has('ready'),'Repaired release');
  await poll();
  await title('Approved');
  await release.getByText('No review saved',{exact:true}).waitFor();
  await request('page.submit',{...args,handle:latest.handle},403);
  console.log('PASS failed replacement retains approved content and reports only to owner, repaired release mounts');

  // A withdrawn plugin loses its text and editor immediately. Refresh
  // can defer the recovery screen while a separate draft owns focus.
  await release.getByRole('button',{name:'Open page · Approved',exact:true}).click();
  await release.locator('.page-focus').waitFor();
  const routeToken=await page.evaluate(()=>history.state);
  assert.match(routeToken.productPage,/^[0-9a-f-]{36}$/);
  assert.equal(page.url(),address.origin+'/');
  await page.locator('#inspector .new-vroom').click();
  const draft = page.getByLabel('Vroom title');
  await draft.fill('Keep this draft');
  const approved = (await request('map.view')).products[0].pageComponents[0].form;
  signal('revoke');
  const revoked=await poll();
  assert.equal(revoked.pageComponents,undefined);
  await request('page.submit',{...args,handle:approved.handle},403);
  await release.waitFor({state:'detached'});
  assert.equal(await draft.inputValue(),'Keep this draft');
  assert.ok(await draft.isVisible());
  await page.keyboard.press('Escape');
  await poll();
  assert.equal(await release.count(),0);
  const fallback=page.getByRole('button',{name:'Open default view',exact:true});
  await fallback.waitFor();
  assert.doesNotMatch(await page.locator('.product-pages').innerText(),/Approved|Gateway|Release|Private/);
  const historyLength=await page.evaluate(()=>history.length);
  await fallback.click();
  assert.equal(await page.evaluate(()=>history.length),historyLength);
  assert.equal(await page.evaluate(()=>history.state),null);
  assert.equal(await release.count(),0);
  console.log('PASS app withdrawn during a draft, fallback replaces the address and keeps the room');
  assert.equal((await request('vroom.read',{id})).id,id);
  const switches = async name=>{
    signal(name);
    await until(()=>applied.has(name),name);
    return poll();
  };
  await checkDashboardTabs(page,request,switches);
  assert.deepEqual(errors,[]);
  console.log('PASS revoked component removed during open dialog, draft and room retained');
} catch (err) {
  console.error(redact(err.stack || String(err)));
  process.exitCode=1;
} finally {
  await browser?.close();
  signal('stop');
  if (!exited) {
    const timer=setTimeout(()=>server.kill(),10000);
    await done;
    clearTimeout(timer);
  }
  rmSync(dir,{recursive:true,force:true});
  if (await done !== 0) {
    console.error('V test host failed. '+redact(diagnostic));
    process.exitCode=1;
  }
}
