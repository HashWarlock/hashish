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
for(const f of ['0000_board','0001_dashboard','0002_system_theme'])db.exec(readFileSync('products/board/'+f+'.sql','utf8'));
const env={DB:{prepare(sql){
  const stmt=db.prepare(sql);
  return {bind(...values){return {first:()=>stmt.get(...values),run:()=>({meta:stmt.run(...values)})}}};
}}};
let browser;
test.before(async()=>{browser=await chromium.launch({executablePath:process.env.CHROMIUM_PATH})});
test.after(async()=>{await browser?.close();db.close()});
async function open(t,who,width=1470) {
  const page=await browser.newPage({viewport:{width,height:940},hasTouch:width<=768,serviceWorkers:'block'});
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
async function showChat(p) {
  if (!await p.locator('.log').isVisible()) await p.locator('.chat-toggle').click();
  await p.locator('.log').waitFor();
  await p.locator('.suggestions').waitFor();
}
async function snap(p,name) {
  if(process.env.HASHISH_PIPELINE_SCREENSHOTS)await p.screenshot({
    path:join(process.env.HASHISH_PIPELINE_SCREENSHOTS,'vroom-'+name+'.png'),fullPage:true
  });
}

test('arrow selection, keyboard moves, chat, speech confirmation, layout restoration and service links',async t=>{
  const p=await open(t,'first');
  const chat=p.getByRole('textbox',{name:'Dashboard command'});
  assert.equal(await p.locator('.tile').count(),6);
  await control(p,'Grid').click();await saved(p);
  await p.locator('.tile').first().focus();
  await p.keyboard.press('ArrowRight');
  assert.equal(await active(p),'product:delivery-pipeline');
  await p.keyboard.press('/');
  await chat.fill('Why is Billing blocked?');await chat.press('Enter');
  await showChat(p);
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
  await showChat(p);
  await p.getByText('What’s here?',{exact:true}).click();
  await snap(p,'midnight');
  await p.keyboard.press('Escape');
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
test('private layouts, tablet library and unavailable voice survive a change to phone width',async t=>{
  const p=await open(t,'second',768);
  assert.equal(await p.locator('.tile').count(),6);
  await control(p,'Grid').tap();await saved(p);
  await p.getByRole('button',{name:'Add tile'}).click();
  await p.getByLabel('Find a tile').fill('orders');
  await p.locator('.choices button').click();await saved(p);
  await p.getByRole('button',{name:'Large',exact:true}).click();await saved(p);
  await p.locator('.themes').click();
  await p.getByRole('button',{name:'Grove',exact:true}).click();await saved(p);
  await p.evaluate(()=>{window.webkitSpeechRecognition=window.SpeechRecognition=undefined});
  await p.getByRole('button',{name:'Voice input'}).click();
  await showChat(p);
  await p.getByText(/Voice input is unavailable/).waitFor();
  assert.equal(await p.locator('.frame').getAttribute('data-theme'),'grove');
  await p.locator('.chat-toggle').tap();
  await p.setViewportSize({width:320,height:810});
  await p.locator('.frame.mobile[data-theme=grove] .tiles.single [data-id="service:orders"]').waitFor();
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

const layout=p=>p.evaluate(async()=> (await fetch('/api/dashboard')).json());
const selected=p=>p.locator('.tile[aria-pressed=true]');
const control=(p,name)=>p.getByRole('button',{name,exact:true});
async function choose(p,query) {
  const field=p.getByLabel('Find a tile');
  await field.fill(query);
  await field.press('Enter');
  await saved(p);
}

test('a new dashboard centers chat between pane rows, preserves saved Grid and resets to Panes',async t=>{
  const p=await open(t,'centered-panes');
  assert.equal(await control(p,'Panes').getAttribute('aria-pressed'),'true');
  assert.equal(await p.locator('.tiles.tiled .tile').count(),6);
  assert.equal(await p.getByRole('separator').count(),5);
  assert.equal((await layout(p)).revision,0);
  const composer=p.locator('.composer');
  for (const selector of ['.composer','.arrows','.pad-mode','.pad-resize','.chat-toggle']) {
    assert.ok(await p.locator(selector).isVisible(),selector);
  }
  // Measure the rendered tiles so a sidebar or a footer cannot pass as a centered composer.
  const position=await composer.evaluate(el=>{
    const box=el.getBoundingClientRect();
    const tiles=[...el.getRootNode().querySelectorAll('.tile')].map(tile=>tile.getBoundingClientRect());
    const left=Math.min(...tiles.map(t=>t.left)),right=Math.max(...tiles.map(t=>t.right));
    const y=box.top+box.height/2;
    const above=tiles.filter(t=>t.top+t.height/2<y),below=tiles.filter(t=>t.top+t.height/2>=y);
    return {crossesCenter:box.left<(left+right)/2 && box.right>(left+right)/2,
      upper:above.length,lower:below.length,y,
      split:(Math.max(...above.map(t=>t.bottom))+Math.min(...below.map(t=>t.top)))/2};
  });
  assert.ok(position.crossesCenter && position.upper && position.lower,JSON.stringify(position));
  assert.ok(Math.abs(position.y-position.split)<=32,JSON.stringify(position));
  await snap(p,'centered-chat');
  const toggle=p.locator('.chat-toggle');
  for (const selector of ['.log','.suggestions']) assert.ok(!await p.locator(selector).isVisible());
  await toggle.click();
  await p.locator('.log').waitFor();
  await p.locator('.suggestions').waitFor();
  assert.equal(await toggle.getAttribute('aria-expanded'),'true');
  const input=p.getByLabel('Dashboard command');
  await input.fill('Unsent command');await input.press('Escape');
  await p.locator('.log').waitFor({state:'hidden'});
  assert.ok(!await p.locator('.suggestions').isVisible());
  assert.equal(await toggle.getAttribute('aria-expanded'),'false');
  assert.equal(await input.inputValue(),'Unsent command');
  assert.equal((await layout(p)).revision,0);
  await control(p,'Grid').click();await saved(p);
  await p.reload();
  await p.locator('.tile').first().waitFor();
  assert.equal(await control(p,'Grid').getAttribute('aria-pressed'),'true');
  assert.equal(await p.locator('.tiles.tiled').count(),0);
  await control(p,'Reset layout').click();await saved(p);
  assert.equal(await control(p,'Panes').getAttribute('aria-pressed'),'true');
  const reset=await layout(p);
  assert.equal(reset.tiles.length,6);
  assert.ok(reset.tiles.every(tile=>typeof tile.pane==='string'));
  await p.reload();
  await p.locator('.tiles.tiled .tile').first().waitFor();
  assert.deepEqual(await layout(p),reset);
});

test('pane keyboard scrolling keeps headers visible and tabs directly to the first divider',async t=>{
  const p=await open(t,'pane-scroll');
  await p.setViewportSize({width:1470,height:612});
  await p.evaluate(()=>document.fonts.ready);
  const card=p.locator('.tiles.tiled .tile').first();
  const id=await card.getAttribute('data-id');
  await card.focus();
  const position=async()=>{
    assert.equal(await active(p),id);
    const state=await card.evaluate(el=>{
      const box=el.getBoundingClientRect();
      const head=el.querySelector('.window-head').getBoundingClientRect();
      const labels=el.querySelector('.window-labels').getBoundingClientRect();
      const rows=el.querySelectorAll('.window-record:not(.window-labels)');
      return {focused:el.matches(':focus'),top:el.scrollTop,max:el.scrollHeight-el.clientHeight,
        child:el.querySelector('.window-content').scrollTop,
        head:head.top-box.top-el.clientTop,labels:labels.top-head.bottom,height:labels.height,
        first:rows[0].getBoundingClientRect().top-labels.bottom,
        last:rows[rows.length-1].getBoundingClientRect().bottom-box.bottom+el.clientTop};
    });
    assert.ok(state.focused);
    assert.equal(state.child,0);
    assert.ok(Math.abs(state.head)<=1 && Math.abs(state.labels)<=1 && state.height>0,JSON.stringify(state));
    return state;
  };
  const start=await position();
  assert.ok(start.max>0 && start.last>0 && Math.abs(start.first)<=1,JSON.stringify(start));
  // Synthetic modifier combinations must remain available to the browser.
  for (const modifier of ['ctrlKey','altKey','metaKey','shiftKey','isComposing']) {
    assert.ok(await card.evaluate((el,key)=>el.dispatchEvent(new KeyboardEvent('keydown',
      {key:'PageDown',[key]:true,bubbles:true,cancelable:true})),modifier),modifier);
  }
  assert.deepEqual(await position(),start);
  await p.keyboard.press('PageDown');
  const down=await position();
  assert.ok(down.top>0 && down.top<start.max && down.first<start.first,JSON.stringify(down));
  await p.keyboard.press('End');
  const end=await position();
  assert.ok(Math.abs(end.top-end.max)<=1 && Math.abs(end.last)<=1,JSON.stringify(end));
  await p.keyboard.press('PageUp');
  const up=await position();
  assert.ok(up.top>0 && up.top<end.top && up.first>end.first,JSON.stringify(up));
  await p.keyboard.press('Home');
  assert.deepEqual(await position(),start);
  await p.keyboard.press('Tab');
  assert.ok(await p.locator('.divider').first().evaluate(el=>el.matches(':focus')));
  await p.keyboard.press('Shift+Tab');
  assert.deepEqual(await position(),start);
  assert.equal((await layout(p)).revision,0);
});

test('tablet chat is reachable by touch and keeps layout controls within the viewport',async t=>{
  const p=await open(t,'tablet-chat',768);
  const input=p.getByLabel('Dashboard command');
  await p.locator('.jump').tap();
  assert.ok(await input.evaluate(el=>el.matches(':focus')));
  await showChat(p);
  for (const width of [701,768,820,900,1024,1080,1200]) {
    await p.setViewportSize({width,height:810});
    // The viewport changes before the resize listener repositions chat.
    // Measure after Chromium delivers resize for this frame.
    await p.evaluate(()=>new Promise(done=>requestAnimationFrame(done)));
    for (const selector of ['.composer','.arrows','.pad-mode','.pad-resize','.chat-toggle','.log','.suggestions']) {
      const bounds=await p.locator(selector).boundingBox();
      assert.ok(bounds && bounds.x>=-1 && bounds.x+bounds.width<=width+1,selector+' at '+width+'px');
    }
    const [chat,controls]=await Promise.all(['.composer','.pad-mode'].map(s=>p.locator(s).boundingBox()));
    assert.ok(chat.y+chat.height<=controls.y || chat.x+chat.width<=controls.x,
      'Tile controls overlap the chat input at '+width+'px');
    assert.ok(await p.evaluate(()=>document.documentElement.scrollWidth<=innerWidth));
  }
  await p.locator('.chat-toggle').tap();
  await p.locator('.log').waitFor({state:'hidden'});
  assert.ok(await input.isVisible());
});

async function panel(p,index) {
  const ids=['product:system-inventory','product:delivery-pipeline','metric:apis',
    'metric:gateways','metric:security','metric:quality'];
  const current=p.locator('.frame.mobile .tiles.single section.tile.pane-window[role=region][aria-current=true]');
  await current.and(p.locator('[data-id="'+ids[index-1]+'"]')).waitFor();
  assert.equal(await p.locator('.tile').count(),1);
  assert.equal(await current.getAttribute('tabindex'),'-1');
  assert.equal(await current.locator('button,a,input,select,textarea,[role=button]').count(),0);
  const count=p.locator('.panel-status .panel-count');
  assert.ok(await count.isVisible());
  assert.equal((await count.innerText()).replace(/\s/g,''),index+'/6');
  assert.ok(await p.locator('.panel-guide').isVisible());
  return current;
}

test('mobile dashboard offers only chat controls and uses voice, commands and history for panels',async t=>{
  const p=await open(t,'phone-chat',320);
  const input=p.getByLabel('Dashboard command');
  const initial=await layout(p);
  for (const width of [320,390,700]) {
    await p.setViewportSize({width,height:810});
    await panel(p,1);
    const controls=p.locator('button:visible,input:visible,a:visible,select:visible,textarea:visible');
    assert.deepEqual(await controls.evaluateAll(els=>els.map(e=>e.getAttribute('aria-label')).sort()),
      ['Dashboard command','Send command','Voice input','Vroom chat']);
    assert.ok(await controls.evaluateAll(els=>els.every(el=>el.closest('.composer'))));
    for (const selector of ['.composer','.chat-toggle','.voice','.send','.panel-status','.panel-guide']) {
      const box=await p.locator(selector).boundingBox();
      assert.ok(box && box.x>=-1 && box.x+box.width<=width+1 && box.y>=-1 && box.y+box.height<=811,
        selector+' at '+width+'px');
    }
    assert.ok(await p.evaluate(()=>document.documentElement.scrollWidth<=innerWidth));
  }
  await p.setViewportSize({width:390,height:844});
  await input.tap();
  await input.fill('next');
  await control(p,'Send command').tap();
  await panel(p,2);
  assert.ok(!await p.locator('.log').isVisible());
  await input.fill('previous');await input.press('Enter');
  await panel(p,1);
  await control(p,'Vroom chat').tap();
  await p.locator('.log').waitFor();
  assert.deepEqual(await p.locator('.suggestions button').allTextContents(),['Next','Panels','Help']);
  await control(p,'Panels').tap();
  const reply=p.locator('.log .message.reply').last();
  assert.match(await reply.innerText(),/System Inventory/);
  assert.match(await reply.innerText(),/Delivery Pipeline/);
  await input.fill('help');await input.press('Enter');
  assert.match(await reply.innerText(),/swipe/i);
  await control(p,'Next').tap();
  const pipeline=await panel(p,2);
  const progress=pipeline.locator('.window-head .number strong');
  const original=await progress.innerText();
  assert.notEqual(original,'10 / 10');
  await input.fill('ready');await input.press('Enter');
  assert.equal(await progress.innerText(),'10 / 10');
  await input.fill('initial');await input.press('Enter');
  assert.equal(await progress.innerText(),original);
  await p.setViewportSize({width:320,height:568});
  const startsInView=async()=>{
    const {first,height}=await reply.evaluate(row=>{
      const box=row.closest('.log').getBoundingClientRect();
      return {first:row.getBoundingClientRect().top-box.top,height:box.height};
    });
    assert.ok(first>=-1 && first+28<=height,JSON.stringify({first,height}));
  };
  await input.fill('panels');await input.press('Enter');
  await startsInView();
  const resize=async height=>{
    await p.setViewportSize({width:320,height});
    await p.waitForFunction(()=>Math.abs(document.querySelector('main').shadowRoot.querySelector('.frame')
      .getBoundingClientRect().bottom-visualViewport.height)<1);
  };
  // Near the exact-fit boundary, the bottom padding used to cover the
  // first line. A later resize should follow it unless the user scrolled.
  await resize(750);
  await input.fill('panels');await input.press('Enter');
  await startsInView();
  await resize(844);
  await resize(568);
  await startsInView();
  const log=p.locator('.log');
  await log.evaluate(el=>{el.scrollTop=0});
  await resize(750);
  assert.equal(await log.evaluate(el=>el.scrollTop),0);
  await resize(568);
  await control(p,'Voice input').tap();
  assert.equal(await p.locator('dialog[open]').count(),0);
  assert.ok(await p.locator('.log .voice-consent').isVisible());
  assert.match(await reply.innerText(),/speech recognition provider/);
  await startsInView();
  assert.ok(await reply.evaluate(el=>el.matches(':focus')));
  assert.equal(await control(p,'Listen once').getAttribute('aria-describedby'),'voice-notice');
  await p.keyboard.press('Enter');
  assert.equal(await input.inputValue(),'');
  await control(p,'Cancel').tap();
  assert.equal(await input.inputValue(),'');
  await input.press('Alt+v');
  await control(p,'Listen once').waitFor();
  await p.keyboard.press('Escape');
  assert.equal(await p.locator('.voice-consent').count(),0);
  assert.equal(await input.inputValue(),'');
  await control(p,'Voice input').tap();
  await control(p,'Listen once').tap();
  assert.equal(await input.inputValue(),'add Billing');
  await panel(p,2);
  assert.deepEqual(await layout(p),initial);
  await input.fill('matrix');await input.press('Enter');
  await p.getByText('Shared version 0').waitFor();
  assert.equal(await p.locator('#ready').innerText(),original.split(' ')[0]);
});

test('mobile keyboard navigation preserves the selected panel, draft and saved Grid across rotation',async t=>{
  const p=await open(t,'phone-keys',768);
  await control(p,'Grid').tap();await saved(p);
  const initial=await layout(p);
  assert.equal(initial.tiles.length,6);
  assert.ok(initial.tiles.every(row=>!Object.hasOwn(row,'pane')));
  const input=p.getByLabel('Dashboard command');
  await p.setViewportSize({width:390,height:844});
  await panel(p,1);
  await p.keyboard.press('ArrowLeft');
  await panel(p,6);
  await p.keyboard.press('ArrowRight');
  await panel(p,1);
  await p.keyboard.press('/');
  assert.ok(await input.evaluate(el=>el.matches(':focus')));
  const draft='Review the release plan';
  await input.fill(draft);
  await input.press('ArrowLeft');
  assert.equal(await input.evaluate(el=>el.selectionStart),draft.length-1);
  await panel(p,1);
  await input.press('Alt+ArrowRight');
  await panel(p,2);
  assert.ok(await input.evaluate(el=>el.matches(':focus')));
  await input.press('Alt+ArrowLeft');
  await panel(p,1);
  assert.equal(await input.inputValue(),draft);
  await input.press('Escape');
  assert.ok(!await input.evaluate(el=>el.matches(':focus')));
  await p.keyboard.press('?');
  await p.locator('.log').waitFor();
  assert.match(await p.locator('.message.reply').last().innerText(),/swipe/i);
  await p.keyboard.press('Escape');
  await p.locator('.log').waitFor({state:'hidden'});
  await p.keyboard.press('ArrowRight');
  await panel(p,2);
  await p.setViewportSize({width:844,height:390});
  await p.locator('.frame:not(.mobile) .tile[aria-pressed=true]').waitFor();
  assert.equal(await active(p),'product:delivery-pipeline');
  assert.equal(await control(p,'Grid').getAttribute('aria-pressed'),'true');
  assert.equal(await p.locator('.tile').count(),6);
  assert.equal(await input.inputValue(),draft);
  await p.setViewportSize({width:390,height:844});
  await panel(p,2);
  assert.equal(await input.inputValue(),draft);
  assert.deepEqual(await layout(p),initial);
});

test('mobile panel numbers and Alt digits follow saved order and leave typing intact',async t=>{
  const p=await open(t,'phone-numbers',768);
  await control(p,'Grid').tap();await saved(p);
  const input=p.getByLabel('Dashboard command');
  const submit=async text=>{await input.fill(text);await input.press('Enter')};
  for (const service of ['Catalog','Orders','Billing','Checkout']) {
    await submit('add '+service);await saved(p);
  }
  const initial=await layout(p);
  assert.equal(initial.tiles.length,10);
  await submit('panel 2');await submit('/3');
  assert.equal(await active(p),'service:checkout');
  await input.press('Escape');
  await p.setViewportSize({width:390,height:844});
  const current=p.locator('.frame.mobile .tiles.single .tile[aria-current=true]');
  await current.waitFor();
  const check=async n=>{
    assert.equal(await current.getAttribute('data-id'),initial.tiles[n-1].id);
    assert.equal(await p.locator('.panel-count').textContent(),n+' / 10');
  };
  await submit('help');
  const reply=p.locator('.log .message.reply').last();
  assert.match(await reply.innerText(),/\/3 or panel 3.*Alt \+ 1–9/);
  await submit('panels');
  const entries=(await reply.innerText()).split('\n').filter(line=>line.startsWith('/'));
  assert.equal(entries.length,10);
  assert.match(entries[0],/^\/1\s+System Inventory$/);
  assert.match(entries[8],/^\/9\s+Billing$/);
  assert.match(entries[9],/^\/10\s+Checkout$/);
  for (const [text,n] of [['panel 3',3],['/10',10],['  PANEL   9  ',9],['/1',1]]) {
    await submit(text);await check(n);
    assert.ok(!await p.locator('.log').isVisible());
  }
  for (const text of ['3','/03','panel -2','/2.5','/4294967299','panel 2 extra','panel 11']) {
    await submit(text);await check(1);
  }
  assert.match(await reply.innerText(),/Panel unavailable/);
  await input.press('Escape');
  await p.keyboard.press('Alt+9');await check(9);
  await p.keyboard.press('/');
  await input.pressSequentially('Review 3/5');
  await check(9);
  await input.evaluate(el=>el.setSelectionRange(2,6));
  for (const extra of [{isComposing:true},{keyCode:229},{repeat:true},{ctrlKey:true},{shiftKey:true}]) {
    const handled=await input.evaluate((el,extra)=>!el.dispatchEvent(new KeyboardEvent('keydown',{
      key:'2',code:'Digit2',altKey:true,bubbles:true,cancelable:true,...extra
    })),extra);
    assert.equal(handled,false);await check(9);
  }
  await input.press('Alt+1');await check(1);
  assert.deepEqual(await input.evaluate(el=>[el.value,el.selectionStart,el.selectionEnd,el.matches(':focus')]),
    ['Review 3/5',2,6,true]);
  await p.setViewportSize({width:844,height:390});
  await p.locator('.frame:not(.mobile) .tile[aria-pressed=true]').waitFor();
  assert.equal(await active(p),initial.tiles[0].id);
  assert.equal(await input.inputValue(),'Review 3/5');
  assert.deepEqual(await layout(p),initial);
});

test('mobile touch swipes wrap panels while taps and vertical gestures keep the current panel',async t=>{
  const p=await open(t,'phone-swipe',390);
  await p.setViewportSize({width:390,height:700});
  const initial=await layout(p);
  const touch=await p.context().newCDPSession(p);
  const swipe=async(dx,dy)=>{
    // Use Chromium's native hit testing, touch negotiation and scrolling.
    const box=await p.locator('.tiles.single .tile').boundingBox();
    const point=step=>({id:1,x:box.x+box.width*(.5+dx*step),y:box.y+box.height*(.5+dy*step)});
    await touch.send('Input.dispatchTouchEvent',{type:'touchStart',touchPoints:[point(-.5)]});
    for (let i=1;i<=6;i++) {
      await touch.send('Input.dispatchTouchEvent',{type:'touchMove',touchPoints:[point(i/6-.5)]});
    }
    await touch.send('Input.dispatchTouchEvent',{type:'touchEnd',touchPoints:[]});
    await p.evaluate(()=>new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done))));
  };
  const first=await panel(p,1);
  await first.tap();
  assert.equal(await p.locator('dialog[open]').count(),0);
  await panel(p,1);
  const input=p.getByLabel('Dashboard command');
  await input.fill('Keep this draft');
  await swipe(-.6,0);
  await panel(p,2);
  await swipe(.6,0);
  await panel(p,1);
  await swipe(.6,0);
  await panel(p,6);
  await swipe(-.6,0);
  await panel(p,1);
  await swipe(.03,-.55);
  await panel(p,1);
  // Simulate the smaller visible viewport while the keyboard is open.
  await p.setViewportSize({width:320,height:318});
  await input.press('Alt+5');
  await panel(p,5);
  const composer=await p.locator('.composer').boundingBox();
  assert.ok(composer.y>=0 && composer.y+composer.height<=319);
  await swipe(-.6,0);
  await panel(p,6);
  await input.press('Alt+9');
  await panel(p,6);
  assert.match(await p.locator('.pane-feedback').innerText(),/Panel unavailable/);
  await input.press('Alt+3');
  await panel(p,3);
  await p.setViewportSize({width:810,height:390});
  await p.locator('.frame:not(.mobile) .tile[aria-pressed=true]').waitFor();
  assert.equal(await active(p),'metric:apis');
  assert.equal(await control(p,'Panes').getAttribute('aria-pressed'),'true');
  await p.setViewportSize({width:390,height:700});
  await panel(p,3);
  assert.equal(await input.inputValue(),'Keep this draft');
  assert.deepEqual(await layout(p),initial);
  await touch.detach();
});

test('split, resize, relocate, balance and zoom use the same persisted pane tree',async t=>{
  const p=await open(t,'panes');
  await p.locator('.tile').first().press('h');
  await choose(p,'service:billing');
  const split=await layout(p);
  assert.equal(split.tiles.length,7);
  assert.equal(await active(p),'service:billing');
  assert.ok(split.tiles.every(r=>typeof r.pane==='string'));
  const tile=(s,id)=>s.tiles.find(r=>r.id===id);
  const billing=tile(split,'service:billing').pane;
  const inventory=tile(split,'product:system-inventory').pane;
  assert.equal(billing,inventory.slice(0,-4)+'x50b');
  const box=await selected(p).boundingBox();
  await selected(p).press('Control+Alt+ArrowRight');await saved(p);
  assert.equal(tile(await layout(p),'service:billing').pane,billing.slice(0,-4)+'x55b');
  assert.ok((await selected(p).boundingBox()).width < box.width);
  await selected(p).press('Control+Alt+Shift+ArrowLeft');await saved(p);
  assert.equal(tile(await layout(p),'service:billing').pane,billing.slice(0,-4)+'x45b');
  await selected(p).press('v');
  await p.getByLabel('Find a tile').fill('metric:security');
  await p.getByText('Move here',{exact:true}).click();await saved(p);
  const moved=await layout(p);
  assert.equal(moved.tiles.length,7);
  assert.equal(new Set(moved.tiles.map(t=>t.id)).size,7);
  assert.equal(tile(moved,'metric:security').pane,tile(moved,'service:billing').pane.slice(0,-4)+'y50b');
  await selected(p).press('Control+Alt+ArrowDown');await saved(p);
  assert.ok(tile(await layout(p),'metric:security').pane.endsWith('y55b'));
  await selected(p).press('b');await saved(p);
  const balanced=await layout(p);
  assert.ok(balanced.tiles.every(t=>/^(?:[xy]50[ab])*$/.test(t.pane)));
  await selected(p).press('z');
  assert.equal(await p.locator('.tile').count(),1);
  await selected(p).press('Escape');
  assert.deepEqual(await layout(p),balanced);
  assert.equal(await p.locator('.tile').count(),7);
  await snap(p,'panes');
  await p.reload();
  await p.locator('.tiles.tiled .tile').first().waitFor();
  assert.deepEqual(await layout(p),balanced);
  assert.equal(await p.getByRole('separator').count(),6);
  await control(p,'Grid').click();await saved(p);
  assert.ok((await layout(p)).tiles.every(t=>!Object.hasOwn(t,'pane')));
  await control(p,'Undo layout change').click();await saved(p);
  assert.deepEqual((await layout(p)).tiles,balanced.tiles);
});

test('focusable and draggable dividers commit one edit, tile drag swaps panes, commands respect editing',async t=>{
  const p=await open(t,'divider');
  const initial=await layout(p);
  const divider=p.locator('.divider[data-path=""]');
  assert.equal(await divider.getAttribute('aria-orientation'),'horizontal');
  await divider.press('ArrowUp');await saved(p);
  assert.equal(await divider.getAttribute('aria-valuenow'),'45');
  await divider.press('Enter');await saved(p);
  assert.equal(await divider.getAttribute('aria-valuenow'),'50');
  const rect=await divider.boundingBox();
  const travel=await divider.evaluate(line=>(line.parentElement.clientHeight-line.offsetHeight)/10);
  const x=rect.x+12,y=rect.y+rect.height/2;
  await p.mouse.move(x,y);
  await p.mouse.down();
  await p.mouse.move(x,y+travel,{steps:4});
  await p.mouse.up();await saved(p);
  const dragged=await layout(p);
  assert.equal(dragged.revision,initial.revision+3);
  assert.equal(await divider.getAttribute('aria-valuenow'),'60');
  await p.locator('.tile').nth(0).dragTo(p.locator('.tile').nth(1));await saved(p);
  const swapped=await layout(p);
  assert.deepEqual(swapped.tiles.map(t=>t.pane),dragged.tiles.map(t=>t.pane));
  assert.equal(swapped.tiles[0].id,dragged.tiles[1].id);
  const input=p.getByLabel('Dashboard command');
  await input.fill('');await input.pressSequentially('hvbz');
  await input.press('Control+Alt+ArrowLeft');
  assert.equal(await input.inputValue(),'hvbz');
  assert.deepEqual(await layout(p),swapped);
  for (const cmd of ['balance','split right with Orders','resize left']) {
    await input.fill(cmd);await input.press('Enter');await saved(p);
  }
  assert.equal(await active(p),'service:orders');
  assert.ok((await layout(p)).tiles.find(t=>t.id==='service:orders').pane.endsWith('x45b'));
  await input.fill('zoom');await input.press('Enter');
  assert.equal(await p.locator('.tile').count(),1);
  await control(p,'Restore layout').click();
  await p.locator('.keys').click();
  await p.getByText('Split right / down',{exact:true}).waitFor();
});

test('tablet controls collapse the last sibling, resize and add a split without page overflow',async t=>{
  const p=await open(t,'touch-panes',768);
  await p.locator('.tiles.tiled .tile').first().waitFor();
  for (let i=0;i<5;i++) {await control(p,'Remove selected tile').tap();await saved(p)}
  assert.equal((await layout(p)).tiles[0].pane,'');
  await control(p,'Split down').tap();
  await p.getByLabel('Find a tile').fill('service:orders');
  await p.locator('.choices button').tap();await saved(p);
  assert.deepEqual((await layout(p)).tiles.map(t=>t.pane),['y50a','y50b']);
  await control(p,'Resize').tap();await control(p,'Resize down').tap();await saved(p);
  assert.deepEqual((await layout(p)).tiles.map(t=>t.pane),['y55a','y55b']);
  await control(p,'Add tile').tap();
  await choose(p,'service:billing');
  assert.equal((await layout(p)).tiles.length,3);
  await p.setViewportSize({width:320,height:810});
  await p.locator('.frame.mobile .tiles.single [data-id="service:billing"]').waitFor();
  assert.equal(await p.locator('.tile').count(),1);
  assert.ok(await p.evaluate(()=>document.documentElement.scrollWidth<=innerWidth));
  await snap(p,'panes-mobile');
});

test('pane inputs reject incomplete trees, and revoked leaves promote the surviving sibling',async t=>{
  const p=await open(t,'validation');
  const result=await p.evaluate(()=>{
    const invalid=[
      [{id:'one',pane:'x50a'},{id:'two'}],
      [{id:'one',pane:'x50a'},{id:'two',pane:'x50a'}],
      [{id:'one',pane:'x50a'},{id:'two',pane:'x40b'}],
      [{id:'one',pane:'x50a'},{id:'two',pane:'y50b'}],
      [{id:'one',pane:''},{id:'two',pane:'x50a'}],
      [{id:'one',pane:'x55b'}],
      [{id:'one',pane:'x57a'},{id:'two',pane:'x57b'}],
      [{id:'one',pane:'x50a'.repeat(13)}],
    ];
    const leaves=[{id:'a',pane:'x50a'},{id:'b',pane:'x50by60a'},{id:'c',pane:'x50by60b'}];
    return {reject:invalid.every(rows=>{try {paneTree(rows);return false} catch {return true}}),
      survivors:keepTiles(leaves,t=>t.id!=='a')};
  });
  assert.equal(result.reject,true);
  assert.deepEqual(result.survivors,[{id:'b',pane:'y60a'},{id:'c',pane:'y60b'}]);
});

// Measure the synchronous key handler and forced layout in the same page.
// Keep browser startup, simulated network, persistence and painting out of the interval.
if (process.env.HASHISH_DASHBOARD_BENCH==='1') test('keyboard pane selection timing',async t=>{
  const p=await open(t,'selection-timing');
  await p.locator('.tiles.tiled').waitFor();
  await p.evaluate(()=>document.fonts.ready);
  const samples=await p.evaluate(()=>{
    const root=document.querySelector('main').shadowRoot;
    const selected=()=>root.querySelector('.tile[aria-pressed=true]');
    const ms=[];
    for (let i=0;i<260;i++) {
      const before=selected();
      const key=i%2?'ArrowLeft':'ArrowRight';
      const event=new KeyboardEvent('keydown',{key,bubbles:true,cancelable:true});
      const start=performance.now();
      before.dispatchEvent(event);
      const after=selected();
      const bounds=after.getBoundingClientRect();
      const elapsed=performance.now()-start;
      if (after===before || bounds.width<=0) throw Error('Expected a visible neighboring pane');
      if (i>=10) ms.push(elapsed);
    }
    return ms;
  });
  const sorted=samples.slice().sort((a,b)=>a-b);
  const percentile=p=>sorted[Math.ceil(sorted.length*p)-1];
  t.diagnostic(JSON.stringify({browser:browser.version(),viewport:p.viewportSize(),
    operation:'select-pane',warmup:10,unit:'ms',p50:percentile(.50),p95:percentile(.95),
    p99:percentile(.99),samples}));
});

test('system palette follows the device without losing focus, drafts or writing revisions',async t=>{
  const p=await open(t,'follow-device');
  const chat=p.getByRole('textbox',{name:'Dashboard command'});
  await p.emulateMedia({colorScheme:'light'});
  await chat.fill('theme system');
  await chat.press('Enter');
  await saved(p);
  const original=await layout(p);
  assert.equal(original.theme,'system');
  await chat.fill('split right');
  await chat.press('ArrowLeft');
  await p.emulateMedia({colorScheme:'dark'});
  await p.locator('.frame[data-theme=midnight]').waitFor();
  assert.equal(await p.locator('body').getAttribute('data-theme'),'midnight');
  assert.deepEqual(await chat.evaluate(e=>[e.value,e.selectionStart,e===e.getRootNode().activeElement]),
    ['split right',10,true]);
  await p.emulateMedia({colorScheme:'light'});
  await p.locator('.frame[data-theme=paper]').waitFor();
  assert.deepEqual(await layout(p),original);
  await p.reload();
  await p.locator('.frame[data-preference=system]').waitFor();
  await p.emulateMedia({colorScheme:'dark'});
  await p.locator('.frame[data-theme=midnight]').waitFor();
  assert.deepEqual(await layout(p),original);
});

test('mobile system Grove survives reload, switching modes and explicit theme undo',async t=>{
  const p=await open(t,'follow-mobile',768);
  await p.emulateMedia({colorScheme:'light'});
  await p.locator('.themes').tap();
  await p.getByRole('button',{name:'System · Grove',exact:true}).tap();
  await saved(p);
  await p.locator('.frame[data-theme=grove]').waitFor();
  assert.equal((await layout(p)).theme,'system-grove');
  await p.setViewportSize({width:320,height:810});
  await p.locator('.frame.mobile[data-theme=grove]').waitFor();
  await p.emulateMedia({colorScheme:'dark'});
  await p.locator('.frame[data-theme=midnight]').waitFor();
  await p.reload();
  await p.locator('.frame.mobile[data-preference=system-grove][data-theme=midnight]').waitFor();
  await p.setViewportSize({width:768,height:940});
  await p.locator('.themes').tap();
  const choice=p.locator('.swatch[data-pick=system-grove]');
  assert.equal(await choice.getAttribute('aria-pressed'),'true');
  await p.emulateMedia({colorScheme:'light'});
  await p.locator('.swatch[data-pick=system-grove][data-theme=grove]').waitFor();
  await p.getByRole('button',{name:'Paper',exact:true}).tap();
  await saved(p);
  await p.emulateMedia({colorScheme:'dark'});
  await p.evaluate(()=>new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done))));
  assert.equal(await p.locator('.frame').getAttribute('data-theme'),'paper');
  assert.equal((await layout(p)).theme,'paper');
  await p.locator('.undo').tap();
  await saved(p);
  await p.locator('.frame[data-preference=system-grove][data-theme=midnight]').waitFor();
  assert.ok(await p.evaluate(()=>document.documentElement.scrollWidth<=innerWidth));
});
