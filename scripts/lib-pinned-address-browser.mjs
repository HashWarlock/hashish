// Browser bindings for the pinned address tests. Forms, disabled states,
// approval intents, permissions and text come from the V service.
import assert from 'node:assert/strict';
import {stripTypeScriptTypes} from 'node:module';
import {join} from 'node:path';
import {evaluate,source} from './lib-pinned-roam.mjs';
import {file} from './lib-pinned-public-address.mjs';
import {integration} from './lib-pinned-react.mjs';

const {chromium}=integration('playwright');
const shell=`<!doctype html><html lang="en"><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1"><title>Vroom · Settings</title>
<style>
*{box-sizing:border-box}body{margin:0;background:#f7f7f5;color:#171a1d;font:16px/1.5 system-ui}
main{max-width:720px;margin:5vh auto;background:white;border:1px solid #dededb;border-radius:16px;padding:24px}
header{display:flex;align-items:center;gap:18px;border-bottom:1px solid #eee;padding-bottom:20px}
header b{font-size:22px}header i{height:10px;width:10px;border-radius:50%;background:#d4a21c}
button,input{min-height:44px;border-radius:8px;font:inherit;padding:8px 12px;color:inherit}
button{border:0;cursor:pointer;background:#f0f1f2}button[type=submit]{background:#23272c;color:white}
button:disabled{opacity:.5;cursor:auto}input{border:1px solid #9ba1a7;min-width:0;flex:auto}
ul{padding:0}li,form{display:flex;align-items:center;gap:8px;flex-wrap:wrap}li{padding:10px 0}
li span{margin-right:auto;overflow-wrap:anywhere}h3{font-size:17px}small{color:#765301}
dialog{border:1px solid #ddd;position:fixed;inset:0;max-width:min(92%,480px);border-radius:14px;
box-shadow:0 0 0 150vmax #131a2440;padding:22px}dialog h3,dialog p{width:100%;margin:0 0 12px}
@media(max-width:540px){main{margin:8px;padding:16px}li span,dialog input{width:100%}li button{font-size:14px;padding:6px}}
</style><main><header><b>vroom</b><i></i>Settings</header><div id="root"></div></main></html>`;

