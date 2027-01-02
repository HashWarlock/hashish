// Run Pi's link and provider test bodies against both listeners inside
// real cross-origin frames. Only synthetic documents are served. Router,
// links, probes and test callbacks come from the same pinned tree.
// The menu shell, registry and page data are local test doubles.
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {fileURLToPath} from 'node:url';
import {evaluate,source,save} from './lib-pinned-roam.mjs';
import {routeSource} from './lib-pinned-page.mjs';
import {integration,source as part} from './lib-pinned-react.mjs';

const {build}=integration('esbuild');
const engine=process.env.HASHISH_FRAME_ENGINE??'chromium';
assert.ok(['chromium','webkit','firefox'].includes(engine));
const runner=integration('playwright')[engine];
const executablePath=engine==='chromium'?process.env.CHROMIUM_PATH:runner.executablePath();
const base=evaluate(source('test/plugins/framing-host/link-base.ts'),{},'LINK_BASE');
const {hrefIs}=evaluate(source('test/plugins/framing-host/href-is.ts'),{eventually:fn=>fn()},'({hrefIs})');
const wasm=readFileSync(new URL('../hashish/internal/canvas/apps.js',import.meta.url),'utf8');
const probe='test/plugins/base-probe/web.tsx';
const frameSource=[
  'import {useState,useMemo,useCallback,useContext,createContext,useSyncExternalStore} from "react";',
  'import {createRoot} from "react-dom/client";',
  'import {flushSync} from "react-dom";',
  'const ProbeModalRoute="roam-test-base-probe.probe";',
  'const chord={},LinkBase={},DrawingApp=createContext(undefined);',
  'const useHost=()=>chord,useRegistry=()=>window.prefix;',
  'const currentAddress=()=>location.pathname+location.search,useAddress=()=>pageOf(currentAddress());',
  'const usePopup=()=>({}), popup=createContext(null);',
  'const shell=({children})=><>{children}</>;',
  'const Menu={Root:({children})=>{const state=useState(false);return <popup.Provider value={state}>{children}</popup.Provider>},',
  '  Trigger:props=>{const [,show]=useContext(popup);return <button {...props} onClick={()=>show(true)}/>},',
  '  Portal:shell,Positioner:shell,Popup:props=>useContext(popup)[0]?<div {...props}/>:null,',
  '  LinkItem:({closeOnClick,...props})=>{const [,show]=useContext(popup);return <a {...props} onClick={()=>closeOnClick&&flushSync(()=>show(false))}/>}};',
  'function navigate(path){history.pushState({}, "", path);if(location.pathname==="/")document.body.dataset.baseProbe="home"}',
  'function reactivateScreen(){window.reactivated++}',
  routeSource,part('src/things/target-key.ts','export function sameTarget('),
  part('src/api/v1/web/links.ts','export function useLinkHref('),
  source('src/things/view-host.ts').replace(/^import [^;]+;/gm,'').replace(/^export /gm,''),
  part(probe,'function HostProbe()', 'function ViewportProbe()'),
  part(probe,'function OpenButton(', 'function HeldProbe()').replace('const links = useLinks();',
    'const provider=useContext(ViewHostContext);const links=window.native?VroomPageOrder.links(()=>({provider})):useLinks();'),
  part(probe,'function LinksProbe()'),
  'window.reactivated=0;window.live=true;',
  'const router={pageOf,routeOf,sameTarget,current:()=>window.live?{base:window.prefix,navigate,reactivate:reactivateScreen}:null};',
  'window.stopFollowing=window.native?VroomPageOrder.follow(document,router):followLinks(()=>window.prefix);',
  'const root=createRoot(document.getElementById("root"));',
  'flushSync(()=>root.render(location.search.includes("probe=host")?<HostProbe/>:<LinksProbe/>));',
].join('\n');
const {outputFiles}=await build({stdin:{contents:frameSource,loader:'tsx',resolveDir:fileURLToPath(new URL('../test/integration/',import.meta.url))},
  bundle:true,minify:true,platform:'browser',jsx:'automatic',write:false,define:{'process.env.NODE_ENV':'"production"'}});
