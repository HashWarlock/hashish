// Two original Transcript lifecycle tests against the shipped V reader.
// Pi test code is pinned (MIT, docs/vroom/PI-LICENSE). Only the fixture
// provides the component mount, card registration and browser transport.
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {createRequire,stripTypeScriptTypes} from 'node:module';
import {source} from './lib-pinned-roam.mjs';

const require=createRequire(new URL('../test/integration/package.json',import.meta.url));
const {transformSync}=require('esbuild');
const {chromium}=require('playwright');
const asset=name=>readFileSync(new URL('../hashish/internal/canvas/'+name+'.js',import.meta.url),'utf8');
const controller=asset('vroom').match(/class TranscriptScroll \{[\s\S]*?\n\}/)?.[0];
assert.ok(controller);
const plain=source('plugins/transcript/test/plain-list.test.tsx');
const swap=source('plugins/transcript/test/virtual-list-swap.test.ts');
assert.ok(plain.includes('const pi =')&&swap.includes('const SWAP_CARD ='));
const jsx=transformSync(plain.slice(plain.indexOf('const pi =')),{loader:'tsx',jsxFactory:'mount',target:'es2022'}).code;
assert.doesNotMatch(jsx,/\bimport\s*[('"{}]|\brequire\s*\(/);
const script=stripTypeScriptTypes(swap.slice(swap.indexOf('const SWAP_CARD =')));
const browser=await chromium.launch({headless:true,executablePath:process.env.CHROMIUM_PATH});
try{
  const page=await browser.newPage({serviceWorkers:'block'});
  const errors=[];
  page.on('pageerror',error=>errors.push(error.message));
  await page.route('**/*',route=>route.abort());
  const cdp=await page.context().newCDPSession(page);
  const collect=()=>cdp.send('HeapProfiler.collectGarbage');
  await page.exposeFunction('collect',collect);
  for(const name of ['tiling','viewport','reader'])await page.addScriptTag({content:asset(name)});
  await page.addScriptTag({content:controller+'\nglobalThis.TranscriptScroll=TranscriptScroll;'});
  await page.evaluate(install);
  const first=await page.evaluate(runPlain,jsx);

  // Keep writes in memory. A fresh card's hasResult callback belongs
  // to the mounted row and captures the generation token in the test.
  let pending;
  const states=[];
  const runtime={
    async apply(){
      assert.ok(pending);
      const code=stripTypeScriptTypes(pending.replace(/^import [^;]+;/gm,'').replace('export default ',''));
      assert.doesNotMatch(code,/\bimport\s*[('"{}]|\brequire\s*\(/);
      pending=undefined;
      states.push(await page.evaluate(register,code));
      await collect();
      assert.equal(await page.evaluate(()=>cardGenerations.at(-1).deref()!==undefined),true);
    },
  };
  const bridge={
    evaluate:code=>page.evaluate(code),
    wait:async code=>{const held=await page.waitForFunction(code);await held.dispose();},
    call:method=>{
      assert.ok(['Runtime.discardConsoleEntries','HeapProfiler.collectGarbage'].includes(method));
      return cdp.send(method);
    },
  };
  const codingWorld=async()=>({page:{browser:bridge,server:runtime,open:async()=>{}},
    close:async()=>{await page.evaluate(()=>unmount());}});
  const tests=[];
  const host={codingWorld,context:{},DESKTOP:{},BROWSER_SKIP:false,assert,
    address:()=>'',pluginFile:()=> 'swap-card',writeFile:(file,text)=>{assert.equal(file,'swap-card');pending=text;},
    describe:(_,options,fn)=>{assert.equal(options.skip,false);fn();},
    it:(name,fn)=>tests.push({name,fn}),noErrors:()=>assert.deepEqual(errors,[])};
  Function(...Object.keys(host),'"use strict";\n'+script)(...Object.values(host));
  assert.equal(tests.length,1);
  await tests[0].fn();
  assert.deepEqual(states,['inline','after','after','after']);
  // Give Chromium a chance to paint the removal before probing the detached
  // row. The pinned test already settles each mount this way. Keep the page,
  // controller and original WeakRefs alive for the final collection.
  await page.evaluate(()=>new Promise(done=>
    requestAnimationFrame(()=>requestAnimationFrame(()=>requestIdleCallback(()=>done(true))))));
  assert.equal(await page.locator('[data-transcript-scroller]').count(),0);
  await collect();
  const retained=await page.evaluate(()=>cardGenerations.map(ref=>ref.deref()!==undefined));
  assert.deepEqual(retained,[false,false,false,false]);
  assert.deepEqual(errors,[]);
  console.log(JSON.stringify({callbacks:[first,tests[0].name],states,retained}));
}finally{await browser.close();}

function install(){
  const scroll=new TranscriptScroll();
  globalThis.unmount=()=>{
    scroll.stop();
    document.body.replaceChildren();
  };
  globalThis.show=props=>{
    unmount();
    const main=document.body.appendChild(document.createElement('main'));
    const log=main.appendChild(document.createElement('div'));
    log.style.cssText='height:200px;width:420px;overflow:auto;overflow-anchor:none';
    Object.assign(log.dataset,{first:0,total:1,end:1,transcriptScroller:''});
    const row=log.appendChild(document.createElement('div'));
    row.textContent='Result';
    // An attached listener actually holds the row's render scope.
    row.addEventListener('click',()=>props.renderRow({key:'sample'}));
    const button=main.appendChild(document.createElement('button'));
    button.className='room-end';
    button.textContent=props.toEndLabel;
    scroll.watch(log);
  };
}

function register(code){
  const defineFacet=fn=>fn({},{});
  const toolCard=(_,tool,card)=>{
    if(tool!=='swap_card')throw Error('Unexpected tool');
    show({renderRow:card.hasResult,toEndLabel:'Scroll to the end'});
    globalThis.placement=card.hasResult();
  };
  Function('defineFacet','toolCard','"use strict";\n'+code)(defineFacet,toolCard);
  return placement;
}

async function runPlain(code){
  let clean;
  const tests=[];
  const ok=(v,msg)=>{if(!v)throw Error(msg??'Expected truthy value');};
  const id=x=>x;
  const PlainList={};
  const host={
    context:{},PlainList,ids:{person:id,workspace:id,kind:id},
    describe:(_,fn)=>fn(),it:(name,fn)=>tests.push({name,fn}),afterEach:fn=>{clean=fn;},
    assert:{ok,equal:(a,b,msg)=>ok(a===b,msg)},
    waitFor:async fn=>fn(),
    mount:(type,props)=>({type,props}),
    pageStandIns:async()=>({
      render(node){
        if(!node)return unmount();
        if(node.type===PlainList)return show(node.props);
        ok(node.type==='button');
        const next=document.body.appendChild(document.createElement('button'));
        next.dataset.next='';
      },
      close:()=>unmount(),
    }),
    collected:async refs=>{
      for(let i=0;i<20;i++){
        await new Promise(resolve=>setTimeout(resolve,0));
        await collect();
        if(refs.every(ref=>ref.deref()===undefined))return true;
      }
      return false;
    },
  };
  Function(...Object.keys(host),'"use strict";\n'+code)(...Object.values(host));
  ok(tests.length===1);
  try{await tests[0].fn();}finally{await clean();}
  return tests[0].name;
}
