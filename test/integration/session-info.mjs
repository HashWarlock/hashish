// Browser transport only. The native V child owns the pane, session and
// action policy. A route intercepts every request before it reaches DNS.
import assert from 'node:assert/strict';
import {spawn} from 'node:child_process';
import {once} from 'node:events';
import {createInterface} from 'node:readline';
import {join,resolve} from 'node:path';
import {chromium} from 'playwright';

const binary=resolve(process.argv[2] ?? 'bin/session-pane');
const origin='https://session.invalid/';
const browser=await chromium.launch({headless:true,executablePath:process.env.CHROMIUM_PATH});
try{
  for(const [device,width,height] of [['desktop',1200,780],['phone',390,844]]){
    const child=spawn(binary,[],{stdio:['pipe','pipe','inherit']});
    const ended=once(child,'exit');
    const lines=createInterface({input:child.stdout})[Symbol.asyncIterator]();
    const request=async command=>{
      child.stdin.write(command+'\n');
      const next=await lines.next();
      assert.equal(next.done,false);
      return JSON.parse(next.value);
    };
    const touch=device==='phone';
    const page=await browser.newPage({viewport:{width,height},isMobile:touch,hasTouch:touch,serviceWorkers:'block'});
    const errors=[];
    page.setDefaultTimeout(10000);
    page.on('pageerror',e=>errors.push(e.message));
    page.on('dialog',async dialog=>{errors.push('unexpected dialog');await dialog.dismiss();});
    let count=0;
    await page.route('**/*',async route=>{
      const r=route.request();
      if(r.url()!==origin || !r.isNavigationRequest() || !['POST','GET'].includes(r.method())){
        errors.push('unexpected network request');
        return route.abort();
      }
      const command=r.method()==='GET'?'open':new URLSearchParams(r.postData()).get('info');
      const reply=await request(command);
      count++;
      await route.fulfill({contentType:'text/html; charset=utf-8',headers:{
        'cache-control':'no-store','content-security-policy':"default-src 'none'; style-src 'unsafe-inline'; form-action 'self'",
      },body:reply?'<!doctype html><html lang="en"><meta name=viewport content="width=device-width,initial-scale=1">'+
          '<title>Session Info</title><style>body{margin:0}'+reply.style+'</style><main>'+reply.body+'</main></html>':
          '<main>Session info unavailable</main>'});
    });
    const button=name=>page.getByRole('button',{name,exact:typeof name==='string'});
    async function activate(name){
      const control=button(name);
      await control.waitFor();
      if(!touch)await control.focus();
      const pending=page.waitForEvent('load');
      if(touch)await control.tap();
      else await control.press('Enter');
      await pending;
      assert.ok(await page.evaluate(()=>document.documentElement.scrollWidth<=window.innerWidth));
    }
    try{
      await page.goto(origin);
      assert.equal(await page.getByRole('navigation').getByRole('button').count(),6);
      await activate('Trace');
      await activate('Model · Billing review');
      assert.match(await page.locator('aside pre').innerText(),/Billing review/);
      await activate('Tool · Retention policy');
      assert.match(await page.locator('aside pre').innerText(),/Retention policy/);
      await activate('Check retention for billing records');
      assert.deepEqual(await page.locator('aside dd').allTextContents(),['126','32','48','0']);
      assert.equal(await button('Show entry').getAttribute('aria-expanded'),'false');
      assert.equal(await page.getByRole('heading',{name:'Entry 9',exact:true}).count(),1);
      if(process.argv[3])await page.screenshot({path:join(process.argv[3],device+'.png'),fullPage:true});
      const stale=await button('Show entry').getAttribute('value');
      await activate('Show entry');
      assert.equal(await button('Hide entry').getAttribute('aria-expanded'),'true');
      assert.match(await page.locator('aside pre').innerText(),/pi\.user/);
      await activate('Hide entry');
      assert.doesNotMatch(await page.content(),/pi\.user/);
      assert.equal(await request(stale),false);
      assert.equal(await request('show'),false);
      assert.equal(await request('append'),true);
      await activate('Refresh');
      assert.equal(await page.locator('img,script').count(),0);
      await activate(/^<img src/);
      assert.doesNotMatch(await page.content(),/only-in-record/);
      await activate('Show entry');
      assert.match(await page.locator('aside pre').innerText(),/only-in-record/);
      assert.equal(await page.locator('img,script').count(),0);
      await activate('Prompt');
      assert.equal(await page.getByText('Prompt in effect',{exact:true}).count(),1);
      await activate('Context');
      assert.equal(await page.getByText('Model context',{exact:true}).count(),1);
      await activate('Tasks');
      assert.match(await page.locator('section').innerText(),/No tasks/);
      await activate('Data');
      assert.equal(await page.getByText('Conversation activity',{exact:true}).count(),1);
      await activate('Overview');
      assert.doesNotMatch(await page.content(),/only-in-record/);
      await activate('Trace');
      await activate('Review the invoice export');
      assert.equal(await request('revoke'),true);
      await activate('Show entry');
      assert.equal(await page.locator('main').innerText(),'Session info unavailable');
      assert.deepEqual(errors,[]);
      assert.equal(count,18);
      console.log('PASS',device,width+'x'+height,count,'views, six sections,',touch?'touch':'keyboard',
        'disclosure, stale and forged commands, escaped text, append, denial, no network');
    }finally{
      await page.close();
      child.stdin.end('exit\n');
      assert.deepEqual(await ended,[0,null]);
    }
  }
}finally{await browser.close();}
