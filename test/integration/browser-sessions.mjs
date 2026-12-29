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
import {mkdtemp,rm} from 'node:fs/promises';
import {chromium} from 'playwright';

const html=`<!doctype html><html><head><meta name=viewport content="width=device-width,initial-scale=1"></head>
<body><h1 id=identity>Signed in</h1><div id=viewport></div><div id=path></div>
<input id=input><span id=echo></span><span id=last></span><span id=storage></span>
<a id=next href=/w/pi/next>Next</a> <button id=error>Report error</button>
<script>
const show=(id,value)=>document.getElementById(id).textContent=value;
show('path',location.pathname);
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
const issued=new Map(), seen=new Map(), used=new Set();
const server=createServer((req,res)=>{
  const session=issued.get(req.headers.cookie);
  if(!session || !['/w/pi','/w/pi/next'].includes(req.url)) {
    res.writeHead(403).end('Signed out');
    return;
  }
  seen.set(session,(seen.get(session)??0)+1);
  res.writeHead(200,{'content-type':'text/html;charset=utf-8','cache-control':'no-store',
    'content-security-policy':"default-src 'none'; script-src 'unsafe-inline'; base-uri 'none'"}).end(html);
});
const tmp=await mkdtemp(join(tmpdir(),'vroom-browser-'));
const opened=new Map(),times=[];
let origin,browser,worker,shots=0,denied=0,disposed=0;
async function execute(q) {
  const {page:key,action,target,value,viewport:v,sequence:n}=q;
  assert.match(key,/^[a-f0-9-]{36}$/);
  if(action==='start') {
    assert.equal(n,1);
    assert.ok(!used.has(key));
    used.add(key);
    const ctx=await browser.newContext({viewport:{width:v.width,height:v.height},
      hasTouch:v.phone,isMobile:v.phone,colorScheme:v.dark?'dark':'light',serviceWorkers:'block'});
    const id=randomUUID(), cookie='session='+id, events=[];
    opened.set(key,{ctx,cookie,events,n:0});
    assert.equal((await ctx.cookies()).length,0);
    await ctx.route('**/*',route=>{
      const request=route.request();
      if(request.method()!=='GET'||![origin+'/w/pi',origin+'/w/pi/next'].includes(request.url())){
        denied++;
        return route.abort();
      }
      return route.continue();
    });
    const page=await ctx.newPage();
    opened.get(key).page=page;
    page.setDefaultTimeout(8000);
    issued.set(cookie,key);
    await ctx.addCookies([{name:'session',value:id,url:origin,httpOnly:true,sameSite:'Strict'}]);
    page.on('console',m=>{if(['error','warning'].includes(m.type()))events.push({kind:m.type(),text:m.text()})});
    page.on('pageerror',e=>events.push({kind:'exception',text:e.name+': '+e.message}));
  }
  const state=opened.get(key);
  assert.ok(state);
  const {ctx,page,cookie,events}=state;
  assert.equal(n,++state.n);
  let text='';
  switch(action) {
    case 'start': break;
    case 'open': assert.equal((await page.goto(origin+target)).status(),200);break;
    case 'ready': await page.locator(target).waitFor({state:'visible'});break;
    case 'text': text=await page.locator(target).textContent();break;
    case 'click': await page.locator(target).click();break;
    case 'type': await page.locator(target).click();await page.keyboard.insertText(value);break;
    case 'enter': await page.keyboard.press('Enter');break;
    case 'escape': await page.keyboard.press('Escape');break;
    case 'back': assert.ok(await page.goBack({waitUntil:'domcontentloaded'}));break;
    case 'forward': assert.ok(await page.goForward({waitUntil:'domcontentloaded'}));break;
    case 'reload': await page.reload({waitUntil:'domcontentloaded'});break;
    case 'screenshot': {
      const data=await page.screenshot({path:join(tmp,key+'.png'),animations:'disabled'});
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
try {
  server.listen(0,'127.0.0.1');
  await once(server,'listening');
  origin='http://127.0.0.1:'+server.address().port;
  const blocked=await fetch(origin+'/w/pi');
  assert.equal(blocked.status,403);
  await blocked.text();
  browser=await chromium.launch({executablePath:process.env.CHROMIUM_PATH});
  const file=resolve(process.argv[2]??'bin/browser-sessions');
  worker=spawn(file,[],{stdio:['pipe','pipe','inherit'],timeout:90000});
  const done=once(worker,'exit');
  const lines=createInterface({input:worker.stdout,crlfDelay:Infinity});
  for await(const line of lines) {
    const q=JSON.parse(line);
    const start=performance.now();
    const result=await execute(q);
    times.push([q.action,Math.round(1000*(performance.now()-start))]);
    worker.stdin.write(JSON.stringify({page:q.page,sequence:q.sequence,ok:true,...result})+'\n');
  }
  assert.deepEqual(await done,[0,null]);
  assert.equal(shots,2);
  assert.equal(used.size,3);
  assert.equal(seen.size,3);
  assert.equal(disposed,3);
  assert.equal(browser.contexts().length,0);
  assert.equal(issued.size+opened.size+denied,0);
  console.log('Vroom signed-in browser checks passed, 3 contexts disposed, 2 screenshot sizes, 0 external requests');
  console.log(JSON.stringify({chromium:browser.version(),actions_us:times}));
} finally {
  if(worker && worker.exitCode===null)worker.kill();
  await browser?.close();
  server.closeAllConnections();
  server.close();
  await rm(tmp,{recursive:true,force:true});
}