// Installed in one network-isolated document. Reuse controls across renders
// so pending input, focus and the original test's element handles stay live.
function install({address,catalog}){
  const root=document.querySelector('#root');
  let chain=Promise.resolve(),mode='add',approval=0,before,active=false,changes=[],part=false;
  const errors=[];
  const send=cmd=>window.addressHost(cmd);
  function paint(markup){
    const template=document.createElement('template');
    template.innerHTML=markup;
    const focused=document.activeElement;
    for(const selector of ['[data-public-address-new]','[data-public-address-changed]',
      '[data-address-add] button','[data-public-address-change] button[type=submit]']){
      const old=root.querySelector(selector),next=template.content.querySelector(selector);
      if(!old || !next)continue;
      for(const key of old.getAttributeNames())if(!next.hasAttribute(key))old.removeAttribute(key);
      for(const key of next.getAttributeNames())old.setAttribute(key,next.getAttribute(key));
      if(next instanceof HTMLInputElement && old.value!==next.value)old.value=next.value;
      next.replaceWith(old);
    }
    root.replaceChildren(template.content);
    if(focused?.isConnected)focused.focus({preventScroll:true});
  }
  function dispatch(cmd){
    chain=chain.then(async()=>{
      const reply=await send(cmd);
      if(reply.denied)throw Error('Unexpected denial during '+cmd.op);
      const {state}=reply;
      if(mode==='add'&&state.mode!=='add')history.pushState({},'','#confirm');
      mode=state.mode;
      paint(part?reply.offer+'<span data-test-held></span>':reply.html);
      if(reply.device){
        // Pi's test-only linkDevice answer. No real identity or link.
        const input=document.createElement('input');
        input.setAttribute('data-device-link-url','');
        input.value=location.origin+'/_pi-roam/sign-in/link/#p.secret';
        root.append(input);
      }
      if(state.pending>approval){
        const id=approval=state.pending;
        changes.push(Object.fromEntries(Object.entries(state.change).filter(([,names])=>names.length)));
        const finish=accepted=>{dispatch({op:'resolve',id,accepted});};
        Promise.resolve(before?.()).then(()=>finish(true),()=>finish(false));
      }
    });
    return chain;
  }
  const act=(action,value='')=>dispatch({op:'handle',action,value});
  root.addEventListener('input',event=>act('input',event.target.value));
  root.addEventListener('submit',event=>{
    event.preventDefault();
    const form=event.target.dataset;
    act('submit',form.publicAddressChange??form.publicAddressRemove);
  });
  root.addEventListener('click',event=>{
    const button=event.target.closest('button');
    if(!button)return;
    if(button.dataset.thingsRow===address){openEditor([],[],['read','edit']);return;}
    const action=button.dataset.action;
    if(action==='device')dispatch({op:'device'});
    else if(action)act(action,button.closest('li')?.dataset.publicAddressHost);
  });
  addEventListener('popstate',()=>{if(mode!=='add')act('cancel');});
  async function settled(){
    for(;;){const pending=chain;await pending;if(chain===pending)return;}
  }
  async function close(){
    await settled();
    if(active)await send({op:'close'});
    active=false;
    root.replaceChildren();
    history.replaceState({},'','/');
  }
  async function openEditor(hosts,other,ticks,inherited=false,pause){
    before=pause;active=true;approval=0;mode='add';changes=[];
    await dispatch({op:'open',hosts,other,role:ticks.includes('edit')?'admin':'viewer',
      here:location.host,inherited});
  }
  const assert={
    ok(ok,msg){if(!ok)throw Error(msg??'Expected condition');},
    equal(a,b){if(a!==b)throw Error('Expected '+String(b)+', got '+String(a));},
    deepEqual(a,b){
      const sorted=(_,v)=>v && Object.getPrototypeOf(v)===Object.prototype?
        Object.fromEntries(Object.entries(v).sort(([a],[b])=>a.localeCompare(b))):v;
      assert.equal(JSON.stringify(a,sorted),JSON.stringify(b,sorted));
    }
  };
  async function waitFor(test){
    const end=performance.now()+5000;
    for(;;){
      await settled();
      try{return test();}catch(e){if(performance.now()>end)throw e;}
      await new Promise(r=>setTimeout(r,12));
    }
  }
  const roles={textbox:'input',button:'button',link:'a[href]',alert:'[role="alert"]'};
  function queryByRole(role,{name}={}){
    return [...root.querySelectorAll(roles[role])].find(e=>!name||(e.ariaLabel||e.textContent)===name)??null;
  }
  function getByRole(...args){
    const node=queryByRole(...args);assert.ok(node,'Missing '+JSON.stringify(args));return node;
  }
  const screen={queryByRole,getByRole,findByRole:(...args)=>waitFor(()=>getByRole(...args)),
    findByText:match=>waitFor(()=>{
      const found=[...root.querySelectorAll('*')].find(e=>typeof match==='function'?match(e.textContent,e):
        typeof match==='string'?e.textContent===match:match.test(e.textContent));
      assert.ok(found,'Missing text '+match);return found;
    })};
  async function input(node,value){
    assert.ok(node.isConnected&&!node.disabled&&!node.readOnly);
    node.value=value;
    node.dispatchEvent(new InputEvent('input',{bubbles:true}));
    await settled();
  }
  const user={clear:node=>input(node,''),click:async node=>{node.click();await settled();},
    async type(node,text){
      await input(node,node.value+text.replace(/\{Enter\}$/,''));
      if(text.endsWith('{Enter}')){node.form.requestSubmit();await settled();}
    }};
  async function opened(ticks=['read','edit'],pause,readOnly=false){
    await openEditor(part?[]:['a.example',location.host],part?[]:['other.example'],ticks,readOnly,pause);
    const on={screen,user,errors};
    return part?on:{on,changes,replaceHosts:hosts=>dispatch({op:'replace',hosts})};
  }
  window.standIn={close,settled,async suite({code,offer}){
    part=offer;
    const rows=[];
    Function('assert','describe','it','opened','messages','address','waitFor','"use strict";\n'+code)(
      assert,(_,fn)=>fn(),(name,fn)=>rows.push({name,fn}),opened,key=>catalog[key],address,waitFor);
    for(const {fn,name} of rows){
      try{await fn();}catch(e){throw Error(name+' / '+e.message);}
      finally{await close();}
    }
    part=false;
    return rows.length;
  }};
}


