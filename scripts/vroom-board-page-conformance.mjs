// Node 24. Run Pi's board page callbacks under isolated Chromium, then
// replay them against the V screen over a private JSON-lines test pipe.
import assert from 'node:assert/strict';
import {execFileSync,spawn} from 'node:child_process';
import {mkdtempSync,rmSync} from 'node:fs';
import {once} from 'node:events';
import {createInterface} from 'node:readline';
import {join,resolve} from 'node:path';
import {tmpdir} from 'node:os';
import {fileURLToPath} from 'node:url';
import {integration,pinnedBlob,source} from './lib-pinned-react.mjs';
import {save} from './lib-pinned-roam.mjs';

const work=fileURLToPath(new URL('../test/integration/',import.meta.url));
const {build}=integration('esbuild'),{chromium}=integration('playwright');
const base='apps/roam/plugins/canvas/';
const get=name=>pinnedBlob(base+name);
const code=new Map();
for(const name of ['board-view.tsx','camera.ts','caret.ts','commands.ts','drawn.ts','geometry.ts',
    'gestures.ts','items-svg.tsx','live.ts','messages.ts','shared-text.tsx','text-editor.tsx',
    'toolbar.tsx','undo.ts','stroke-font.ts','test/board-view.stand-ins.test.tsx']){
  code.set(name,get(name));
}
// Bring in Pi's actual numeric limits. Schema constructors, empty text
// store and page slots are substitutes. The tests do not post to a model.
const contract=get('contract.ts');
const bounds=['ITEMS_PER_CALL','REACH','STROKE_POINTS_MAX','TEXT_MAX'].map(name=>{
  const line=contract.split('\n').find(l=>l.startsWith('export const '+name+' = '));
  assert.match(line,/= [0-9_]+;$/);return line;
}).join('\n');
code.set('contract.ts',bounds+`
  export const Arrowheads={},Coordinate={},Extent={},Fill={},ItemId={},Palette={},Rotation={},
    StrokeWidth={},BoardViewer={viewer:true},BoardKind={name:'pi.canvas.board'},BoardText={},
    BoardTextView={},ItemChange={},NewItem={};`);
