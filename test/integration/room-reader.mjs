// Exercise the same in-memory V test server available to a phone. The key
// goes from the child pipe to one browser tab. Never echo its launch URL.
import assert from 'node:assert/strict';
import {spawn} from 'node:child_process';
import {once} from 'node:events';
import {resolve} from 'node:path';
import {createInterface} from 'node:readline';
import {chromium,webkit} from 'playwright';

const useWebKit = process.env.HASHISH_ROOM_WEBKIT==='1';
const worker = spawn(resolve(process.argv[2] || 'bin/room-reader'),[],{stdio:['ignore','pipe','inherit']});
const exit = once(worker,'exit');
const lines = createInterface({input:worker.stdout});
let browser;
try {
  const [address] = await Promise.race([once(lines,'line',{signal:AbortSignal.timeout(10000)}),
    exit.then(()=>{ throw Error('Reader fixture exited early') })]);
  assert.ok(/^http:\/\/127\.0\.0\.1:\d+\/#[a-f0-9]{64}$/.test(address));
  const origin = new URL(address).origin;
  browser = useWebKit ? await webkit.launch() : await chromium.launch({executablePath:process.env.CHROMIUM_PATH});
  const page = await browser.newPage({isMobile:true,hasTouch:true,viewport:{width:390,height:844},serviceWorkers:'block'});
  page.setDefaultTimeout(8000);
  const requests = [], errors = [];
  page.on('pageerror',e=>errors.push(e.name));
  await page.route('**/*',route=>{
    if (new URL(route.request().url()).origin!==origin) {
      errors.push('Unexpected origin');
      return route.abort();
    }
    return route.continue();
  });
  page.on('response',response=>{
    if (response.url()===origin+'/api') requests.push([response.request().postDataJSON().tool,response.status()]);
  });
  await page.goto(address).catch(()=>{ throw Error('Reader fixture navigation failed') });
  const button = name=>page.getByRole('button',{name,exact:true});
  await button('Dispatch · View product').tap();
  assert.ok(page.url()===origin+'/');
  await button('New Vroom').tap();
  const title = page.getByRole('textbox',{name:'Vroom title'});
  await title.fill('   ');
  await button('Create Vroom').tap();
  await page.getByRole('alert').filter({hasText:'Enter a title'}).waitFor();
  await title.fill('Queue reliability');
  await button('Create Vroom').tap();
  await page.locator('#vroom-message:focus').waitFor();
  // A refused operation cannot take the place of the first valid attempt.
  const denied = await page.evaluate(async ()=>{
    const {id,revision} = vrooms.current;
    const codes = [];
    for (const [tool,args,product] of [
      ['vroom.context',{id,revision},'other'],
      ['vroom.context',{id,revision:revision+1},'dispatch'],
      ['vroom.read',{id:crypto.randomUUID()},'dispatch'],
      ['vroom.write',{id,revision,action:'archive'},'dispatch'],
      ['vroom.generate',{id,revision},'dispatch'],
    ]) {
      try { await request(tool,args,product); codes.push(200) }
      catch (e) { codes.push(e.status) }
    }
    return codes;
  });
  assert.deepEqual(denied,[403,403,403,403,403]);
  const build = button('Build Vroom context');
  await build.tap();
  await page.getByRole('status').filter({hasText:'Context changed. Try again.'}).waitFor();
  await page.locator('#build-vroom-context:focus').waitFor();
  assert.equal(await build.getAttribute('aria-describedby'),'notice');
  await build.tap();
  const preview = page.getByRole('dialog',{name:'Vroom context'});
  await preview.getByRole('heading',{name:'Queue reliability'}).waitFor();
  await preview.locator('.fact').filter({hasText:'Bounded queue'}).waitFor();
  await button('Close dialog').tap();
  await page.locator('#build-vroom-context:focus').waitFor();
  assert.equal(await build.getAttribute('aria-describedby'),null);
  assert.equal(await page.locator('#notice').textContent(),'');
  const statuses = tool=>requests.filter(row=>row[0]===tool).map(row=>row[1]);
  assert.deepEqual(statuses('vroom.write'),[200,403]);
  assert.deepEqual(statuses('vroom.context'),[403,403,403,200]);
  assert.deepEqual(errors,[]);
  console.log(useWebKit?'WebKit':'Chromium',browser.version(),'· Dispatch · create · 5 refusals · retry · evidence · focus restored');
} finally {
  lines.close();
  worker.kill();
  await browser?.close();
  await exit;
}
