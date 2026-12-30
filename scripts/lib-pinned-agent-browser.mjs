// Keep the two original Pi assertions, polling loop, script, step and
// card clicks. Supply an isolated local session instead of a Pi sign-in,
// a production supervisor or an external model. No page makes requests.
import assert from 'node:assert/strict';
import {mkdir,writeFile} from 'node:fs/promises';
import {join,dirname,basename} from 'node:path';
import {createRequire} from 'node:module';
import {source,evaluate} from './lib-pinned-roam.mjs';
import {manifestOf} from './lib-pinned-agent-session.mjs';
import {agentWire,runtime} from './lib-pinned-agent-runtime.mjs';

const {chromium}=createRequire(new URL('../test/integration/package.json',import.meta.url))('playwright');
const AsyncFunction=Object.getPrototypeOf(async function(){}).constructor;
const shell=`<!doctype html><html lang="en"><meta charset="utf-8"><title>Vroom · Checkout</title>
<style>
*{box-sizing:border-box}body{margin:0;background:#f4f5f4;color:#191d20;font:16px/1.5 system-ui}
main{max-width:760px;margin:60px auto;background:white;border:1px solid #ddd;border-radius:14px;box-shadow:0 7px 28px #101a2010}
header{padding:18px 28px;border-bottom:1px solid #ddd;display:flex;gap:16px;align-items:center}
header b{font-size:20px;letter-spacing:-1px}header i{height:9px;width:9px;border-radius:50%;background:#d4a21c}
[data-coding-session],[data-coding-start-composer]{padding:28px}
article{display:flex;align-items:center;gap:14px;padding:16px;border:1px solid #d8dedd;border-radius:10px}
article svg{color:#9b7100}article span{margin-right:auto;color:#17645d}summary{margin:20px 0 10px;cursor:pointer}
aside{border:1px solid #ddd;border-radius:12px;padding:24px;min-width:320px}aside span{float:right}
button{background:#202728;color:white;border:0;padding:10px 16px;border-radius:8px;cursor:pointer}
[data-message]{border:1px solid #aaa;border-radius:6px;margin:12px 0;padding:14px}
[data-reply]{padding:16px 0;margin:0}footer{padding:18px 28px;text-align:right;color:#5b6362}
</style><main><header><b>vroom</b><i></i>Checkout</header>
<section data-coding-start-composer><div data-message contenteditable role="textbox" aria-label="Message"></div>
<button data-composer-send>Send</button></section><footer>Local test session</footer></main></html>`;