export async function browserTests(call,address,catalog){
  const browser=await chromium.launch({executablePath:process.env.CHROMIUM_PATH,headless:true});
  const sizes=source('src/api/v1/testing/browser.ts').match(/^export const (?:PHONE|DESKTOP): Viewport = .+;$/gm);
  assert.equal(sizes.length,2);
  const {PHONE,DESKTOP}=evaluate(sizes.join('\n'),{},'{PHONE,DESKTOP}');
  const context={},errors=[],shots=[];
  async function load({width,height,phone}){
    const tab=await browser.newPage({viewport:{width,height},isMobile:phone,hasTouch:phone,serviceWorkers:'block'});
    tab.setDefaultTimeout(8000);
    tab.on('pageerror',error=>errors.push(error.message));
    await tab.route('**/*',route=>route.request().url()==='https://page.example/'?
      route.fulfill({contentType:'text/html',body:shell}):route.abort());
    await tab.goto('https://page.example/');
    await tab.exposeFunction('addressHost',call);
    await tab.evaluate(install,{address,catalog});
    return tab;
  }
  async function openPage({viewport}){
    const tab=await load(viewport);
    const idle=()=>tab.evaluate(()=>window.standIn.settled());
    const page={
      server:{host:{get:async()=>({thing:address})}},
      async open(){
        await tab.evaluate(id=>{
          const row=document.createElement('button');
          row.dataset.thingsRow=id;
          row.textContent='Public address';
          const root=document.querySelector('#root');
          root.setAttribute('data-things-list','');root.append(row);
        },address);
      },
      async press(selector){await tab.locator(selector).click();await idle();},
      browser:{
        errors,settled:async selector=>{await idle();await tab.locator(selector).waitFor();},
        type:async (sel,value)=>{await tab.locator(sel).fill(value);await idle();},
        enter:async()=>{await tab.keyboard.press('Enter');await idle();},
        back:async()=>{await tab.goBack();await idle();},
        wait:expr=>tab.waitForFunction(expr),evaluate:expr=>tab.evaluate(expr),
        async call(method,{text}){
          assert.equal(method,'Input.insertText');
          await tab.keyboard.insertText(text);await idle();
        },
        async screenshot(path){
          assert.ok(await tab.evaluate(()=>document.documentElement.scrollWidth<=innerWidth));
          const data=await tab.screenshot(process.env.HASHISH_ADDRESS_SHOTS?
            {path:join(process.env.HASHISH_ADDRESS_SHOTS,path)}:{});
          assert.ok(data.length>1000);
          shots.push(path);
        }
      },
      async close(){await tab.evaluate(()=>window.standIn.close());await tab.close();}
    };
    return page;
  }
  try{
    const tab=await load(DESKTOP);
    async function suite(name,offer){
      const ts=source('plugins/public-address/test/address-'+name+'.test.tsx');
      const code=stripTypeScriptTypes(ts.slice(ts.indexOf('describe(')));
      return tab.evaluate(args=>window.standIn.suite(args),{code,offer});
    }
    const parts=await suite('parts',true);
    const settings=await suite('settings',false);
    await tab.close();
    const tests=[];
    evaluate(file('test/web.test'),{
      assert,context,join,DESKTOP,PHONE,SHOTS:'',BROWSER_SKIP:false,openPage,owner:{},
      PublicAddressKind:{name:'pi.public-address.address'},OneThing:{},within:()=>context,
      until:(id,test)=>{assert.ok(test(id));return id;},piSettings:()=>'/settings',
      press:({page},selector)=>page.press(selector),
      describe:(_,{skip},fn)=>{assert.equal(skip,false);fn();},it:(_,fn)=>tests.push(fn),
    });
    for(const test of tests)await test();
    assert.deepEqual(errors,[]);
    assert.equal(new Set(shots).size,4);
    return {parts,settings,web:tests.length};
  }finally{await browser.close();}
}
