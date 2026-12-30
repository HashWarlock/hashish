// Pi's original browser assertions, driven against the V page. The
// disposable issuer serves only a local document. No external traffic.
import assert from 'node:assert/strict';
import {execFileSync,spawn} from 'node:child_process';
import {once} from 'node:events';
import {mkdtempSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join,resolve} from 'node:path';
import {createInterface} from 'node:readline';
import {setTimeout as sleep} from 'node:timers/promises';
import {source,evaluate} from './lib-pinned-roam.mjs';
import {integration} from './lib-pinned-react.mjs';

const {chromium}=integration('playwright');
const {LOGIN_FLOW,PROBE_FLOW,PROBE_CODE}=evaluate(source('test/plugins/redirect-probe/own.ts'),
  {},'({LOGIN_FLOW,PROBE_FLOW,PROBE_CODE})');
const sizes=source('src/api/v1/testing/browser.ts').split('\n')
  .filter(s=>/^export const (PHONE|DESKTOP): Viewport =/.test(s));
assert.equal(sizes.length,2);
const {PHONE,DESKTOP}=evaluate(sizes.join('\n'),{},'{PHONE,DESKTOP}');
const OAUTH_CALLBACK_PATH='/x/pi.auth/callback';
const helpers=source('plugins/auth/test/form-page.ts');
const {loginForm,press,otherTabs}=evaluate(helpers.slice(helpers.indexOf('export async function loginForm')),
  {LOGIN_FLOW},'{loginForm,press,otherTabs}');
const PROBE={},CredentialSignIns={},context={};
const cases=[];
const temp=mkdtempSync(join(tmpdir(),'vroom-provider-'));
const driver=resolve(process.env.HASHISH_PROVIDER_PAGE_DRIVER || join(temp,'browser'));
let browser,served=0,providerPages=0;
const active=new Set();

async function eventually(read,check){
  for(let attempt=0;attempt<200;attempt++){
    const value=await read();
    if(check(value))return value;
    await sleep(20);
  }
  throw Error('Expected sign-in event was not observed');
}
async function next(lines){
  let timer;
  try{
    const answer=await Promise.race([lines.next(),new Promise((_,reject)=>{
      timer=setTimeout(()=>reject(Error('Provider fixture timed out')),8000);
    })]);
    assert.ok(!answer.done,'Provider driver exited');
    return JSON.parse(answer.value);
  }finally{clearTimeout(timer)}
}

