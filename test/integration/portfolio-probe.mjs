// Run from the repository root with bin/hashish, Playwright and Chromium.
// Both products use a disposable TLS issuer and a private Secret Service.
import assert from 'node:assert/strict';
import { execFile, execFileSync, spawn } from 'node:child_process';
import { once } from 'node:events';
import { randomUUID } from 'node:crypto';
import { basename, join, resolve } from 'node:path';
import { closeSync, cpSync, mkdtempSync, openSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { createServer } from 'node:https';
import { createInterface } from 'node:readline';
import { tmpdir } from 'node:os';
import { promisify } from 'node:util';
import test from 'node:test';
import { isolatedKeyring } from './keyring.mjs';
import { editSharedMap, reopenSharedMap } from './map-conflicts.mjs';

const cli = resolve('bin/hashish'), run = promisify(execFile);
const read = file => JSON.parse(readFileSync(file,'utf8'));
const products = ['dispatch','returns'];
const title = id => id + ' readiness';
const message = id => 'Confirm local readiness for ' + id + ' before Friday.';

async function signInFixture(t,home) {
  const cert = join(home,'cert.pem'), key = join(home,'key.pem');
  execFileSync('openssl',['req','-x509','-newkey','rsa:2048','-nodes','-days','1',
    '-subj','/CN=127.0.0.1','-addext','subjectAltName=IP:127.0.0.1','-out',cert,'-keyout',key],
    {stdio:'ignore'});
  let issuer;
  const provider = createServer({cert:readFileSync(cert),key:readFileSync(key)}, async (req,res) => {
    const send = (body,status = 200) => {
      res.writeHead(status,{'content-type':'application/json'});
      res.end(JSON.stringify(body));
    };
    if (req.method === 'GET' && req.url === '/user' && req.headers.authorization === 'Bearer fixture-token') {
      return send({sub:'fixture-subject',iss:issuer});
    }
    if (req.headers.authorization) return send({},401);
    if (req.method === 'GET' && req.url === '/.well-known/openid-configuration') {
      return send({issuer,device_authorization_endpoint:issuer + '/device',
        token_endpoint:issuer + '/token',userinfo_endpoint:issuer + '/user'});
    }
    let body = '';
    for await (const part of req) body += part;
    const fields = new URLSearchParams(body);
    if (req.method !== 'POST' || fields.get('client_id') !== 'test+client') return send({},400);
    if (req.url === '/device' && fields.get('scope') === 'openid') {
      return send({verification_uri:issuer + '/verify',user_code:'EXAMPLE',device_code:'fixture-device+1',
        expires_in:60,interval:1});
    }
    if (req.url === '/token' && fields.get('device_code') === 'fixture-device+1' &&
        fields.get('grant_type') === 'urn:ietf:params:oauth:grant-type:device_code') {
      return send({token_type:'Bearer',access_token:'fixture-token',expires_in:240});
    }
    return send({},400);
  });
  t.after(() => provider.close());
  provider.listen(0,'127.0.0.1');
  await once(provider,'listening');
  issuer = 'https://127.0.0.1:' + provider.address().port;
  return {...await isolatedKeyring(t,home),CURL_CA_BUNDLE:cert,HASHSTACK_ISSUER:issuer,
    HASHSTACK_CLIENT_ID:'test+client',HASHSTACK_AGENT:'mapper'};
}

async function mapSession(env,root,check) {
  const child = spawn(cli,['vroom','--root',root],{env,timeout:70000,stdio:['ignore','pipe','ignore']});
  const finished = once(child,'close');
  try {
    const {value} = await createInterface({input:child.stdout})[Symbol.asyncIterator]().next();
    assert.match(value,/^http:\/\/127\.0\.0\.1:\d+\/#[a-f0-9]{64}$/);
    const url = new URL(value);
    async function post(tool,product,args = {},expected = 200) {
      const response = await fetch(url.origin + '/api',{method:'POST',signal:AbortSignal.timeout(10000),
        headers:{'content-type':'application/json',origin:url.origin,'x-hashish-map':url.hash.slice(1)},
        body:JSON.stringify({tool,product,args})});
      const text = await response.text();
      assert.ok(!text.includes(url.hash.slice(1)) && !/fixture-token|fixture-subject|fixture-device/.test(text));
      assert.equal(response.status,expected);
      return JSON.parse(text);
    }
    return await check(url,post,child.pid);
  } finally {
    child.kill();
    await finished;
  }
}

async function inspectDownload(home,id,bytes) {
  const file = id + '.jsonl';
  const inspect = () => run(cli,['vroom','inspect-export',file,'--root',home],{env:{},timeout:15000});
  const report = {format:'pi.durable.jsonl.v1',complete:true,expected:1,entries:1,
    userMessages:1,assistantMessages:0,completeBytes:bytes.length,trailingBytes:0};
  assert.deepEqual(JSON.parse((await inspect()).stdout),report);

  // A torn final commit yields a prefix report. An edited complete message must fail integrity.
  const prefix = bytes.indexOf(10)+1;
  writeFileSync(join(home,file),bytes.subarray(0,-5));
  await assert.rejects(inspect(),error => {
    assert.equal(error.code,2);
    assert.deepEqual(JSON.parse(error.stdout),{...report,complete:false,entries:0,userMessages:0,
      completeBytes:prefix,trailingBytes:bytes.length-5-prefix});
    return true;
  });
  writeFileSync(join(home,file),bytes.toString().replace('Friday','Sunday'));
  await assert.rejects(inspect(),{code:1,stdout:'',stderr:/Invalid Vroom transcript/});
}

test('signed-in map creates two product Vrooms, exports transcripts, restores context and denies cross-product reads', {
  timeout:140000, skip:process.platform !== 'linux',
},async t => {
  const { chromium } = await import('playwright');
  let stage = 'isolated OAuth fixture';
  const home = mkdtempSync(join(tmpdir(),'hashish-portfolio-'));
  try {
    const env = await signInFixture(t,home);
    const root = id => join(home,id);
    async function command(id,...args) {
      const {stdout,stderr} = await run(cli,[...args,'--root',root(id)],{env,timeout:15000});
      assert.doesNotMatch(stdout + stderr,/fixture-token|fixture-device|fixture-subject/);
      return JSON.parse(stdout);
    }
    const approvals = {};
    for (const id of products) {
      cpSync('examples/dispatch',root(id),{recursive:true,filter:p => basename(p) !== '.hashstack'});
      if (id === 'returns') {
        for (const file of ['product.json','docs/SAD.md']) {
          const path = join(root(id),file);
          writeFileSync(path,readFileSync(path,'utf8').replaceAll('dispatch','returns').replaceAll('Dispatch','Returns'));
        }
      }
    }
    stage = 'CLI sign-in';
    const {user} = await command('dispatch','login');
    assert.match(user,/^sha256:[a-f0-9]{64}$/);
    assert.equal((await command('dispatch','whoami')).user,user);
    for (const id of products) {
      stage = id + ' catalog and policy review';
      const policy = read('examples/harness/dispatch.json');
      policy.productId = id;
      policy.principals[user] = {agents:['mapper'],workflowOnly:false,audit:false};
      writeFileSync(join(root(id),'harness.json'),JSON.stringify(policy));
      assert.equal((await command(id,'sync')).id,id);
      approvals[id] = (await command(id,'review')).approvalDigest;
    }
    env.HASHSTACK_POLICY_SHA256 = approvals.dispatch;
    async function exportBytes(id,roomId) {
      const {stdout,stderr} = await run(cli,['vroom','export',roomId,'3','--root',root(id)],
        {env:{...env,HASHSTACK_POLICY_SHA256:approvals[id]},encoding:'buffer',timeout:15000});
      assert.doesNotMatch(stdout.toString()+stderr,/fixture-token|fixture-device|fixture-subject/);
      return stdout;
    }
    env.HASHISH_MAP_PORTFOLIO = join(home,'portfolio.json');
    writeFileSync(env.HASHISH_MAP_PORTFOLIO,JSON.stringify({products:[
      {root:root('returns'),agent:'mapper',approvalDigest:approvals.returns}]}));
    let savedBoard;
    const rooms = new Map();
    async function authorized(post) {
      const snapshot = (await post('map.view')).products;
      assert.deepEqual(snapshot.map(p => p.id).sort(),products);
      for (const p of snapshot) {
        assert.equal(p.user,user);
        for (const tool of ['vroom.write','vroom.read','vroom.context']) assert.ok(p.permissions.includes(tool));
      }
      return snapshot;
    }
    stage = 'portfolio startup';
    const first = await mapSession(env,root('dispatch'),async (url,post,pid) => {
      stage = 'portfolio authorization';
      const snapshot = await authorized(post);
      stage = 'Chromium startup';
      const browser = await chromium.launch({executablePath:process.env.CHROMIUM_PATH});
      try {
        const page = await browser.newPage({viewport:{width:1600,height:1000},serviceWorkers:'block'});
        page.setDefaultTimeout(8500);
        const button = name => page.getByRole('button',{name,exact:true});
        const errors = [];
        page.on('pageerror',() => errors.push('browser'));
        await page.context().route('**/*',route => {
          if (new URL(route.request().url()).origin === url.origin) return route.continue();
          errors.push('external');
          return route.abort();
        });
        stage = 'open live map';
        await page.goto(url.href);
        // Use page-level keys. Locator.press() and fill() can move focus,
        // masking a broken tab order after the panel or workspace renders.
        async function tabTo(target,limit) {
          await target.waitFor();
          for (let tabs = 0; tabs <= limit; tabs++) {
            if (await target.evaluate(el => el === document.activeElement)) return tabs;
            if (tabs < limit) await page.keyboard.press('Tab');
          }
          assert.fail('Keyboard focus did not reach the expected control');
        }
        for (const id of products) {
          stage = id + ' product selection';
          const product = page.locator('.product-node[data-product="' + id + '"] .node-main');
          const keyboard = id === 'dispatch';
          let newRoomTabs;
          if (keyboard) {
            await tabTo(product,64);
            await page.keyboard.press('Enter');
            stage = id + ' keyboard access to New Vroom within one Tab';
            newRoomTabs = await tabTo(button('New Vroom'),1);
            await page.keyboard.press('Enter');
            stage = id + ' keyboard room creation';
            const field = page.getByLabel('Vroom title');
            await tabTo(field,1);
            await page.keyboard.type(title(id));
            assert.equal(await field.inputValue(),title(id));
            await tabTo(button('Create Vroom'),1);
            await page.keyboard.press('Enter');
          } else {
            stage = id + ' scoped directory from the map shortcut';
            await page.locator('.product-node[data-product="'+id+'"] [data-app-tile="rooms"]').click();
            assert.equal(await page.locator('[aria-label="Vroom product"]').inputValue(),id);
            assert.equal(await page.locator('.new-vroom').count(),1);
            assert.equal(await button('New Vroom').getAttribute('data-product'),id);
            stage = id + ' room creation';
            await button('New Vroom').click();
            await page.getByLabel('Vroom title').fill(title(id));
            await button('Create Vroom').click();
          }
          const workspace = page.locator('.vroom-workspace[data-product="' + id + '"]');
          const roomId = await workspace.getAttribute('data-room');
          assert.match(roomId,/^[a-f0-9-]{36}$/);
          stage = id + ' message';
          if (keyboard) {
            stage = id + ' keyboard access to the new room composer within one Tab';
            const composer = page.locator('main:not([inert]) #vroom-message');
            const composerTabs = await tabTo(composer,1);
            stage = id + ' keyboard message submission';
            await page.keyboard.type(message(id));
            assert.equal(await composer.inputValue(),message(id));
            assert.ok(await composer.evaluate(el => el === document.activeElement));
            await page.keyboard.press('Control+Enter');
            t.diagnostic('Keyboard Tabs to New Vroom ' + newRoomTabs + ', to composer ' + composerTabs);
          } else {
            await page.locator('#vroom-message').fill(message(id));
            await button('Post message').click();
          }
          await page.locator('.room-post .body').filter({hasText:message(id)}).waitFor();
          stage = id + ' product pin';
          const target = snapshot.find(p => p.id === id).nodes.find(n => n.id === 'product:' + id);
          if (keyboard) {
            await page.locator('#vroom-record').selectOption(target.id);
            await button('Pin record').click();
            await page.getByText('Pinned records · 1').waitFor();
          } else {
            stage = 'follow a pin from a second launcher';
            await mapSession(env,root('dispatch'),async (_peer,write,peerPid)=>{
              assert.notEqual(peerPid,pid);
              const follow=button('Follow room');
              const watch=page.waitForResponse(r=>{
                if (r.url()!==url.origin+'/api') return false;
                const body=r.request().postDataJSON();
                return body.tool==='vroom.read' && body.product===id && body.args.id===roomId &&
                  body.args.since===2 && body.args.limit===1;
              });
              await follow.click();
              const first=await watch;
              assert.deepEqual(await first.json(),{id:roomId,product:id,since:2,entries:[]});
              const input=page.locator('#vroom-message');
              await input.fill('Keep this local.');
              await input.evaluate(el=>el.setSelectionRange(2,6,'backward'));
              await write('vroom.write',id,{id:roomId,action:'pin',revision:2,requestId:randomUUID(),
                target:target.id,hash:target.hash});
              await page.getByText('Pinned records · 1').waitFor();
              assert.deepEqual(await input.evaluate(el=>[el.value,el===document.activeElement,
                el.selectionStart,el.selectionEnd,el.selectionDirection]),['Keep this local.',true,2,6,'backward']);
              assert.equal(await follow.getAttribute('aria-pressed'),'true');
              await follow.click();
              assert.equal(await follow.getAttribute('aria-pressed'),'false');
              t.diagnostic('Follow room received a second launcher pin and preserved the local selection');
            });
          }
          stage = id + ' context before restart';
          const context = await post('vroom.context',id,{id:roomId,revision:3});
          assert.equal(context.entries[0].message,message(id));
          assert.ok(context.evidence.some(e => e.hash === target.hash));
          stage = id + ' download at revision 3';
          await button('Browse messages').click();
          await button('Export transcript').click();
          const [download] = await Promise.all([page.waitForEvent('download'),button('Download main.jsonl').click()]);
          assert.equal(download.suggestedFilename(),'main.jsonl');
          const file = join(home,id+'.jsonl');
          await download.saveAs(file);
          await button('Close dialog').click();
          const bytes = readFileSync(file);
          assert.ok(bytes.includes(message(id)));
          assert.ok(!bytes.includes(roomId) && !bytes.includes(user) && !bytes.includes(target.hash));
          stage = id + ' CLI export matches download';
          assert.deepEqual(await exportBytes(id,roomId),bytes);
          if (process.platform === 'linux' && id === 'dispatch') {
            stage = 'export reports a full output device';
            const fd = openSync('/dev/full','w');
            try {
              const child = spawn(cli,['vroom','export',roomId,'3','--root',root(id)],
                {env,stdio:['ignore',fd,'pipe'],timeout:15000});
              let errors = '';
              child.stderr.on('data',chunk=>{ errors += chunk; });
              const [status] = await once(child,'close');
              assert.equal(status,1);
              assert.match(errors,/Cannot write transcript/);
              assert.ok(!errors.includes(message(id)));
            } finally {
              closeSync(fd);
            }
          }
          stage = id + ' offline inspection, torn commit and integrity failure';
          await inspectDownload(home,id,bytes);
          rooms.set(id,{roomId,context,target,bytes});
          await button('Back to map').click();
          await button('Close panel').click();
        }
        stage = 'stale browser moves and connection edits';
        savedBoard = await mapSession(env,root('dispatch'),async (_url,peer,peerPid) => {
          assert.notEqual(peerPid,pid);
          return editSharedMap(page,url,post,peer);
        });
        assert.deepEqual(errors,[]);
        assert.notEqual(rooms.get('dispatch').roomId,rooms.get('returns').roomId);
        return pid;
      } finally { await browser.close(); }
    });
    stage = 'fresh CLI startup';
    await mapSession(env,root('dispatch'),async (_url,post,pid) => {
      assert.notEqual(first,pid);
      const restored = await authorized(post);
      stage = 'both launchers recover the shared layout';
      await mapSession(env,root('dispatch'),async (_other,peer,peerPid) => {
        assert.notEqual(peerPid,pid);
        await reopenSharedMap(post,peer,savedBoard);
      });
      t.diagnostic('Map conflicts checked across two launchers and a restart. Five stale edits refused.');
      for (const id of products) {
        stage = id + ' restored room';
        const {roomId,context,target,bytes} = rooms.get(id);
        const summaries = restored.find(p => p.id === id).vrooms;
        assert.deepEqual(summaries.map(s => s.id),[roomId]);
        const room = await post('vroom.read',id,{id:roomId});
        assert.equal(room.product,id);
        assert.equal(room.title,title(id));
        assert.equal(room.revision,3);
        assert.deepEqual(room.entries.map(e => e.action),['create','message','pin']);
        assert.equal(room.entries[1].message,message(id));
        assert.equal(room.entries[1].actor,'mapper@' + user);
        assert.equal(room.pins[0].hash,target.hash);
        stage = id + ' restored context';
        const packet = await post('vroom.context',id,{id:roomId,revision:3});
        assert.deepEqual(packet,context);
        assert.equal(packet.entries[0].trust,'untrusted');
        const other = products.find(other => other !== id);
        assert.ok(!JSON.stringify(packet).includes(message(other)));
        stage = id + ' cross-product read denial';
        const denied = await post('vroom.read',other,{id:roomId},403);
        assert.ok(!JSON.stringify(denied).includes(message(id)));
        stage = id + ' cross-product and mixed export denial';
        const args = {id:roomId,exportRevision:3};
        for (const [scope,request] of [[other,args],[id,{...args,entries:{limit:1}}],[id,{...args,revision:3}],
          [id,{id:roomId,exportRevision:0}],[id,{id:roomId,exportRevision:4}],[id,{id:roomId,exportRevision:'3'}]]) {
          const refusal = await post('vroom.read',scope,request,403);
          assert.ok(!('jsonl' in refusal) && !JSON.stringify(refusal).includes(message(id)));
        }
        stage = id + ' export after restart, rename and append';
        await post('vroom.write',id,{id:roomId,action:'rename',revision:3,requestId:randomUUID(),title:id+' review'});
        await post('vroom.write',id,{id:roomId,action:'message',revision:4,requestId:randomUUID(),message:'Later note.'});
        const pinned = await post('vroom.read',id,args);
        assert.deepEqual(pinned,{id:roomId,product:id,revision:3,format:'pi.durable.jsonl.v1',
          entries:1,jsonl:bytes.toString()});
        assert.deepEqual(await exportBytes(id,roomId),bytes);
        assert.equal((await post('vroom.read',id,{id:roomId,exportRevision:5})).entries,2);
        stage = id + ' private export measurements';
        const {operations} = await post('vroom.stats',id,{});
        const record = operations.find(item=>item.action==='vroom.export');
        assert.ok(record?.success >= 5 && record.completed >= record.success);
        assert.ok(record.p50Ms >= 0 && record.p95Ms >= record.p50Ms && record.p99Ms >= record.p95Ms);
        for (const content of [message(id),roomId,target.hash,'vroom.transcript']) {
          assert.ok(!JSON.stringify(operations).includes(content));
        }
      }
      stage = 'product-scoped phase history';
      const {roomId,target} = rooms.get('returns');
      const {taskId} = await post('vroom.write','returns',{id:roomId,action:'submit',revision:5,
        requestId:randomUUID(),target:target.id,hash:target.hash});
      await post('vroom.run','returns',{id:roomId,taskId});
      const checked = await post('vroom.stats','returns');
      assert.equal(checked.phases.length,1);
      assert.equal(checked.phases[0].outcome,'done');
      assert.equal(checked.phases[0].count,1);
      assert.deepEqual((await post('vroom.stats','dispatch')).phases,[]);
      stage = 'revoke the secondary product while the map is open';
      const file = join(root('returns'),'harness.json');
      const policy = read(file);
      policy.principals[user].workflowOnly = true;
      writeFileSync(file,JSON.stringify(policy));
      await post('map.layout',undefined,{action:'connect',from:'dispatch',to:'returns',revision:0},403);
      await post('vroom.stats','returns',{},403);
      await post('vroom.stats','returns',{telemetry:true},403);
      await post('vroom.read','returns',{id:roomId},403);
      await post('vroom.read','returns',{id:roomId,exportRevision:3},403);
    });
  } catch {
    // Browser logs and CLI exceptions may include private session material.
    throw new Error('Portfolio probe failed during ' + stage);
  } finally { rmSync(home,{recursive:true,force:true}); }
});
