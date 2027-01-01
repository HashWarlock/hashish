// Offline browser boundary for Pi's original figures.test.ts callbacks.
// Only test identities and the synthetic provider live here. Production V
// computes the figures, localizes them and decides when to send markup.
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {fileURLToPath} from 'node:url';
import {buildSync} from 'esbuild';
import {chromium,firefox,webkit} from 'playwright';

const reader=readFileSync(new URL('../../hashish/internal/canvas/reader.js',import.meta.url),'utf8');
const react=buildSync({stdin:{contents:"export * from 'react'; export {createRoot} from 'react-dom/client'; export {flushSync} from 'react-dom';",
  resolveDir:fileURLToPath(new URL('.',import.meta.url))},define:{'process.env.NODE_ENV':'"production"'},
  bundle:true,write:false,format:'iife',globalName:'Hooks'}).outputFiles[0].text;
const ids={plugin:id=>id,model:id=>id};
const PHONE={width:390,height:844,phone:true},DESKTOP={width:1280,height:900,phone:false};

export async function replay(source,evaluate,step){
  const engine=process.env.HASHISH_READER_ENGINE||'chromium';
  const browser=await {chromium,firefox,webkit}[engine].launch(
    engine==='chromium'?{executablePath:process.env.CHROMIUM_PATH}:{});
  const callbacks=[],streams=[];
  async function pageWorld({viewport:{width,height},colorScheme,as,name}){
    assert.equal(as,'participant');
    const page=await browser.newPage({viewport:{width,height},colorScheme,serviceWorkers:'block'});
    const errors=[];
    page.setDefaultTimeout(10000);
    page.on('pageerror',error=>errors.push(error.message));
    await page.route('**/*',route=>route.abort());
    let capacity,before;
    async function apply(event){
      const {patch,styles}=await step(event);
      assert.equal(patch.failed,false,event.op);
      if(styles)await page.addStyleTag({content:styles});
      if(patch.changed)await page.evaluate(markup=>globalThis.drawFigures(markup),patch.markup);
      return patch;
    }
    async function answer(text){
      const usage={input:24,output:Math.ceil(text.length/4),cacheRead:12,cacheWrite:4,
        cost:{input:0.01,output:0.02,cacheRead:0,cacheWrite:0,total:0.03}};
      usage.totalTokens=40+usage.output;
      const items=[{kind:'entry',entry:{id:1,model:[{role:'assistant',stopReason:'stop',usage,
        content:[{type:'text',text}]}]}}];
      const patch=await apply({op:'commit',revision:1,items,ledger:{models:{faux:usage},tools:{}},capacity});
      assert.ok(patch.changed);
      assert.ok(patch.markup.includes('CH 30%')&&patch.markup.includes('$0.03'));
    }
    async function stream({text,deltas}){
      assert.equal(deltas,200);
      for(let i=0;i<deltas;i++){
        const piece=text.slice(Math.floor(i*text.length/deltas),Math.floor((i+1)*text.length/deltas));
        await page.evaluate(part=>document.querySelector('output').append(part),piece);
        const patch=await apply({op:'piece',revision:0});
        assert.ok(!patch.changed);
      }
      assert.equal(await page.locator('output').textContent(),text);
      await answer(text);
      streams.push({width,deltas,renders:await page.evaluate(()=>window.figureRenders)});
    }
    async function open(){
      assert.equal(capacity,128000);
      await page.setContent('<main style="container-type:inline-size"><output></output><textarea data-message></textarea>'+
        '<button data-composer-send>Send</button><div id="slot"></div></main>');
      if(before)await page.addScriptTag({content:before});
      await page.addScriptTag({content:reader});
      await page.addScriptTag({content:react});
      await page.evaluate(()=>{
        const {createElement,createRoot,flushSync}=Hooks;
        const root=createRoot(document.querySelector('#slot'));
        function Controls({html}){
          return createElement('div',{'data-composer-figures':'',dangerouslySetInnerHTML:{__html:html}});
        }
        window.drawFigures=html=>flushSync(()=>root.render(createElement(Controls,{html})));
      });
      await apply({op:'open',revision:0,items:[],ledger:{models:{},tools:{}},capacity});
      await page.evaluate(()=>{
        window.detach=VroomReader.bindFigures(document.querySelector('[data-composer-figures]'));
        document.querySelector('[data-composer-send]').onclick=()=>{
          document.querySelector('output').textContent=document.querySelector('[data-message]').value;
        };
      });
    }
    const adapter={
      errors,preload:src=>{before=src;},evaluate:expr=>page.evaluate(expr),
      wait:expr=>page.waitForFunction(expr),text:selector=>page.evaluate(s=>document.querySelector(s)?.textContent??'',selector),
      type:(selector,value)=>page.locator(selector).fill(value),
      async click(selector){
        await page.locator(selector).click();
        if(selector==='[data-composer-send]'){
          const sent=await page.locator('output').textContent();
          assert.equal(sent,'hello');
          await answer(sent);
        }
      },
      call:(method,{type,key})=>{
        assert.equal(method,'Input.dispatchKeyEvent');
        return type==='keyDown'?page.keyboard.down(key):page.keyboard.up(key);
      },
    };
    const server={errors:[],host:{setModel:({model})=>{
      assert.equal(model.model,'faux-1');
      capacity=128000;
    },root:fn=>fn({get:async()=>({stream})})}};
    return {page:{browser:adapter,server,open,as:{name}},team:'test',
      store:fn=>fn({makeWorkspace:()=> 'figures'},{}),shows:selector=>page.locator(selector).waitFor(),
      async close(){
        try{
          const revoked=await apply({op:'revoke',revision:0});
          assert.ok(revoked.changed&&!revoked.markup);
          assert.equal(await page.locator('[data-figure],[data-figure-detail]').count(),0);
          assert.ok(!(await apply({op:'commit',revision:2})).changed);
          await page.evaluate(()=>window.detach());
          assert.deepEqual(errors,[]);
        }finally{await page.close();}
      }};
  }
  let suite='',start,finish;
  try{
    evaluate(source.replace('import.meta.url',JSON.stringify(import.meta.url)),{
      assert,fileURLToPath,ids,PHONE,DESKTOP,pageWorld,context:{},SessionWorkspace:{name:'session'},
      sessionOf:x=>x,ROOT_CONVERSATION:'root',TranscriptProbe:{},TEST_MODEL_PROVIDER:'test',
      testModelProvider:async()=>'faux',asAgents:(host,_session,fn)=>fn(host,{}),
      beforeLoad:(b,js)=>b.preload(js),frames:b=>b.evaluate('new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(()=>r())))'),
      BROWSER_SKIP:false,describe:(name,...args)=>{suite=name;args.at(-1)();},
      beforeEach:fn=>{start=fn;},afterEach:fn=>{finish=fn;},
      it:(name,run)=>callbacks.push({suite,name,start,run,finish}),
    });
    assert.equal(callbacks.length,4);
    for(const test of callbacks){
      await test.start();
      try{await test.run();}finally{await test.finish();}
    }
    assert.equal(streams.length,2);
    return {engine,streams,passed:callbacks.map(({suite,name})=>suite+' '+name)};
  }finally{await browser.close();}
}
