// Loopback-only bridge for a pair of independent settings pages. Only
// the test process can change roles or ask V to start a worker.
import assert from 'node:assert/strict';
import {spawn} from 'node:child_process';
import {createHash, randomBytes} from 'node:crypto';
import {once} from 'node:events';
import {chmodSync, copyFileSync, mkdtempSync, readFileSync, rmSync} from 'node:fs';
import {createServer} from 'node:http';
import {tmpdir} from 'node:os';
import {join, resolve} from 'node:path';
import {createInterface} from 'node:readline';
import test from 'node:test';
import {chromium} from 'playwright';

const win = process.platform === 'win32';
const route = '/settings';
const media = 'application/x-www-form-urlencoded';

test('MCP settings across two editors, phone, restart and worker revocation', {timeout:120000}, async t => {
  const home = mkdtempSync(join(tmpdir(), 'vroom-settings-'));
  t.after(() => rmSync(home, {recursive:true, force:true}));
  const file = join(home, win ? 'ext.mcp-review.exe' : 'ext.mcp-review');
  copyFileSync(resolve(process.env.HASHISH_MCP_STDIO || (win ? 'bin/mcp-stdio.exe' : 'bin/mcp-stdio')), file);
  chmodSync(file, 0o700);
  const pin = 'sha256:' + createHash('sha256').update(readFileSync(file)).digest('hex');
  const cookie = randomBytes(24).toString('hex');
  const fixture = resolve(process.env.HASHISH_SETTINGS_FIXTURE || (win ? 'bin/mcp-catalog.exe' : 'bin/mcp-catalog'));
  const samples = [];
  let child, close, lines, failed = false;
  async function send(input) {
    const start = performance.now();
    child.stdin.write(JSON.stringify(input) + '\n');
    const item = await lines.next();
    assert.ok(!item.done && !failed, 'unexpected V fixture exit');
    if (input.method) samples.push(performance.now() - start);
    return item.value;
  }
  const control = async name => assert.equal(await send({control:name}),'ok');
  const app = createServer(async (req,res) => {
    try {
      if (req.headers.host !== new URL(origin).host || req.headers.cookie !== 'fixture='+cookie ||
          ![route,'/other'].includes(req.url) || (req.headersDistinct.origin?.length ?? 0) > 1 ||
          (req.headersDistinct['content-type']?.length ?? 0) > 1) {
        res.writeHead(403).end(); return;
      }
      let body = '';
      for await (const chunk of req) {
        body += chunk;
        if (body.length > 262144) { res.writeHead(413).end(); return; }
      }
      const reply = JSON.parse(await send({method:req.method, origin:req.headers.origin || '',
        media:req.headers['content-type'] || '', body, other:req.url === '/other'}));
      res.writeHead(reply.status, reply.headers).end(reply.body);
    } catch { failed = true; res.writeHead(500).end(); }
  });
  app.listen(0, '127.0.0.1');
  await once(app, 'listening');
  const origin = 'http://127.0.0.1:' + app.address().port;
  const start = async mode => {
    const env = {HASHISH_EXTENSIONS_DIR:home, LD_LIBRARY_PATH:process.env.LD_LIBRARY_PATH || ''};
    if (win) env.SystemRoot = process.env.SystemRoot;
    child = spawn(fixture, ['--settings', origin, pin, mode], {cwd:home, env, timeout:90000, windowsHide:true});
    child.stderr.on('data', () => {failed = true});
    close = once(child, 'close');
    lines = createInterface({input:child.stdout})[Symbol.asyncIterator]();
    assert.ok((await lines.next()).value === 'ready', 'settings host unavailable');
  };
  const stop = async () => {
    child.stdin.end();
    assert.deepEqual(await close, [0,null]);
    assert.ok(!failed);
    child = undefined;
  };
  const browser = await chromium.launch({executablePath:process.env.CHROMIUM_PATH});
  try {
    await start('new');
    const context = await browser.newContext({viewport:{width:1160,height:950}, hasTouch:true});
    await context.addCookies([{name:'fixture',value:cookie,url:origin,httpOnly:true,sameSite:'Lax'}]);
    const [one,two] = await Promise.all([context.newPage(),context.newPage()]);
    for (const page of [one,two]) {
      page.setDefaultTimeout(6000);
      page.on('pageerror', () => {failed = true});
    }
    const field = (name, page = one) => page.getByLabel(name,{exact:true});
    const btn = (name,page = one) => page.getByRole('button',{name,exact:true});
    const press = async (name,page = one,touch = false) => {
      const button = btn(name,page);
      const url = page.url();
      const [response] = await Promise.all([
        page.waitForResponse(r => r.url() === url && r.request().method() === 'POST' && r.request().isNavigationRequest()),
        page.waitForEvent('load'),
        touch ? button.tap() : button.click(),
      ]);
      assert.equal(response.status(),200,name);
    };
    const capture = async name => {
      if (process.env.HASHISH_MCP_SCREENSHOT_DIR)
        await one.screenshot({path:join(process.env.HASHISH_MCP_SCREENSHOT_DIR,name+'.png'),fullPage:true});
    };
    // A touch navigation can finish before Chromium updates visible text.
    const check = async text => {
      await one.waitForFunction(expected => document.body?.innerText.includes(expected),text);
    };
    const reload = async role => { await control(role); await one.goto(origin+route); };
    const first = 'https://mcp.example.org/first';
    const second = 'https://mcp.example.org/second';
    const replay = JSON.parse(readFileSync(new URL('../../hashish/internal/mcpclient/testdata/pi-mcp-web.json',import.meta.url)));
    assert.equal(replay.revision,'24110871cb139a4a4cfb77fcec32cc6ceb147708');
    assert.deepEqual(replay.managed.map(x=>x.viewport.phone),[false,true]);
    const third = replay.managed[0].url;
    const response = await one.goto(origin+route);
    assert.equal(response.status(),200);
    assert.match(response.headers()['cache-control'],/no-store/);
    assert.match(response.headers()['content-security-policy'],/frame-ancestors 'none'/);
    await one.locator('summary').click();
    await check('No tools available');
    await check('Sign-in required');
    await press('Reconnect');
    await control('check');
    await press('Sign in');
    await one.locator('summary').click();
    await check('Read files');
    await check('<tag> & "text"');
    assert.equal(await one.locator('tag').count(),0);
    await control('changed');
    await one.goto(origin+route);
    await one.locator('summary').click();
    await check('Revised description');
    await check('Read files');
    await capture('desktop');
    await press('Sign out');
    console.log('PASS tools, empty challenge, reconnect, escaped descriptions, sign-in and sign-out callbacks');

    await two.goto(origin+'/other');
    await field('Alias').fill('  reports  ');
    await field('Address',two).fill(second);
    await press('Save',two);
    await press('Save');
    assert.equal(await field('Address').inputValue(),second);
    assert.equal(await field('Alias').inputValue(),'reports');
    await field('Address').fill(first);
    await field('Address',two).fill(third);
    await press('Save',two);
    await press('Save');
    await check('Settings changed elsewhere');
    assert.equal(await field('Address').inputValue(),third);
    await field('Alias').fill('wrong');
    await field('Address').fill('https://');
    await Promise.all([one.waitForEvent('load'),field('Alias').press('Enter')]);
    await check('Enter a valid HTTP');
    await one.goto(origin+route);
    assert.equal(await field('Alias').inputValue(),'reports');
    await field('Address').fill('https://not-registered.invalid/secret');
    await press('Save');
    await check('Choose a registered connection');
    assert.equal(await field('Address').inputValue(),third);
    assert.ok(!(await one.content()).includes('not-registered'));
    console.log('PASS untouched field follows editor, competing edit, validation on Enter and unregistered address');

    const stale = await one.locator('input[name=ticket]').first().inputValue();
    await reload('viewer');
    await check('Tools');
    assert.equal(await one.locator('input,button').count(),0);
    assert.ok(!(await one.content()).includes(third) && !(await one.content()).includes('reports'));
    const blocked = await context.request.post(origin+route,{headers:{origin,'Content-Type':media},
      data:new URLSearchParams({ticket:stale,action:'reconnect'}).toString()});
    assert.equal(blocked.status(),403);
    await reload('offline');
    await check('The server is unreachable.');
    const hint = await field('Alias').getAttribute('aria-describedby');
    assert.ok(hint && (await one.locator('#'+hint).innerText()).includes(replay.alias));
    const details = one.locator('details').filter({hasText:'Technical details'});
    const summary = details.locator('summary');
    const detail = details.locator('code');
    assert.equal(await detail.count(),1);
    for (const [action,selector] of replay.details) {
      if (action === 'activate') {
        assert.equal(selector,'[data-mcp-details-toggle]');
        await summary.focus();
        await summary.press('Enter');
      } else {
        assert.equal(selector,'[data-mcp-details]');
        assert.equal(await detail.isVisible(),action === 'visible');
      }
    }
    await check('ECONNREFUSED');
    await summary.press('Space');
    assert.equal(await detail.isVisible(),false);
    console.log('PASS linked agent naming hint and collapsed, expanded and restored connection details');
    await reload('opaque');
    await check('Vroom could not connect to this server.');
    assert.ok(!(await one.content()).includes('private-provider-output'));
    console.log('PASS reason shown for a refused connection, unknown provider text withheld');
    await reload('inherited');
    assert.equal(await field('Address').inputValue(),third);
    assert.equal(await field('Address').isEditable(),false);
    assert.equal(await one.getByRole('button').count(),0);
    await reload('managed');
    await check('Managed by Radius');
    assert.equal(await one.getByRole('link').count(),0);
    assert.equal(await btn('Sign in').count(),0);
    assert.equal(await field('Alias').count(),0);
    await reload('account');
    assert.equal(await one.getByRole('link',{name:'Radius account'}).getAttribute('href'),'/account/radius');
    await reload('kept');
    // Map the recorded Pi checks to accessible rows in the V response.
    const managed = one.getByRole('region',{name:'File-managed connection'});
    const expectations = {
      '[data-mcp-kept="pi"]':managed.getByText(third,{exact:true}),
      '[data-things-kept-line]':managed.getByText('Connection managed by file.',{exact:true}),
      'input[data-mcp-url]':field('Address').or(one.locator('input[name=url],input[type=url]')),
      '[data-things-delete]':one.getByText(/^Delete/i),
      '[data-things-move-open]':one.getByText(/^Move/i),
    };
    for (const {viewport,url,visible,absent} of replay.managed) {
      const {width,height} = viewport;
      await one.setViewportSize({width,height});
      await one.reload();
      assert.equal(url,third);
      for (const key of visible) assert.ok(await expectations[key].isVisible(),key);
      for (const key of absent) assert.equal(await expectations[key].count(),0,key);
      assert.equal(await one.getByRole('combobox').count(),0);
      assert.ok(await field('Alias').isEditable());
      assert.ok(await one.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
    }
    const fixedTicket = await one.locator('input[name=ticket]').first().inputValue();
    const forged = await context.request.post(origin+route,{headers:{origin,'Content-Type':media},
      data:new URLSearchParams({ticket:fixedTicket,action:'save',alias:'forged',url:first}).toString()});
    assert.equal(forged.status(),403);
    await one.reload();
    assert.equal(await field('Alias').inputValue(),'reports');
    assert.ok(await managed.getByText(third,{exact:true}).isVisible());
    console.log('PASS file-managed address and origin on both viewports, no destructive actions, forged update refused');
    await field('Alias').fill('documents');
    await press('Save');
    assert.equal(await field('Alias').inputValue(),'documents');
    await press('Sign in');
    assert.equal(await btn('Sign in again').count(),1);
    console.log('PASS viewer, inherited, managed, visible account, file-fixed address and editable alias');

    await reload('editor');
    await one.setViewportSize({width:390,height:844});
    await one.getByRole('combobox',{name:'Connection',exact:true}).selectOption('stdio');
    await field('Alias').fill('local');
    await field('Command').fill('ext.mcp-review');
    await press('Save',one,true);
    await check('Connection change declined');
    assert.equal(await field('Command').inputValue(),'ext.mcp-review');
    assert.equal(await field('Alias').inputValue(),'local');
    assert.ok(await one.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
    await two.goto(origin+'/other');
    assert.equal(await field('Alias',two).inputValue(),'local');
    assert.equal(await field('Address',two).inputValue(),third);
    await control('work');
    await press('Save',one,true);
    await check('Settings saved');
    assert.equal(await btn('Sign in again').count(),0);
    assert.equal(await btn('Sign out').count(),0);
    assert.equal(await field('Address').isVisible(),false);
    assert.equal(await field('Command').inputValue(),'ext.mcp-review');
    await capture('phone');
    await reload('kept');
    assert.ok(await managed.getByText('ext.mcp-review',{exact:true}).isVisible());
    assert.equal(await field('Command').count(),0);
    assert.equal(await field('Folder').count(),0);
    assert.equal(await one.locator('input[name=command],input[name=folder]').count(),0);
    await reload('editor');
    console.log('PASS mobile switch, saved alias visible to second editor, route retry and HTTP controls removed');
    await stop();
    await start('reopen');
    await control('work');
    await control('local');
    await one.goto(origin+route);
    assert.equal(await field('Alias').inputValue(),'local');
    assert.equal(await field('Command').inputValue(),'ext.mcp-review');
    await stop();
    const db = readFileSync(join(home,'.hashstack','vroom-mcp-settings.sqlite')).toString('latin1');
    assert.ok(!/https:|ext\.mcp-review|not-registered/.test(db));
    console.log('PASS cold reopen, real pinned stdio tool call, Work revocation and database inspection');
    samples.sort((a,b) => a-b);
    const pct = q => Number(samples[Math.ceil(samples.length*q)-1].toFixed(3));
    console.log('MCP settings V pipe ms',JSON.stringify({samples:samples.length,p50:pct(.5),p95:pct(.95),p99:pct(.99)}));
  } finally {
    await browser.close();
    if (child) { child.kill(); await close; }
    app.closeAllConnections();
    app.close();
  }
});
