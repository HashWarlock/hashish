// Playwright adapter for the V testing API. Only a disposable loopback
// service is reachable. The V child never receives the session cookies.
import assert from 'node:assert/strict';
import {createServer} from 'node:http';
import {randomUUID} from 'node:crypto';
import {spawn} from 'node:child_process';
import {once} from 'node:events';
import {createInterface} from 'node:readline';
import {resolve,join} from 'node:path';
import {tmpdir} from 'node:os';
import {fileURLToPath} from 'node:url';
import {mkdtemp,rm,writeFile} from 'node:fs/promises';
import {chromium,firefox,webkit} from 'playwright';
import {choicePages} from './choice-fixture.mjs';

import {worldPages,dataObservation,recordFrames} from './world-fixture.mjs';

const world=process.argv[3]==='--world';
const choices=process.argv[3]==='--choices';
// The page-world driver uses only portable Playwright operations. The
// other suites also inspect Chromium DevTools events and the AX tree.
const engine=world ? process.argv[4]??'chromium' : 'chromium';
assert.ok(['chromium','firefox','webkit'].includes(engine),'Unknown page world browser');
const launcher={chromium,firefox,webkit}[engine];
let pages=new Map(),build;

const html=`<!doctype html><html><head><meta name=viewport content="width=device-width,initial-scale=1"></head>
<style>#tile{position:absolute;left:32px;top:256px;width:120px;height:60px;touch-action:none;
  user-select:none;background:gold;animation:appear 180ms}@keyframes appear{from{opacity:.2}to{opacity:1}}
  @media(prefers-color-scheme:dark){#tile{background:#d4a123}}
  #tile:active{background:#1d232b;color:white}</style>
<body><h1 id=identity>Signed in</h1><div id=viewport></div><div id=path></div>
<input id=input aria-label="Search"><span id=echo></span><span id=last></span><span id=storage></span>
<a id=next href=/w/pi/next>Next</a> <button id=error>Report error</button>
<button id=watch>Observe</button><span id=tooltip></span><div id=tile>Dispatch</div><div id=pointer></div>
<script>
const show=(id,value)=>document.getElementById(id).textContent=value;
show('path',location.pathname);
const tile=document.getElementById('tile');
tile.onpointerdown=e=>{ if(e.isTrusted)tile.setPointerCapture(e.pointerId) };
tile.onpointermove=e=>{
  if(e.isTrusted && tile.hasPointerCapture(e.pointerId))show('pointer','held '+Math.round(e.clientX)+','+Math.round(e.clientY));
};
tile.onpointerup=e=>{
  if(e.isTrusted && tile.hasPointerCapture(e.pointerId))
    show('pointer',(e.pointerType==='touch'?'swiped ':'drop ')+Math.round(e.clientX)+','+Math.round(e.clientY));
};
const watch=document.getElementById('watch');
watch.onpointerenter=e=>{ if(e.isTrusted)show('tooltip','Hovering') };
watch.onpointerdown=e=>{ if(e.isTrusted)show('tooltip','Pressed') };
watch.onpointerup=e=>{ if(e.isTrusted)show('tooltip','Released') };
watch.onclick=e=>{
  if(!e.isTrusted || !navigator.maxTouchPoints)return;
  show('watch','Observing');
  addEventListener('pagehide',()=>console.warn('12:00 warning: unused read'),{once:true});
};
show('storage',localStorage.getItem('draft')??'empty');
show('viewport',innerWidth+'x'+innerHeight+' '+(matchMedia('(prefers-color-scheme:dark)').matches?'dark':'light')
  +' '+(navigator.maxTouchPoints?'phone':'desktop'));
input.addEventListener('input',event=>{if(event.isTrusted) {
  show('echo',input.value);localStorage.setItem('draft',input.value);
}});
input.addEventListener('keydown',event=>{if(event.isTrusted)show('last',event.key)});
document.getElementById('error').onclick=()=>{
  console.error('fixture error');
  const done=document.createElement('span');done.id='reported';done.textContent='Reported';
  document.body.append(done);
  throw Error('fixture exception');
};
</script></body></html>`;
if(world)pages=worldPages();
else if(!choices)pages=new Map([['/w/pi',html],['/w/pi/next',html]]);
const issued=new Map(), seen=new Map(), used=new Set();
const server=createServer((req,res)=>{
  const session=issued.get(req.headers.cookie);
  // WebKit transmits the unreserved tilde literally after Playwright
  // checks the exact encoded route. Keep reserved escapes byte-for-byte.
  const path=world ? req.url.replaceAll('~','%7E') : req.url;
  if(!session || !pages.has(path)) {
    res.writeHead(403).end('Signed out');
    return;
  }
  seen.set(session,(seen.get(session)??0)+1);
  // Both fixture pages declare a blank inline icon so Firefox never
  // requests a default favicon. No network images are allowed.
  const connect=world?"; img-src data:; connect-src "+origin.replace('http:','ws:')+"/frames":"";
  const wasm=choices?" 'wasm-unsafe-eval'":"";
  res.writeHead(200,{'content-type':'text/html;charset=utf-8','cache-control':'no-store',
    'content-security-policy':"default-src 'none'; script-src 'unsafe-inline'"+wasm+"; style-src 'unsafe-inline'; base-uri 'none'"+connect}).end(pages.get(path));
});
const tmp=await mkdtemp(join(tmpdir(),'vroom-browser-'));
const opened=new Map(),times=[],closeSteps=[];
let origin,browser,worker,shots=0,denied=0,disposed=0,probes=false;
async function execute(q) {
  const {page:key,action,target,value,viewport:v,sequence:n}=q;
  assert.match(key,/^[a-f0-9-]{36}$/);
  if(action==='start') {
    assert.equal(n,1);
    assert.ok(!used.has(key));
    used.add(key);
    const ctx=await browser.newContext({viewport:{width:v.width,height:v.height},
      // Firefox supports touch and the phone viewport without the
      // mobile Safari/Chrome layout emulation flag.
      hasTouch:v.phone,isMobile:v.phone&&engine!=='firefox',colorScheme:v.dark?'dark':'light',serviceWorkers:'block'});
    const id=randomUUID(), cookie='session='+id, events=[];
    opened.set(key,{ctx,cookie,events,n:0});
    assert.equal((await ctx.cookies()).length,0);
    await ctx.route('**/*',route=>{
      const request=route.request();
      if(request.method()!=='GET'||![...pages.keys()].some(path=>origin+path===request.url())){
        denied++;
        return route.abort();
      }
      return route.continue();
    });
    const page=await ctx.newPage();
    const cdp=world?undefined:await ctx.newCDPSession(page);
    if(cdp)await cdp.send('Emulation.setFocusEmulationEnabled',{enabled:true});
    const bars=await page.evaluate(()=>({width:outerWidth-innerWidth,height:outerHeight-innerHeight}));
    Object.assign(opened.get(key),{page,cdp,bars,touch:v.phone});
    page.setDefaultTimeout(8000);
    issued.set(cookie,key);
    await ctx.addCookies([{name:'session',value:id,url:origin,httpOnly:true,sameSite:'Strict'}]);
    page.on('console',m=>{if(['error','warning','log'].includes(m.type()))events.push({kind:m.type(),text:m.text()})});
    page.on('pageerror',e=>events.push({kind:'exception',text:e.name+': '+e.message}));
  }
  const state=opened.get(key);
  assert.ok(state);
  const {ctx,page,cookie,events,cdp,bars}=state;
  // The V bridge rejects exactly three attempts after revocation
  // (frames, attributes, probe) before dispatching the close.
  // Check these counts after V exits so an earlier failure can report
  // its cause while the browser and loopback service still close.
  if(world&&action==='close')closeSteps.push(n-state.n);
  else assert.equal(n,++state.n);
  let text='';
  switch(action) {
    case 'start': break;
    case 'record_frames':
      assert.ok(world);await recordFrames(state,origin);break;
    case 'sent_frames':
      assert.ok(world);
      text=JSON.stringify(state.sent??[]);break;
    case 'record_attribute': case 'attribute_values':
      assert.ok(world);
      text=await dataObservation(state,action,target);break;
    case 'probe':
      assert.ok(world&&pages.has(target));
      assert.equal((await page.goto(origin+target)).status(),200);break;
    case 'open': assert.equal((await page.goto(origin+target)).status(),200);break;
    case 'ready': await page.locator(target).waitFor({state:'visible'});break;
    case 'text': text=await page.evaluate(q=>document.querySelector(q)?.textContent??'',target);break;
    case 'mouse_wheel': {
      const {x,y,dx,dy}=JSON.parse(value);
      await cdp.send('Input.dispatchMouseEvent',{type:'mouseWheel',x,y,deltaX:dx,deltaY:dy});
      break;
    }
    case 'insert_text': await page.keyboard.insertText(value);break;
    case 'key_down':case 'key_up':{
      const {key,code,virtual,modifiers,commands}=JSON.parse(value);
      await cdp.send('Input.dispatchKeyEvent',{type:action==='key_down'?'keyDown':'keyUp',
        key,code,windowsVirtualKeyCode:virtual,modifiers,commands});
      break;
    }
    case 'element': text=await page.evaluate(q=>{
      const el=document.querySelector(q);
      return JSON.stringify({found:!!el,visible:!!el?.checkVisibility({opacityProperty:true,visibilityProperty:true}),
        focused:!!el && document.activeElement===el,disabled:!!el?.disabled,
        text:el?.textContent??'',value:el?.value??''});
    },target);break;
    case 'accessibility':{
      const {nodes}=await cdp.send('Accessibility.getFullAXTree');
      text=JSON.stringify(nodes.filter(n=>!n.ignored).map(n=>({
        role:String(n.role?.value??''),name:String(n.name?.value??''),value:String(n.value?.value??''),
        focused:!!n.properties?.some(p=>p.name==='focused' && p.value?.value===true)
      })));
      break;
    }
    case 'box': text=await page.locator(target).evaluate(el=>{
      const {x,y,width,height}=el.getBoundingClientRect();
      return JSON.stringify({x,y,width,height});
    });break;
    case 'settled': text=await page.evaluate(q=>{
      const el=document.querySelector(q);
      if(!el)return JSON.stringify({found:false,animations:0,opaque:false,hit:false});
      const r=el.getBoundingClientRect();
      const hit=document.elementFromPoint(r.left+r.width/2,r.top+r.height/2);
      return JSON.stringify({found:true,animations:el.getAnimations({subtree:true}).length,
        opaque:getComputedStyle(el).opacity==='1',hit:!!hit && el.contains(hit)});
    },target);break;
    case 'history': {
      const {currentIndex,entries}=await cdp.send('Page.getNavigationHistory');
      const paths=entries.map(({url})=>{
        if(url==='about:blank')return url;
        const u=new URL(url);
        assert.ok(u.origin===origin && url===origin+u.pathname);
        return u.pathname;
      });
      text=JSON.stringify({index:currentIndex,paths});
      break;
    }
    case 'leave': {
      if(page.url()==='about:blank')break;
      // Chromium can drop final console events when the document detaches.
      // Carry the synthetic pagehide warnings across just this navigation.
      const slot=randomUUID();
      await Promise.all([page.waitForURL('about:blank',{waitUntil:'domcontentloaded'}),page.evaluate(slot=>{
        const tail=[];
        console.warn=(...args)=>{
          if(tail.length<65) tail.push(args.map(String).join(' ').slice(0,1025));
          sessionStorage.setItem(slot,JSON.stringify(tail));
        };
        // Renderer-initiated blank documents inherit this tab's origin.
        location.assign('about:blank');
      },slot)]);
      for(const other of opened.values()){
        if(other.page!==page) assert.equal(await other.page.evaluate(s=>sessionStorage.getItem(s),slot),null);
      }
      const tail=await page.evaluate(slot=>{
        const data=sessionStorage.getItem(slot);
        sessionStorage.removeItem(slot);
        return JSON.parse(data??'[]');
      },slot);
      assert.equal(await page.evaluate(s=>sessionStorage.getItem(s),slot),null);
      assert.ok(Array.isArray(tail) && tail.length<=64 && tail.every(s=>typeof s==='string' && s.length<=1024));
      for(const message of tail)events.push({kind:'warning',text:message});
      break;
    }
    case 'color_scheme': await page.emulateMedia({colorScheme:v.dark?'dark':'light'});break;
    case 'size': {
      const {windowId}=await cdp.send('Browser.getWindowForTarget');
      await cdp.send('Browser.setWindowBounds',{windowId,bounds:{width:v.width+bars.width,height:v.height+bars.height}});
      await cdp.send('Emulation.setDeviceMetricsOverride',{width:v.width,height:v.height,deviceScaleFactor:1,mobile:v.phone});
      if(state.touch!==v.phone){
        await cdp.send('Emulation.setTouchEmulationEnabled',{enabled:v.phone});
        state.touch=v.phone;
      }
      break;
    }
    case 'mouse_hover':case 'mouse_down':case 'mouse_move':case 'mouse_up':{
      const {x,y}=JSON.parse(value);
      const type={mouse_hover:'mouseMoved',mouse_down:'mousePressed',mouse_move:'mouseMoved',mouse_up:'mouseReleased'}[action];
      const flags=action==='mouse_hover'?{}:{button:'left',buttons:action==='mouse_up'?0:1,
        clickCount:action==='mouse_move'?0:1};
      await cdp.send('Input.dispatchMouseEvent',{type,x,y,...flags});
      break;
    }
    case 'touch_start':case 'touch_move':case 'touch_end':{
      const type={touch_start:'touchStart',touch_move:'touchMove',touch_end:'touchEnd'}[action];
      const touchPoints=action==='touch_end'?[]:[JSON.parse(value)];
      await cdp.send('Input.dispatchTouchEvent',{type,touchPoints});
      break;
    }
    case 'click':
      if(world&&state.touch)await page.locator(target).tap();
      else await page.locator(target).click();
      break;
    case 'type': await page.locator(target).click();await page.keyboard.insertText(value);break;
    case 'enter': await page.keyboard.press('Enter');break;
    case 'escape': await page.keyboard.press('Escape');break;
    case 'back': assert.ok(await page.goBack({waitUntil:'domcontentloaded'}));break;
    case 'forward': assert.ok(await page.goForward({waitUntil:'domcontentloaded'}));break;
    case 'reload': await page.reload({waitUntil:'domcontentloaded'});break;
    case 'screenshot': {
      // A DevTools device override can differ from Playwright's cached
      // launch viewport. Capture the current window as Pi does.
      const shot=await cdp.send('Page.captureScreenshot',{format:'png'});
      const data=Buffer.from(shot.data,'base64');
      const name=probes?'browser-test-'+process.pid+'.png':choices?key+'-'+n+'.png':'capture-'+shots+'.png';
      await writeFile(join(tmp,name),data,{flag:'wx',mode:0o600});
      assert.equal(data.readUInt32BE(16),v.width);
      assert.equal(data.readUInt32BE(20),v.height);
      shots++;
      break;
    }
    case 'close':
      await ctx.close();
      assert.ok(page.isClosed()&&!browser.contexts().includes(ctx));
      issued.delete(cookie);
      opened.delete(key);
      disposed++;
      break;
    default: throw Error('Unknown browser action');
  }
  return {text,events:events.splice(0)};
}
// The pinned suite supplies assertions and read-only observations. Use
// the same isolated contexts and V dispatch path as the ordinary run.
export async function runBrowserSessions(file, replay) {
  probes=!!replay;
  if(probes) {
    const probe=html.replace('<body>','<body data-probe>')
      .replace('id=path','data-probe-path id=path').replace('id=input','data-probe-input id=input')
      .replace('id=echo','data-probe-echo id=echo').replace('id=next','data-probe-push id=next')
      .replace('id=error','data-probe-error id=error').replace('fixture error','probe: an error');
    pages=new Map([['/w/pi',probe],['/w/pi/next',probe],['/','<!doctype html><input id=field>']]);
  }
  try {
    server.listen(0,'127.0.0.1');
    await once(server,'listening');
    origin='http://127.0.0.1:'+server.address().port;
    const blocked=await fetch(origin+'/w/pi');
    assert.equal(blocked.status,403);
    await blocked.text();
    browser=await launcher.launch(engine==='chromium'?{executablePath:process.env.CHROMIUM_PATH}:{});
    worker=spawn(file,probes?['--probes']:choices?['--choices',tmp]:world?['--world']:['--visual',tmp],{stdio:['pipe','pipe','inherit'],timeout:choices?180000:90000});
    const done=once(worker,'exit');
    const lines=createInterface({input:worker.stdout,crlfDelay:Infinity});
    if(probes) {
      const stream=lines[Symbol.asyncIterator]();
      // The protocol is a serial request stream. Promise.all can keep
      // multiple contexts live without interleaving their replies.
      const active=new Map();
      const exchange=async request=>{
        let starting;
        worker.stdin.write(JSON.stringify(request)+'\n');
        for(;;){
          const {value,done}=await stream.next();
          assert.ok(!done,'V probe driver stopped before acknowledging '+request.op);
          const q=JSON.parse(value);
          if(q.complete){
            if(request.op==='start'){
              assert.ok(starting && q.handle>0 && !active.has(q.handle));
              active.set(q.handle,starting);
            }else{
              assert.equal(q.handle,request.handle);
              if(request.op==='close')assert.ok(active.delete(q.handle));
            }
            return q;
          }
          if(request.op==='start'){
            assert.equal(q.action,'start');
            starting=q.page;
          }else assert.equal(q.page,active.get(request.handle));
          const result=await execute(q);
          worker.stdin.write(JSON.stringify({page:q.page,sequence:q.sequence,ok:true,...result})+'\n');
        }
      };
      let pending=Promise.resolve();
      const command=request=>{
        const result=pending.then(()=>exchange(request));
        pending=result.then(()=>{},()=>{});
        return result;
      };
      const context=handle=>{
        const state=opened.get(active.get(handle));
        assert.ok(state);
        return {page:state.page,cdp:state.cdp};
      };
      const errors=[];
      server.on('clientError',(_err,socket)=>{errors.push('Client request failed');socket.destroy()});
      await replay({origin,tmp,command,context,errors});
      assert.equal(active.size,0);
      assert.deepEqual(errors,[]);
      worker.stdin.write('{"op":"end"}\n');
      assert.deepEqual(await done,[0,null]);
      assert.deepEqual([shots,used.size,seen.size,disposed],[1,12,8,12]);
      assert.equal(browser.contexts().length+issued.size+opened.size+denied,0);
      console.log('Vroom browser probes passed, 12 contexts disposed, 1 screenshot, 0 external requests');
      return;
    }
    for await(const line of lines) {
      const q=JSON.parse(line);
      if(choices&&!build){
        pages=choicePages(q);
        assert.equal(pages.size,6);
        assert.equal((await fetch(origin+'/w/choice/0')).status,403);
        build={compile_us:Number(q.compile_us),cache_us:Number(q.cache_us),bytes:Buffer.from(q.wasm,'base64').length};
        continue;
      }
      const start=performance.now();
      const result=await execute(q);
      times.push([q.action,Math.round(1000*(performance.now()-start))]);
      worker.stdin.write(JSON.stringify({page:q.page,sequence:q.sequence,ok:true,...result})+'\n');
    }
    assert.deepEqual(await done,[0,null]);
    if(world){
      assert.deepEqual(closeSteps,[4,4,4,4]);
      assert.deepEqual([...seen.values()],[2,2,2,2]);
    }
    const contexts=world?4:choices?2:3;
    assert.equal(shots,world?0:choices?2:4);
    assert.equal(used.size,contexts);
    assert.equal(seen.size,contexts);
    assert.equal(disposed,contexts);
    assert.equal(browser.contexts().length,0);
    assert.equal(issued.size+opened.size+denied,0);
    console.log(world?'Vroom page worlds passed, editor and guest with mouse and touch, 8 navigations, 36 frames, 28 holds, 12 attribute sets, 4 revocations, 0 external requests':
      choices?'Vroom web facet passed, 25 desktop and 25 touch steps, 2 reloads, 0 external requests':
      'Vroom signed-in browser checks passed, 3 contexts disposed, 4 screenshots, 0 external requests');
    console.log(JSON.stringify({[engine]:browser.version(),build,actions_us:times}));
  } finally {
    if(worker && worker.exitCode===null)worker.kill();
    await browser?.close();
    server.closeAllConnections();
    server.close();
    await rm(tmp,{recursive:true,force:true});
  }
}

if(resolve(process.argv[1])===fileURLToPath(import.meta.url)) {
  await runBrowserSessions(resolve(process.argv[2]??'bin/browser-sessions'));
}
