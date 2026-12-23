// Exercise the same offline worker routes as the hosted synthetic demo.
// No microphone, sign-in, network or live viewer data is needed.
import {strict as assert} from 'node:assert';
import {readFileSync} from 'node:fs';
import {DatabaseSync} from 'node:sqlite';
import {createRequire} from 'node:module';
import {join} from 'node:path';
import test from 'node:test';
import {demo} from '../../products/board/build.mjs';
import {createBoard} from '../../products/board/worker.mjs';

const {chromium}=createRequire(import.meta.url)('playwright');
const fixture=demo();
const worker=createBoard(fixture.page,fixture.services,fixture.dashboard);
const host='https://test.invalid/';
const db=new DatabaseSync(':memory:');
for(const f of ['0000_board','0001_dashboard'])db.exec(readFileSync('products/board/'+f+'.sql','utf8'));
const env={DB:{prepare(sql){
  const stmt=db.prepare(sql);
  return {bind(...values){return {first:()=>stmt.get(...values),run:()=>({meta:stmt.run(...values)})}}};
}}};
let browser;
test.before(async()=>{browser=await chromium.launch({executablePath:process.env.CHROMIUM_PATH})});
test.after(async()=>{await browser?.close();db.close()});
async function open(t,who,width=1470) {
  const page=await browser.newPage({viewport:{width,height:940},serviceWorkers:'block'});
  page.setDefaultTimeout(12000);
  const errors=[];
  t.after(async()=>{await page.close();assert.deepEqual(errors,[])});
  page.on('pageerror',e=>errors.push(e.message));
  await page.route('**/*',async route=>{
    const req=route.request();
    if(!req.url().startsWith(host)){errors.push('Unexpected network request');return route.abort()}
    const headers=await req.allHeaders();
    headers['oai-authenticated-user-id']=who;
    const res=await worker.fetch(new Request(req.url(),{headers,method:req.method(),body:req.postData()||undefined}),env);
    if(![200,409].includes(res.status))errors.push(req.method()+' status '+res.status);
    return route.fulfill({status:res.status,headers:Object.fromEntries(res.headers),body:await res.text()});
  });
  // Simulate the optional speech API. Never request an audio device.
  await page.addInitScript(()=>{
    window.SpeechRecognition=class {
      start(){this.onresult({results:[[{transcript:'add Billing'}]]});this.onend()}
      abort(){}
    };
  });
  await page.goto(host+'dashboard');
  await page.locator('.tile').first().waitFor();
  return page;
}
const saved=p=>p.locator('.saved').getByText('Saved',{exact:true}).or(p.locator('.saved').filter({hasText:/^Saved$/})).first().waitFor();
const active=p=>p.locator('.tile[aria-pressed=true]').getAttribute('data-id');
async function snap(p,name) {
  if(process.env.HASHISH_PIPELINE_SCREENSHOTS)await p.screenshot({
    path:join(process.env.HASHISH_PIPELINE_SCREENSHOTS,'vroom-'+name+'.png'),fullPage:true
  });
}

test('arrow selection, keyboard moves, chat, speech confirmation, layout restoration and service links',async t=>{
  const p=await open(t,'first');
  const chat=p.getByRole('textbox',{name:'Dashboard command'});
  assert.equal(await p.locator('.tile').count(),6);
  await p.locator('.tile').first().focus();
  await p.keyboard.press('ArrowRight');
  assert.equal(await active(p),'product:delivery-pipeline');
  await p.keyboard.press('/');
  await chat.fill('Why is Billing blocked?');await chat.press('Enter');
  await p.locator('.message.reply').filter({hasText:/critical findings/}).waitFor();
  await snap(p,'paper');
  await chat.press('Escape');await p.keyboard.press('Shift+ArrowLeft');await saved(p);
  assert.equal(await p.locator('.tile').first().getAttribute('data-id'),'product:delivery-pipeline');
  await p.keyboard.press('Control+z');await saved(p);
  assert.equal(await p.locator('.tile').first().getAttribute('data-id'),'product:system-inventory');
  await p.keyboard.press('Alt+v');
  await p.getByRole('button',{name:'Listen once'}).click();
  assert.equal(await chat.inputValue(),'add Billing');
  assert.equal(await p.locator('.tile').count(),6);
  await chat.press('Enter');await saved(p);
  assert.equal(await active(p),'service:billing');
  await chat.fill('size wide');await chat.press('Enter');await saved(p);
  await chat.fill('theme midnight');await chat.press('Enter');await saved(p);
  await p.reload();
  await p.locator('[data-theme=midnight] .tile.wide[data-id="service:billing"]').waitFor();
  await p.locator('[data-id="service:billing"]').click();
  await p.getByText('What’s here?',{exact:true}).click();
  await snap(p,'midnight');
  await p.getByText('After fixes',{exact:true}).click();
  assert.match(await p.locator('[data-id="service:billing"]').textContent(),/Ready/);
  await p.locator('.inspect').click();
  await p.getByText('Inspect Billing',{exact:true}).click();
  await p.getByText('Shared version 0').waitFor();
  assert.equal(await p.locator('#detail h2').innerText(),'Billing');
  assert.equal(await p.locator('#ready').innerText(),'10');
  await p.getByRole('button',{name:'Vroom dashboard'}).click();
  await p.locator('[data-theme=midnight] .tile.wide[data-id="service:billing"]').waitFor();
  assert.match(await p.locator('[data-id="service:billing"]').textContent(),/Ready/);
});
test('private layouts, touch-sized viewport, library and unavailable voice',async t=>{
  const p=await open(t,'second',320);
  assert.equal(await p.locator('.tile').count(),6);
  await p.getByRole('button',{name:'Add tile'}).click();
  await p.getByLabel('Find a tile').fill('orders');
  await p.locator('.choices button').click();await saved(p);
  await p.getByRole('button',{name:'Large',exact:true}).click();await saved(p);
  await p.locator('.themes').click();
  await p.getByRole('button',{name:'Grove',exact:true}).click();await saved(p);
  await p.evaluate(()=>{window.webkitSpeechRecognition=window.SpeechRecognition=undefined});
  await p.getByRole('button',{name:'Voice input'}).click();
  await p.getByText(/Voice input is unavailable/).waitFor();
  assert.equal(await p.locator('.frame').getAttribute('data-theme'),'grove');
  assert.ok(await p.evaluate(()=>document.documentElement.scrollWidth<=innerWidth));
  await snap(p,'grove-mobile');
});
test('concurrent sessions recover the newest layout without overwriting it',async t=>{
  const a=await open(t,'third'),b=await open(t,'third');
  await a.locator('.tile').first().press('t');await saved(a);
  await b.locator('.remove').click();
  await b.getByText(/The latest layout is shown/).waitFor();
  assert.equal(await b.locator('.frame').getAttribute('data-theme'),'midnight');
  assert.equal(await b.locator('.tile').count(),6);
  await b.locator('.remove').click();await saved(b);
  await a.reload();
  await a.locator('.tile').first().waitFor();
  assert.equal(await a.locator('.tile').count(),5);
});
