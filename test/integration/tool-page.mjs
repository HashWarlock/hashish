// Drive native form submissions against the V test process. No web server,
// page scripts, external requests or product credentials.
import assert from 'node:assert/strict';
import {spawn} from 'node:child_process';
import {createInterface} from 'node:readline';
import {once} from 'node:events';
import {chromium} from 'playwright';

const browser = await chromium.launch({executablePath:process.env.CHROMIUM_PATH, headless:true});
const url = 'https://settings.invalid/room';
try {
  for (const width of [390,1280]) {
    const child = spawn(process.argv[2], [], {
      stdio:['pipe','pipe','inherit'], env:{...process.env,HASHISH_TOOL_PAGE_TEST:'1'}
    });
    const lines = createInterface({input:child.stdout})[Symbol.asyncIterator]();
    const ended = once(child,'exit');
    const page = await browser.newPage({viewport:{width,height:780},javaScriptEnabled:false,serviceWorkers:'block'});
    page.setDefaultTimeout(5000);
    async function call(command) {
      child.stdin.write(command+'\n');
      const next = await lines.next();
      assert.equal(next.done,false,'V host stopped during '+command);
      return JSON.parse(next.value);
    }
    let seq = 0;
    let opening = 'open';
    const submitted = [];
    try {
      await page.route('**/*', async route => {
        const req = route.request();
        if (req.url() !== url || !req.isNavigationRequest()) return route.abort();
        let command = opening;
        if (req.method() === 'POST') {
          const entries = [...new URLSearchParams(req.postData())];
          assert.equal(entries.length,1);
          const [[name,setting]] = entries;
          assert.equal(name,'setting');
          assert.match(setting,/^[a-z]+\.[a-z]+\.(on|off)$/);
          submitted.push(setting);
          command = 'change '+setting;
        } else assert.equal(req.method(),'GET');
        const {html,refused} = await call(command);
        const body = '<!doctype html><html lang="en"><meta charset="utf-8"><title>Tools</title>' +
          '<body><main data-frame="'+(++seq)+'"><form method="post">'+html+'</form>' +
          (refused?'<p role="alert">Refused</p>':'')+'</main></body></html>';
        await route.fulfill({contentType:'text/html',body});
      });
      const group = name => page.getByRole('group',{name,exact:true});
      const manage = name => group(name).getByRole('switch',{name:'Agents pick their own tools',exact:true});
      const checked = async (element,value) => assert.equal(await element.getAttribute('aria-checked'),String(value));
      async function change(control,key) {
        const frame = seq+1;
        if (key) await control.press(key);
        else await control.click();
        await page.locator('main[data-frame="'+frame+'"]').waitFor();
      }
      await page.goto(url);
      assert.equal(await page.getByRole('switch').count(),8);
      assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth>innerWidth),false);
      for (const name of ['Documentation','Models','Subagents']) await checked(manage(name),true);
      for (const value of ['docs.list.off','docs.read.off','docs.manage.off']) {
        await page.keyboard.press('Tab');
        assert.equal(await page.locator(':focus').getAttribute('value'),value);
      }
      await change(page.locator(':focus'),'Space');
      await checked(manage('Documentation'),false);
      await checked(manage('Models'),true);
      await change(manage('Models'));
      await change(manage('Subagents'),'Enter');
      await change(manage('Documentation'));
      await page.goto(url);
      await checked(manage('Documentation'),true);
      await checked(manage('Models'),false);
      await checked(manage('Subagents'),false);
      // Downgrade after the page loads. A stale enabled button must fail.
      await call('viewer');
      const read = group('Documentation').getByRole('switch',{name:'Read docs and sections'});
      await change(read);
      await checked(read,true);
      assert.equal(await read.isDisabled(),true);
      assert.equal(await manage('Models').isEnabled(),true);
      assert.equal(await page.getByRole('alert').count(),1);
      await call('editor');
      await page.goto(url);
      await change(read,'Enter');
      await checked(read,false);
      assert.equal(await page.getByRole('alert').count(),0);
      assert.deepEqual(submitted,['docs.manage.off','models.manage.off','subagents.manage.off',
        'docs.manage.on','docs.read.off','docs.read.off']);
      opening = 'readonly';
      await page.goto(url);
      await checked(read,false);
      assert.equal(await page.getByRole('switch',{disabled:true}).count(),8);
      assert.equal((await call('change docs.read.on')).refused,true);
      console.log('V settings',width+'px, 3 groups, 8 switches, 6 native submissions, reopen, revocation, retry, read-only');
    } finally {
      child.stdin.end();
      await page.close();
      const [code] = await ended;
      assert.equal(code,0);
    }
  }
} finally { await browser.close(); }