const runtime=outputFiles[0].text;
const browser=await runner.launch({executablePath,headless:true});
const doc='https://pi.test',shell='https://shell.test';
let native=false,active,frame;
const page=await browser.newPage({serviceWorkers:'block'});
page.setDefaultTimeout(20000);
const errors=[];
page.on('pageerror',error=>errors.push(error.message));
// Reuse one isolated tab. Replace the whole child document and its
// event listeners for every example. No request leaves this adapter.
await page.route('**/*',route=>{
  const request=route.request(),url=new URL(request.url());
  if(!request.isNavigationRequest())return route.abort();
  if(url.origin===shell)return route.fulfill({contentType:'text/html',
    body:'<!doctype html><body></body>'});
  if(url.origin===doc)return route.fulfill({contentType:'text/html',body:'<!doctype html><main id="root"></main>'});
  return route.abort();
});
async function openPage(){
  return active={
    async open(path){
      const src=doc+path;
      const loaded=page.waitForEvent('framenavigated',f=>f.url()===src);
      await page.evaluate(url=>{
        const el=document.createElement('iframe');
        el.width='1000';el.height='650';el.src=url;
        document.body.replaceChildren(el);
      },src);
      frame=await loaded;
      await frame.waitForLoadState();
      assert.ok(frame.parentFrame());
      await frame.evaluate(({native,base})=>{
        window.native=native;window.prefix=base;
        // Engines that predate the Navigation API still exercise their
        // native History API. Report the pushes to the same test probe.
        if(!window.navigation){
          window.navigation=new EventTarget();
          const original=history.pushState.bind(history);
          history.pushState=(...args)=>{
            original(...args);
            navigation.dispatchEvent(Object.assign(new Event('navigate'),{navigationType:'push'}));
          };
        }
      },{native,base});
      if(native)await frame.addScriptTag({content:wasm});
      await frame.addScriptTag({content:runtime});
      assert.deepEqual(errors,[]);
    },
    browser:{errors,evaluate:s=>frame.evaluate(s),wait:s=>frame.waitForFunction(s),
      click:s=>frame.click(s),enter:()=>page.keyboard.press('Enter'),settled:s=>frame.waitForSelector(s)},
    server:{errors:[]},close:()=>page.evaluate(()=>document.body.replaceChildren()),
  };
}
async function play(path){
  let before,after;
  const checks=[];
  evaluate(source(path),{assert,context:{},BROWSER_SKIP:false,ids:{person:x=>x},DESKTOP:{},openPage,
    LINK_BASE:base,hrefIs,describe:(_,opts,run)=>run(),it:(name,run)=>checks.push({name,run}),
    beforeEach:fn=>{before=fn},afterEach:fn=>{after=fn}});
  for(const {name,run} of checks){
    try {
      await before?.();
      await run();
      assert.deepEqual(active.browser.errors,[]);
    }catch(e){console.error(engine,native?'V':'Pi',name);throw e}
    finally{await after?.()}
  }
  return checks.map(c=>c.name);
}
try{
  await page.goto(shell);
  let first;
  for(native of [false,true]){
    const cases=[...await play('test/follow-links.test.ts'),...await play('test/view-host.test.ts')];
    if(!native)first=cases;
    else assert.deepEqual(cases,first);
    console.log('PASS',engine,native?'V WebAssembly':'Pi',cases.length,'cross-origin link and provider callbacks');
  }
  const shadowPage=await openPage();
  try {
    await shadowPage.open('/w/pi?app=lab.app');
    const result=await shadowPage.browser.evaluate(`(()=>{
      const root=document.body.appendChild(document.createElement('div')).attachShadow({mode:'open'});
      const link=root.appendChild(document.createElement('a'));link.setAttribute('data-pi-roam-reactivate','');
      const clicks=[];
      addEventListener('click',e=>{clicks.push([e.defaultPrevented,location.pathname+location.search,window.reactivated]);e.preventDefault()});
      link.href='/at/w/pi?app=lab.app';link.click();
      link.href=window.prefix+'x/w/other';link.click();
      window.prefix='https://shell.test/pi/acme/p2';link.href=window.prefix+'/w/other';link.click();
      window.live=false;link.href='/w/lost';link.click();
      window.stopFollowing();link.click();
      return clicks;
    })()`);
    assert.deepEqual(result,[[true,'/w/pi?app=lab.app',1],[false,'/w/pi?app=lab.app',1],
      [true,'/w/other',1],[true,'/w/other',1],[false,'/w/other',1]]);
    assert.deepEqual(shadowPage.browser.errors,[]);
    assert.equal(first.length,24);
    save('internal/roomregistry/testdata/pi-link-listener.json',{checks:first,shadow:result});
    console.log('PASS',engine,'shadow anchor, reactivation, prefix boundary, switch, revocation and disposal');
  } finally {await shadowPage.close()}
}finally{await browser.close()}
