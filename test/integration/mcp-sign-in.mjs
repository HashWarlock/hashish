// Test-only HTTP bridge to an isolated V process. V owns the page,
// permissions, callback validation, MCP connection and Chord settlement.
// Never include a callback target, form ticket or child output in errors.
import {strict as assert} from 'node:assert';
import {spawn} from 'node:child_process';
import {randomBytes} from 'node:crypto';
import {once} from 'node:events';
import {mkdirSync,mkdtempSync,readFileSync,readdirSync,realpathSync,rmSync} from 'node:fs';
import {createServer} from 'node:http';
import {tmpdir} from 'node:os';
import {join,resolve} from 'node:path';
import {createInterface} from 'node:readline';
import {chromium} from 'playwright';
import {isolatedKeyring} from './keyring.mjs';

const route='/request',callback='/x/pi.auth/callback';
const sensitive=/code_challenge|code_verifier|access-\d|refresh-\d|code-\d|[?&]state=|private .*failure/;
const form='application/x-www-form-urlencoded';

async function exercise(root,env,browser,provider,scenario,width){
  const start=performance.now();
  const home=join(root,scenario);
  mkdirSync(home,{mode:0o700});
  const fixture=resolve(process.env.HASHISH_MCP_FIXTURE);
  const secret=randomBytes(24).toString('hex');
  const session='fixture='+secret;
  const app=createServer();
  app.listen(0,'127.0.0.1');
  await once(app,'listening');
  const origin='http://127.0.0.1:'+app.address().port;
  const child=spawn(fixture,['--oauth',randomBytes(32).toString('hex'),new URL(provider.url).port,'form',
    String(app.address().port)],{cwd:home,timeout:60000,env:{...env,LD_LIBRARY_PATH:process.env.LD_LIBRARY_PATH??''}});
  const finished=once(child,'close');
  const lines=createInterface({input:child.stdout,crlfDelay:Infinity})[Symbol.asyncIterator]();
  let diagnostic=false,transportFailed=false,received=0,seen='',queue=Promise.resolve();
  child.stderr.on('data',()=>{diagnostic=true});
  async function read(){
    const line=await lines.next();
    assert.ok(!line.done,'V fixture stopped during '+scenario);
    return line.value;
  }
  const send=event=>{
    const answer=queue.then(()=>{
      child.stdin.write(JSON.stringify(event)+'\n');
      return read();
    });
    queue=answer.then(()=>{},()=>{});
    return answer;
  };
  const control=async op=>assert.ok(await send({op})==='ok',op);
  const counts=async()=>JSON.parse(await send({op:'counts'}));
  app.on('request',async(req,res)=>{
    try{
      if(req.headers.host!==app.address().address+':'+app.address().port)throw Error('host');
      const url=new URL(req.url,origin);
      if(url.pathname===callback){
        assert.ok(!req.headers.cookie && !req.headers.referer);
        const event={op:'callback',method:req.method,body:url.search.slice(1)};
        const result=await send(event);
        if(result!=='received')throw Error('callback');
        received++;
        assert.ok(await send(event)==='invalid','callback replay');
        res.writeHead(303,{Location:route,'Cache-Control':'no-store','Referrer-Policy':'no-referrer'}).end();
        return;
      }
      if(req.url!==route){res.writeHead(404).end();return}
      let body='';
      for await(const data of req)body+=data;
      if(req.method==='POST'){
        seen=body;
        assert.ok(req.headers.origin===origin,'origin');
      }
      const page=JSON.parse(await send({op:req.headers.cookie===session?'page':'anonymous',method:req.method,
        origin:req.headers.origin??'',media:req.headers['content-type']??'',body}));
      assert.ok(!sensitive.test(page.body) && !page.body.includes(secret));
      assert.ok(page.headers['Cache-Control'].includes('no-store') && page.headers['Referrer-Policy']===(page.status===200?'same-origin':'no-referrer'));
      assert.ok(page.headers['Content-Security-Policy'].includes("frame-ancestors 'none'"));
      if(page.status===303){
        const target=new URL(page.headers.Location);
        assert.ok(target.origin===new URL(provider.url).origin && target.pathname==='/authorize');
        assert.ok(target.searchParams.get('redirect_uri')===origin+callback && !page.body);
      }
      res.writeHead(page.status,page.headers).end(page.body);
    }catch{transportFailed=true;res.writeHead(500).end()}
  });
  const context=await browser.newContext({viewport:{width,height:760},hasTouch:width<500});
  try{
    assert.ok(await read()==='Ready','V form setup failed');
    const page=await context.newPage();
    page.setDefaultTimeout(20000);
    const button=name=>page.getByRole('button',{name,exact:true});
    const click=async name=>{
      await Promise.all([page.waitForEvent('load'),width<500?button(name).tap():button(name).click()]);
      assert.ok(!transportFailed && page.url()===origin+route,'private route failed at '+scenario);
    };
    const view=async()=>{
      const response=await page.goto(origin+route);
      assert.ok(response.status()===200 && !transportFailed,'form unavailable');
      assert.ok(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth));
    };
    const check=async title=>assert.ok(await page.getByRole('heading',{name:title,exact:true}).count()===1,
      scenario+' expected '+title);
    assert.equal((await page.goto(origin+route)).status(),403);
    await context.addCookies([{name:'fixture',value:secret,domain:'127.0.0.1',path:route,httpOnly:true,sameSite:'Lax'}]);
    if(scenario==='revoked')await control('revoke');
    if(scenario==='source')await control('source');
    if(scenario==='connected')await control('connected');
    await view();
    const before=provider.exchanges();
    if(scenario==='revoked'){
      await check('Request unavailable');
      assert.deepEqual(await counts(),[0,0,0,0]);
      assert.equal(await page.getByRole('button').count(),0);
    }else if(scenario==='source'){
      assert.equal(await page.getByRole('button').count(),1);
      await click('Decline');
      await check('Request declined');
      assert.deepEqual((await counts()).slice(0,3),[0,1,1]);
    }else if(scenario==='connected'){
      await click('Done');
      await check('Request answered');
      assert.deepEqual((await counts()).slice(0,3),[0,1,1]);
    }else if(scenario==='stale'){
      const ticket=await page.locator('input').inputValue();
      const post=async (data,from=origin)=>JSON.parse(await send({op:'page',method:'POST',origin:from,media:form,body:data}));
      const body='ticket='+ticket+'&action=start';
      assert.equal((await post(body,'https://other.example.org')).status,403);
      assert.equal((await post(body+'&action=decline')).status,403);
      assert.equal((await post('ticket='+ticket+'&action=done')).status,403);
      await control('change');
      assert.equal((await post(body)).status,403);
      assert.equal((await post(body)).status,403);
      await view();
      await control('pending');await view();
      assert.equal(await page.getByRole('button').count(),0);
      await control('ready');await view();
      await click('Decline');
      await check('Request declined');
      assert.equal((await post(seen)).status,403);
      assert.deepEqual((await counts()).slice(0,3),[0,1,1]);
    }else{
      await check('Sign in to web');
      if(process.env.HASHISH_MCP_SCREENSHOT_DIR && ['desktop','phone'].includes(scenario)){
        await page.screenshot({path:join(process.env.HASHISH_MCP_SCREENSHOT_DIR,scenario+'.png')});
      }
      if(!['desktop','phone'].includes(scenario))await control(scenario);
      await click('Sign in');
      assert.equal(received,1,'callback count at '+scenario+' after '+provider.registrations()+' registrations');
      assert.equal(provider.exchanges(),before+1);
      if(scenario==='connection'){
        assert.deepEqual((await counts()).slice(0,3),[1,0,0]);
        await click('Reconnect');
        await control('advance');
        assert.deepEqual((await counts()).slice(0,3),[2,0,0]);
        await click('Done');
      }else if(scenario==='reply'){
        assert.equal(await page.getByRole('alert').count(),1);
        await control('advance');
        assert.deepEqual((await counts()).slice(0,3),[1,1,0]);
        await click('Done');
      }else if(scenario==='delayed'){
        await control('refresh');await control('connected');await control('advance');
        await view();
        assert.equal(await page.getByRole('button').count(),0);
        assert.deepEqual((await counts()).slice(0,3),[1,0,0]);
        await control('resume');await control('advance');await view();
      }
      await check('Request answered');
      await control('advance');await view();
      const expected=[scenario==='connection'?2:1,scenario==='reply'?2:1,1];
      assert.deepEqual((await counts()).slice(0,3),expected);
      const replay=JSON.parse(await send({op:'page',method:'POST',origin,media:form,body:seen}));
      assert.equal(replay.status,403);
      assert.deepEqual((await counts()).slice(0,3),expected);
    }
    if(!received)assert.equal(provider.exchanges(),before);
    const product=join(home,'.hashstack');
    for(const entry of readdirSync(product,{withFileTypes:true})){
      if(entry.isFile())assert.ok(!sensitive.test(readFileSync(join(product,entry.name),'latin1')),'private value in product');
    }
    child.stdin.end();
    assert.deepEqual(await finished,[0,null]);
    assert.ok(!diagnostic && !transportFailed);
    console.log('PASS form',scenario,width,received,Math.round(performance.now()-start),'ms');
  } finally {
    child.stdin.end();await context.close();app.closeAllConnections();app.close();await finished;
  }
}

export async function browserSignIn(t,oauthMcp){
  if(process.platform!=='linux')return t.skip('Isolated Secret Service test requires Linux');
  const root=realpathSync(mkdtempSync(join(tmpdir(),'vroom-form-')));
  const env=await isolatedKeyring(t,root);
  t.after(()=>rmSync(root,{recursive:true,force:true,maxRetries:5}));
  const browser=await chromium.launch({executablePath:process.env.CHROMIUM_PATH});
  const provider=await oauthMcp();
  try{
    for(const scenario of ['desktop','phone','delayed','connection','reply','source','connected','revoked','stale']){
      await exercise(root,env,browser,provider,scenario,['phone','reply','source'].includes(scenario)?360:1120);
    }
    assert.equal(provider.registrations(),5);
    assert.equal(provider.exchanges(),5);
  } finally {
    await provider.close();await browser.close();
  }
}