export async function agentBrowser(exe,root){
  let current;
  const tasks=[],reports=[];
  const browser=await chromium.launch({executablePath:process.env.CHROMIUM_PATH,headless:true});
  async function startedTurn(t,name,script,edits){
    const dir=join(root,'browser-'+name);
    await mkdir(dir,{mode:0o700});
    const base=runtime(dir,(field,value)=>current[field].push(value));
    await mkdir(base.plugins,{mode:0o700});
    const wire=await agentWire(exe,dir,base,(field,value)=>current[field].push(value));
    t.after(wire.close);
    let receipt,starts=0;
    const original=base.operation;
    base.operation=async (op,args,token)=>{
      if(op==='startCheck')return {kind:'ready',supervised:true};
      if(op==='restart'){
        assert.equal(++starts,1);
        receipt=token;
        return {};
      }
      if(op==='howStarted'){
        assert.equal(token,receipt);
        return {from:100,started:base.started,receipt,failedStarts:[],log:''};
      }
      return original(op,args,token);
    };
    const before=wire.pid();
    for(const [key,txt] of Object.entries(edits)){
      assert.ok(['edited/plugin.json','edited/worker.ts'].includes(key));
      const file=join(base.plugins,key);
      await mkdir(dirname(file),{recursive:true,mode:0o700});
      await writeFile(file,txt);
    }
    const page=await browser.newPage({viewport:{width:1120,height:650}});
    t.after(()=>page.close());
    page.setDefaultTimeout(10000);
    await page.route('**/*',route=>route.abort());
    await page.setContent(shell);
    const [action,after]=script;
    let html;
    const tools={};
    const tool='pi__control__plugins__'+name;
    tools[tool]=async args=>{
      const cmd={tool,conversation:'main',request:'browser-turn',args};
      let result=await wire.exchange(cmd);
      if(name==='restart'){
        assert.equal(result.status,'waiting');
        assert.equal(starts,1);
        base.started=base.now=300;
      }else assert.equal(result.status,'ok');
      // Recycle the V endpoint before presenting the result. A restart
      // reopens the receipt and requires confirmation from the new PID.
      await wire.renew();
      assert.notEqual(before,wire.pid());
      if(name==='restart')result=await wire.exchange(cmd);
      assert.equal(result.status,'ok');
      html=await wire.exchange({render:true,tool,result});
      const body=JSON.parse(result.body);
      current.calls.push({tool,status:result.status,kind:body.kind??'restarted'});
      return body;
    };
    await page.locator('[data-message]').fill('Go');
    await page.evaluate(()=>{
      document.querySelector('[data-composer-send]').onclick=()=>{
        const start=document.querySelector('[data-coding-start-composer]');
        if(!start.querySelector('[data-message]').textContent)return;
        start.outerHTML='<section data-coding-session><div data-composer>Go</div></section>';
      };
    });
    await page.click('[data-composer-send]');
    assert.equal(await page.locator('[data-coding-session] [data-composer]').innerText(),'Go');
    await new AsyncFunction('tools','"use strict";\n'+action.code)(tools);
    assert.equal(current.calls.length,1);
    await page.evaluate(({html,after})=>{
      const section=document.querySelector('[data-coding-session]');
      section.insertAdjacentHTML('beforeend',html);
      const line=document.createElement('p');
      line.dataset.reply='';line.textContent=after;section.append(line);
      section.querySelector('[data-open-plugins]').onclick=()=>{location.hash='plugins'};
    },{html,after});
    current.events.push('new V process before display');
    const adapter={
      wait:expression=>page.waitForFunction(expression),
      text:selector=>page.locator(selector).innerText(),
      click:selector=>page.click(selector),
      evaluate:expression=>page.evaluate(expression),
      screenshot:async file=>{
        const path=join(process.env.HASHISH_AGENT_SHOTS??root,basename(file));
        const bytes=await page.screenshot({path});
        assert.ok(bytes.length>2000);
      }
    };
    t.after(async()=>{
      assert.ok(await page.locator('[data-transcript-script]').isVisible());
      await page.getByRole('button',{name:'Close',exact:true}).click();
      await page.getByRole('button',{name:'Open Plugins'}).click();
      assert.equal(await page.evaluate(()=>location.hash),'#plugins');
      assert.equal(starts,name==='restart'?1:0);
      assert.equal(current.calls.length,1);
    });
    return {pi:{serverPid:()=>wire.pid()},before,browser:adapter};
  }
  try{
    const text=source('plugins/control/test/agent-e2e.test.ts');
    const pick=(a,b)=>text.slice(text.indexOf(a),text.indexOf(b));
    const pinned=pick('const BUILDS','/** The test\'s plugin:')+
      pick('const AFTER =','/** Where the shots go:')+
      pick('const present =','let copy:')+text.slice(text.indexOf('async function restartedAgain'));
    let group;
    evaluate(pinned,{assert,join,SHOTS:root,BROWSER_SKIP:false,manifestOf,startedTurn,
      describe:(name,opts,fn)=>{group=name;fn()},it:(title,opts,fn)=>tasks.push({title,fn,group}),
      callAnswer:(_,args)=>args,
      eventually:async (read,check)=>{for(let i=0;i<10;i++){if(check(await read()))return}assert.fail('Missing server replacement')}});
    assert.equal(tasks.length,2);
    for(const {fn,...meta} of tasks){
      const cleanup=[];
      current={...meta,calls:[],effects:[],events:[]};
      try{await fn({after:f=>cleanup.push(f)})}
      finally{for(const f of cleanup.reverse())await f()}
      reports.push(current);
    }
    console.log('Passed two Chromium callbacks with separate V worker processes');
    return reports;
  }finally{await browser.close()}
}