async function pageWorld({plugins,viewport}){
  assert.deepEqual(plugins,[PROBE]);
  const child=spawn(driver,[],{stdio:['pipe','pipe','inherit'],env:{
    PATH:process.env.PATH,LD_LIBRARY_PATH:process.env.LD_LIBRARY_PATH,HASHISH_PROVIDER_PAGE_REPLAY:'1',
  }});
  const finished=once(child,'exit');
  const lines=createInterface({input:child.stdout})[Symbol.asyncIterator]();
  const call=data=>{child.stdin.write(JSON.stringify(data)+'\n');return next(lines)};
  let ctx,admitted;
  async function close(){
    if(!active.delete(close))return;
    if(admitted)origins.delete(admitted);
    await ctx?.close();
    child.stdin.end();
    const timer=setTimeout(()=>child.kill(),6000);
    try{assert.deepEqual(await finished,[0,null])}finally{clearTimeout(timer)}
  }
  active.add(close);
  const {origin,key,path}=await next(lines);
  assert.match(origin,/^http:\/\/127\.0\.0\.1:\d+$/);
  assert.equal(path,'/x/pi.auth/form');
  origins.add(origin);
  admitted=origin;
  const errors=[],serverErrors=[];
  ctx=await browser.newContext({viewport,serviceWorkers:'block'});
  await ctx.route('**/*',async route=>{
    const req=route.request(),url=new URL(req.url());
    if(url.href===origin+path){
      return route.continue({headers:{...req.headers(),'x-test-client':key}});
    }
    if(url.origin==='https://provider.invalid' && ['/login','/device','/authorize'].includes(url.pathname)){
      providerPages++;
      return route.fulfill({contentType:'text/html',body:'<!doctype html><title>Offline provider</title>'});
    }
    if(url.pathname!=='/favicon.ico')errors.push('Unexpected network request');
    return route.abort();
  });
  const page=await ctx.newPage();
  page.setDefaultTimeout(5500);
  page.on('pageerror',e=>errors.push(e.message));
  page.on('response',res=>{if(res.status()>=400)serverErrors.push(res.status())});
  const cdp=await ctx.newCDPSession(page);
  const {targetInfo}=await cdp.send('Target.getTargetInfo');
  // Stand in for the enclosing product's onDone callback, outside the
  // form. The browser receives only an opaque id and no grant bytes.
  await page.addInitScript(()=>{
    document.addEventListener('DOMContentLoaded',()=>{
      const result=document.createElement('output');
      result.hidden=true;
      result.setAttribute('data-probe-done','');
      document.body.append(result);
      document.addEventListener('vroom-sign-in',event=>{result.textContent=event.detail});
    });
  });
  async function signIns(){
    const attempt=await call({op:'current'});
    return {
      attempt:{value:attempt},
      async start({flow,method}){
        assert.equal(flow,PROBE_FLOW);
        assert.equal(method,'exact');
        await call({op:'elsewhere'});
        this.attempt.value=await call({op:'current'});
        return this.attempt.value.attempt;
      },
      async adopt({flow,attempt}){
        assert.equal(flow,LOGIN_FLOW);
        return {credential:await call({op:'adopt',attempt,flow})};
      },
    };
  }
  const host={root:fn=>fn({get:async (key,{person})=>{
    assert.equal(key,CredentialSignIns);
    assert.equal(person,'fixture');
    return signIns();
  }})};
  const b={
    errors,context:targetInfo.browserContextId,
    call:method=>{assert.equal(method,'Target.getTargets');return cdp.send(method)},
    click:target=>page.locator(target).click(),
    type:(target,value)=>page.locator(target).fill(value),
    settled:async target=>{
      try{await page.locator(target).waitFor({state:'visible'})}
      catch(error){
        const state=await page.evaluate(()=>[...document.querySelectorAll('[data-action]')].map(item=>item.dataset.action));
        console.error('Visible controls',state,'HTTP errors',serverErrors);
        throw error;
      }
    },
    text:target=>page.locator(target).textContent(),
    wait:expression=>eventually(()=>page.evaluate(expression),Boolean),
    evaluate:expression=>page.evaluate(expression),
  };
  return {
    party:{person:'fixture'},page:{browser:b,server:{host,errors:serverErrors}},close,
    async probe(kind,{flow,methods,style}){
      assert.equal(kind,'form');
      await call({op:'open',flow:flow==='login'?LOGIN_FLOW:PROBE_FLOW,methods:methods.split(','),style});
      const result=await page.goto(origin+path);
      assert.equal(result.status(),200);
      assert.equal(result.headers()['cache-control'],'no-store');
      assert.match(result.headers()['content-security-policy'],/script-src 'sha256-/);
      served++;
    },
    shows:b.settled,gone:async selector=>await page.locator(selector).count()===0,
    raw:page,ctx,call,
  };
}

// Keep a refresh in flight while a person sends an answer. The command
// must land before the paused refresh resumes.
async function pendingStatus(){
  const w=await pageWorld({plugins:[PROBE],viewport:DESKTOP});
  const acquired=Promise.withResolvers(),release=Promise.withResolvers();
  let paused=false;
  try{
    await loginForm(w,'oauth');
    await w.raw.evaluate(()=>{window.open=()=>null});
    await press(w);
    await w.shows('[data-providers-doesnt-work]');
    await w.raw.locator('[data-providers-doesnt-work]').click();
    const input=w.raw.locator('[data-providers-prompt]');
    await input.fill('http://localhost:1/callback?code=pasted');
    await w.raw.route('**/x/pi.auth/form',async route=>{
      if(!paused && route.request().postDataJSON()?.op==='status'){
        paused=true;
        acquired.resolve();
        await release.promise;
      }
      await route.fallback();
    });
    await Promise.race([acquired.promise,sleep(4000,undefined,{ref:false}).then(()=>assert.fail('missing refresh'))]);
    await w.raw.locator('[data-providers-submit]').click();
    await w.shows('[data-providers-done]');
    release.resolve();
    await sleep(250);
    assert.ok(await w.raw.locator('[data-providers-done]').isVisible());
    assert.deepEqual(w.page.browser.errors,[]);
  }finally{release.resolve();await w.close()}
}
async function keyPicker(){
  const w=await pageWorld({plugins:[PROBE],viewport:PHONE});
  try {
    await w.probe('form',{flow:'login',methods:'oauth,key',style:'card'});
    await press(w);
    const first=w.raw.locator('[data-providers-method-start="oauth"]');
    await first.waitFor();
    assert.ok(await first.evaluate(el=>document.activeElement===el));
    await w.raw.keyboard.press('Escape');
    await w.shows('[data-providers-start]');
    assert.equal(await w.call({op:'current'}),null);
    await press(w);
    await w.raw.locator('[data-providers-method-start="key"]').click();
    await w.shows('[data-providers-prompt="secret"]');
    const input=w.raw.getByLabel('API key',{exact:true});
    await input.fill('synthetic-unsaved');
    await w.raw.getByRole('button',{name:'Show',exact:true}).click();
    assert.equal(await input.getAttribute('type'),'text');
    assert.ok(await input.evaluate(el=>el===document.activeElement));
    assert.equal(await w.raw.evaluate(()=>localStorage.length+sessionStorage.length),0);
    await w.raw.getByRole('button',{name:'Cancel'}).click();
    await w.shows('[data-providers-start]');
    assert.equal(await w.call({op:'current'}),null);
    assert.equal(await w.raw.locator('input').count(),0);
    assert.deepEqual(w.page.browser.errors,[]);
  }finally{await w.close()}
}

const origins=new Set();
for(const file of ['provider-tab','doesnt-work','sign-in-form']){
  evaluate(source('plugins/auth/test/'+file+'.test.ts'),{
    assert,describe:(_,options,run)=>{assert.equal(options.skip,false);run()},
    it:(name,run)=>cases.push({file,name,run}),BROWSER_SKIP:false,DESKTOP,PHONE,PROBE,
    LOGIN_FLOW,PROBE_FLOW,PROBE_CODE,OAUTH_CALLBACK_PATH,pageWorld,loginForm,press,otherTabs,
    CredentialSignIns,context,eventually,within:()=>{},until:async (watch,done)=>assert.ok(done(watch.value)),
    fetch:async url=>{
      const target=new URL(url);
      assert.ok(origins.has(target.origin));
      assert.equal(target.pathname,OAUTH_CALLBACK_PATH);
      return fetch(target,{redirect:'error'});
    },
  });
}

try{
  assert.equal(cases.length,11);
  if(!process.env.HASHISH_PROVIDER_PAGE_DRIVER)execFileSync('.tools/v/v',
    ['-cc','gcc','-cflags','-pipe','-o',driver,'hashish/internal/auth/provider_page_replay_test.v'],{stdio:'inherit'});
  browser=await chromium.launch({headless:true,executablePath:process.env.CHROMIUM_PATH});
  for(const {file,name,run} of cases){
    await run();
    assert.equal(active.size,0);
    console.log('ok',file,name);
  }
  assert.equal(served,11);
  assert.equal(providerPages,1);
  await pendingStatus();
  console.log('ok Vroom input during status refresh');
  await keyPicker();
  console.log('ok Vroom mobile method focus, key visibility and Escape');
  assert.equal(active.size,0);
  console.log('Matched',cases.length,'pinned browser cases in Chromium',browser.version());
} finally {
  await Promise.all([...active].map(close=>close()));
  await browser?.close();
  rmSync(temp,{recursive:true,force:true});
}