code.set('board.module.css','export default new Proxy({},{get:(_,k)=>String(k)});');
const frame=resolve(work,'board-page-frame.tsx'),host=resolve(work,'board-page-host.tsx');
async function bundle(target) {
  const kit=await build({stdin:{contents:`import "pinned:test/board-view.stand-ins.test.tsx";`,resolveDir:work,loader:'tsx'},
    bundle:true,platform:'browser',jsx:'automatic',write:false,define:{'process.env.NODE_ENV':'"production"'},
    plugins:[{name:'isolated-board',setup(b){
      b.onResolve({filter:/^pinned:/},a=>({path:a.path.slice(7),namespace:'board'}));
      b.onResolve({filter:/.*/,namespace:'board'},a=>{
        const name=a.path.replace(/^\.\.?\//,'');
        if(code.has(name))return {path:name,namespace:'board'};
        if(a.path==='react'||a.path.startsWith('react/'))return {path:integration.resolve(a.path)};
        if(['node:test','node:assert/strict','@testing-library/dom',
          '@earendil-works/pi-roam/v1/testing','@earendil-works/pi-roam/v1/testing/page'].includes(a.path))return {path:frame};
        assert.ok(['@earendil-works/pi-roam/v1','@earendil-works/pi-roam/v1/web','@earendil-works/elanor-react',
          './plugin.ts','./web-plugin.ts','./send.tsx'].includes(a.path),a.path);
        return {path:host};
      });
      b.onLoad({filter:/.*/,namespace:'board'},a=>{
        let contents=code.get(a.path);
        assert.ok(contents,a.path);
        if(a.path.startsWith('test/')){
          contents=contents.replace('import assert from "node:assert/strict";','import {assert} from "node:assert/strict";');
          if(target==='v'){
            // Only the test actor's key differs. The V service does not send
            // a principal to the page. Use the opaque key of the invited peer.
            // Await mounting across the process boundary before inspecting the initial camera.
            contents=contents.replaceAll('page.render(', 'await page.render(')
              .replaceAll('person:bea', "'+window.peerKey+'");
          }
        }
        return {contents,loader:a.path.endsWith('tsx')?'tsx':'ts',resolveDir:work};
      });
    }}]});
  return kit.outputFiles[0].text;
}
const temp=mkdtempSync(join(tmpdir(),'vroom-board-'));
const driver=process.env.HASHISH_BOARD_PAGE_DRIVER??join(temp,'view');
let child,browser,lines,assets,finished;
const root='hashish/internal/roomboard/';
const shots=process.env.HASHISH_BOARD_SHOTS??temp;
const timeout=12000;
async function read(){
  let timer;
  try{
    const line=await Promise.race([lines.next(),new Promise((_,fail)=>{timer=setTimeout(()=>fail(Error('V response timeout')),timeout)})]);
    assert.ok(!line.done,'V screen process closed');
    return JSON.parse(line.value);
  }finally{clearTimeout(timer)}
}
let queue=Promise.resolve();
function request(value){
  const result=queue.then(async()=>{
    child.stdin.write(JSON.stringify(value)+'\n');
    return read();
  });
  queue=result.catch(()=>undefined);return result;
}
async function open(target,js,look,fixture=false) {
  const {width,height,phone}=look.viewport;
  const page=await browser.newPage({viewport:{width,height},serviceWorkers:'block',isMobile:phone,hasTouch:phone,
    colorScheme:look.colorScheme});
  page.setDefaultTimeout(timeout);
  const errors=[];
  page.on('pageerror',e=>{errors.push(e.message);console.error('Page error',e.message.slice(0,220))});
  await page.route('**/*',r=>r.abort());
  if(target==='v')await page.exposeFunction('nativeCall',request);
  await page.setContent('<meta name="viewport" content="width=device-width, initial-scale=1"><style>body{margin:0}[data-host]{height:100vh;display:flex;flex-direction:column}</style><main data-host></main>');
  await page.addStyleTag({content:target==='v'?assets.css:`
    [data-canvas]{display:flex;flex-direction:column;height:100%;min-width:0}
    [data-canvas-bar]{display:flex;align-items:center;overflow:auto;min-height:60px;}
    fieldset,ul{display:flex}ul{list-style:none;white-space:nowrap}
    .paper{flex:1;min-height:0;position:relative} [data-canvas-surface]{width:100%;height:100%;touch-action:none}
    .write,.writing,.shared{position:absolute} foreignObject{overflow:visible}
    textarea{position:absolute;left:20px;top:20px}`});
  await page.evaluate(args=>Object.assign(window,args),{assets:{shell:assets.shell},target,fixture});
  await page.addScriptTag({content:js});
  return {page,errors};
}

// Additional V-only behavior outside Pi's phone layout test.
async function extraChecks(js,phone){
  const {page:p,errors}=await open('v',js,{viewport:phone,colorScheme:'dark'});
  const cdp=await p.context().newCDPSession(p);
  const touch=async(type,points)=>cdp.send('Input.dispatchTouchEvent',{
    type,touchPoints:points.map(([x,y],id)=>({x,y,id:id+1}))});
  const done=()=>p.evaluate(()=>window.boardIdle());
  const items=p.locator('[data-canvas-surface] [data-item]');
  const camera=()=>p.locator('[data-canvas-surface] > g').getAttribute('transform');
  const drag=async(a,b)=>{
    await touch('touchStart',a);await touch('touchMove',b);await touch('touchEnd',[]);await done();
  };
  try{
    await p.evaluate(()=>window.vOpen('editor'));await done();
    const colors=await p.locator('[data-color] i').evaluateAll(els=>els.map(el=>getComputedStyle(el).backgroundColor));
    assert.equal(new Set(colors).size,8,'all eight stroke colors are visible');
    assert.equal(await p.locator('[data-canvas-clear]:visible').count(),0);
    const before=await camera();
    await drag([[100,315],[230,315]],[[45,315],[285,315]]);
    assert.notEqual(await camera(),before);
    assert.equal(await items.count(),0);
    assert.equal(await p.evaluate(()=>visualViewport.scale),1);
    await drag([[55,350]],[[185,480]]);
    assert.equal(await items.count(),1);
    await p.keyboard.press('Control+z');await done();assert.equal(await items.count(),0);
    await p.keyboard.press('Control+Shift+z');await done();assert.equal(await items.count(),1);
    await p.keyboard.press('t');await done();
    await p.touchscreen.tap(65,550);await done();
    const editor=p.locator('[data-canvas-text-editor]');
    await editor.fill('<b>Review & sign</b>');await p.keyboard.press('Escape');await done();
    assert.equal(await items.count(),2);
    assert.equal(await p.locator('foreignObject[data-item]').textContent(),'<b>Review & sign</b>');
    assert.equal(await p.locator('foreignObject b').count(),0);
    assert.deepEqual(await p.evaluate(()=>window.boardActions.filter(x=>x!=='sketch')),['add','erase','restore','add']);
    await p.evaluate(()=>window.vOpen('viewer'));await done();
    assert.equal(await p.locator('[data-tool]').count(),0);
    const base=await camera();
    await drag([[60,310]],[[230,540]]);
    assert.notEqual(await camera(),base);
    assert.equal(await items.count(),0);
    assert.equal(await request({op:'revoke'}),true);
    await p.evaluate(()=>window.vRefresh());
    assert.equal(await p.locator('[data-canvas-surface], [data-canvas-who]').count(),0);
    assert.match(await p.locator('[data-canvas][role=alert]').textContent(),/unavailable/);
    assert.deepEqual(errors,[]);
    await p.evaluate(()=>window.disposeBoard());
    console.log('V extra checks passed: eight swatches, pinch, touch, shortcuts, escaped text, viewer pan, revocation');
  }finally{await p.close()}
}

async function replay(target){
  const js=await bundle(target);
  const viewport=name=>{
    const file=pinnedBlob('apps/roam/src/api/v1/testing/browser.ts');
    const match=file.match(new RegExp('export const '+name+': Viewport = \\{ width: (\\d+), height: (\\d+), phone: (true|false) \\}'));
    assert.ok(match);
    return {width:+match[1],height:+match[2],phone:match[3]==='true'};
  };
  const DESKTOP=viewport('DESKTOP'),PHONE=viewport('PHONE');
  const {page,errors}=await open(target,js,{viewport:DESKTOP,colorScheme:'light'},true);
  let standIns;
  try{
    standIns=await page.evaluate(()=>window.replayBoards());
    assert.deepEqual(errors,[]);assert.equal(standIns.length,10);
    console.log(target,'passed',standIns.length,'board control callbacks');
  }finally{await page.close()}
  const cases=[],views=[];
  async function hooksWorld(look) {
    const {page:p,errors}=await open(target,js,look);
    const cdp=await p.context().newCDPSession(p);
    let initial;
    const label=target+'-'+(look.viewport.phone?'phone':'desktop')+'-'+look.colorScheme;
    const read=code=>p.evaluate(code);
    const wait=code=>p.waitForFunction(code);
    const facet={
      get:async contract=>contract===scope.Things?{}:{add:async({items})=>{initial=items}}
    };
    const world={team:'team',errors,p,label,look,probe:async()=>{
      assert.equal(initial.length,6);
      await p.evaluate(items=>window.boardIn(items),initial);
    },value:read,shows:sel=>p.waitForSelector(sel,{state:'attached'}),
      page:{server:{host:{root:fn=>fn(facet)}},browser:{
        evaluate:read,wait,call:(op,args)=>{assert.ok(['Input.dispatchMouseEvent','Input.insertText'].includes(op));return cdp.send(op,args)},
        box:sel=>p.locator(sel).boundingBox(),text:sel=>p.locator(sel).textContent(),
        click:sel=>p.locator(sel).click(),escape:()=>p.keyboard.press('Escape'),
        screenshot:async path=>{await p.evaluate(()=>window.boardIdle());await p.screenshot({path})}
      }}};
    return world;
  }
  async function closeChecked(world){
    const {p,errors,look}=world;
    try{
      await p.evaluate(()=>window.boardIdle());
      const stats=await p.evaluate(()=>({
        count:document.querySelectorAll('[data-canvas-surface] [data-item]').length,
        scale:window.visualViewport.scale,blinks:window.__blinks??null,
        here:/\(you\)/.test(document.querySelector('[data-canvas-who]')?.textContent??'')
      }));
      views.push({look,...stats});
      await p.evaluate(()=>window.disposeBoard());
      assert.deepEqual(errors,[]);
    }finally{await p.close()}
  }
  // Run the exact browser callbacks, including boardIn, mouse and drawn.
  // The synthetic Things bridge collects their seeds. newItemOf runs in
  // the page bundle on the same inputs, before admission to the test host.
  const scope={assert,join,BROWSER_SKIP:false,DESKTOP,PHONE,SHOTS:join(shots,target),
    hooksWorld,closeChecked,context:{},BY:{},BoardKind:{},BoardView:{},Things:{},
    makeThing:async()=>({thing:'board'}),newItemOf:shape=>shape,
    describe:(_name,options,fn)=>{assert.equal(options.skip,false);fn()},
    it:(title,run)=>cases.push({title,run})};
  const body=source('plugins/canvas/test/board-view.test.ts','describe("the board view, in a browser"');
  new Function(...Object.keys(scope),'"use strict";\n'+body)(...Object.values(scope));
  assert.equal(cases.length,3);
  for(const one of cases){await one.run();console.log(target,one.title)}
  if(target==='v')await extraChecks(js,PHONE);
  return {standIns,views};
}

try{
  if(!process.env.HASHISH_BOARD_PAGE_DRIVER){
    const compiler=resolve('.tools/v',process.platform==='win32'?'v.exe':'v');
    execFileSync(compiler,['-cc','gcc','-cflags','-pipe','-o',driver,root+'screen_test.v'],{stdio:'inherit'});
  }
  child=spawn(driver,[],{env:{...process.env,HASHISH_BOARD_TEST_PIPE:'1',HASHISH_BOARD_SCREEN_BENCH:'0'},stdio:['pipe','pipe','inherit']});
  finished=once(child,'exit');
  lines=createInterface({input:child.stdout})[Symbol.asyncIterator]();
  assets=await read();
  browser=await chromium.launch({executablePath:process.env.CHROMIUM_PATH,headless:true});
  const pi=await replay('pi'),actual=await replay('v');
  assert.deepEqual(actual,pi);
  child.stdin.end('{"op":"quit"}\n');
  assert.equal((await finished)[0],0);
  save('internal/roomboard/testdata/pi-board-page.json',pi);
  console.log('Matched 10 control callbacks and 3 browser cases against V');
} finally {
  await browser?.close();
  if(child && child.exitCode===null){child.stdin.end();await finished}
  rmSync(temp,{recursive:true,force:true});
}
