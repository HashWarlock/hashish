// Read only markup emitted by the native fixture. Never load a production
// workspace or allow network requests from a frame.
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {chromium} from 'playwright';

const pin=JSON.parse(readFileSync(new URL('../../hashish/internal/roomplugins/testdata/pi-model-panel.json',import.meta.url)));
const frames=JSON.parse(readFileSync(process.argv[2]));
assert.equal(frames.length,17);
const browser=await chromium.launch({executablePath:process.env.CHROMIUM_PATH,headless:true});
try {
  const page=await browser.newPage({serviceWorkers:'block',javaScriptEnabled:false});
  await page.route('**/*',route=>route.abort());
  for(const width of [390,1280]){
    await page.setViewportSize({width,height:780});
    let i=0;
    for(const group of pin.cases)for(const {rows,busy,event} of group.snapshots){
      await page.setContent('<!doctype html><html lang="en"><body>'+frames[i++]+'</body></html>');
      const actual=await page.evaluate(()=>({
        scroll:document.documentElement.scrollWidth>innerWidth,
        busy:!!document.querySelector('[aria-busy=true]'),
        rows:[...document.querySelectorAll('input')].map(el=>({
          name:el.dataset.modelToolsSwitch??el.dataset.switch,text:el.closest('label').textContent,
          checked:el.checked,disabled:el.disabled,
          error:el.closest('li').nextElementSibling?.querySelector('[role=alert]')?.textContent??''
        }))
      }));
      assert.deepEqual(actual,{scroll:false,busy,rows},event);
      const controls=page.getByRole(group.form?'checkbox':'switch');
      assert.equal(await controls.count(),3);
      for(let j=0;j<rows.length;j++){
        const input=controls.nth(j);
        const name=await input.getAttribute('aria-label');
        assert.ok(name && rows[j].text.startsWith(name));
        assert.equal(await page.getByRole(group.form?'checkbox':'switch',{name,exact:true}).count(),1);
        assert.equal(await input.getAttribute('aria-checked'),String(rows[j].checked));
        assert.equal(await input.isDisabled(),rows[j].disabled);
      }
      // Check native keyboard activation with page scripts disabled.
      const order=rows.filter(row=>!row.disabled);
      for(const row of order){
        await page.keyboard.press('Tab');
        const focused=page.locator('input:focus');
        assert.equal(await focused.getAttribute(row.name==='manage'?'data-switch':'data-model-tools-switch'),row.name);
        await page.keyboard.press('Space');
        assert.equal(await focused.isChecked(),!row.checked);
      }
      if(group.form)assert.equal(await page.getByRole('button',{name:'Make'}).isDisabled(),rows.every(r=>r.disabled));
      assert.equal(await page.getByRole('alert').count(),rows.filter(r=>r.error).length);
    }
    assert.equal(i,frames.length);
    console.log('V model controls',width+'px',i,'frames,',3*i,'controls');
  }
} finally { await browser.close(); }
