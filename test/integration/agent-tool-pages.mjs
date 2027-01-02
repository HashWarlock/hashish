// The browser operates only server-rendered V fragments. Intercept native
// form submissions in memory. Neither page scripts nor network are needed.
import assert from 'node:assert/strict';
import {spawn} from 'node:child_process';
import {once} from 'node:events';
import {readFileSync} from 'node:fs';
import {createInterface} from 'node:readline';
import {chromium} from 'playwright';

const pin = JSON.parse(readFileSync(new URL('../../hashish/internal/roomplugins/testdata/pi-agent-tool-pages.json',import.meta.url)));
const url = 'https://settings.invalid/override';
const browser = await chromium.launch({executablePath:process.env.CHROMIUM_PATH,headless:true});
async function run(width,discard) {
  const page = await browser.newPage({viewport:{width,height:830},javaScriptEnabled:false,serviceWorkers:'block'});
  page.setDefaultTimeout(6000);
  const child = spawn(process.argv[2],[],{stdio:['pipe','pipe','inherit'],env:{...process.env,HASHISH_TOOL_OVERRIDE_TEST:'1'}});
  const ended = once(child,'exit');
  const lines = createInterface({input:child.stdout})[Symbol.asyncIterator]();
  let state,seq=0,posts=0;
  async function step(value) {
    if (value!==undefined) child.stdin.write(value+'\n');
    const next=await lines.next();
    assert.equal(next.done,false,'V visit ended early');
    state=JSON.parse(next.value);
  }
  try {
    await page.route('**/*',async route=>{
      const req=route.request();
      if(req.url()!==url || !req.isNavigationRequest()) return route.abort();
      if(req.method()==='POST'){
        const form=new URLSearchParams(req.postData());
        assert.deepEqual(form.getAll('action'),['make']);
        for(const name of form.keys())assert.ok(name==='action'||name==='enabled');
        await step(JSON.stringify(form.getAll('enabled')));
        posts++;
      } else assert.equal(req.method(),'GET');
      const body='<!doctype html><html lang="en"><meta charset="utf-8"><title>Override</title>' +
        '<main data-frame="'+(++seq)+'"><section id="parent">'+state.parent+'</section>'+
        '<form method="post" id="draft">'+state.child+'</form></main></html>';
      await route.fulfill({contentType:'text/html',body});
    });
    const parent=page.locator('#parent'), draft=page.locator('#draft');
    const make=draft.getByRole('button',{name:'Make',exact:true});
    async function submit() {
      const expected=seq+1;
      await make.press('Enter');
      await page.locator('main[data-frame="'+expected+'"]').waitFor();
    }
    async function compare(view,fixture,which) {
      const result=await view.evaluate(root=>({
        title:root.querySelector('legend').textContent,
        note:root.querySelector('fieldset > p').textContent,
        groups:[...root.querySelectorAll('[data-switches]')].map(list=>({
          heading:list.previousElementSibling?.matches('h3')?list.previousElementSibling.textContent:'',
          rows:[...list.querySelectorAll('[data-switch]')].map(el=>({
            name:el.dataset.switch,label:el.closest('label').textContent,
            line:el.closest('li').querySelector('p')?.textContent??'',
            checked:el.hasAttribute('aria-checked')?el.getAttribute('aria-checked')==='true':el.checked,
            disabled:el.disabled,role:el.getAttribute('role')
          }))
        }))
      }));
      assert.deepEqual(result,{title:fixture.title,note:fixture.note,groups:fixture.frames[which]});
    }
    let controls=0;
    for(const [i,fixture] of pin.observed.entries()) {
      await step(i===0?undefined:discard?'cancel':'next');
      assert.equal(state.kind,fixture.kind);
      assert.equal(state.present,false);
      await page.goto(url);
      await compare(parent,fixture,0);
      await compare(draft,fixture,1);
      assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth>innerWidth),false);
      const names=fixture.frames[0].flatMap(group=>group.rows.map(row=>row.name));
      controls+=names.length;
      const choices=draft.getByRole('checkbox');
      assert.equal(await choices.count(),names.length);
      const first=choices.first(),last=choices.last();
      assert.equal(await last.isChecked(),false);
      assert.equal(await parent.getByRole('switch',{disabled:true}).count(),names.length);
      const previous=posts;
      await first.press('Space');
      assert.equal(await first.isChecked(),false);
      if(discard)continue;
      await last.click();
      assert.equal(await last.isChecked(),true);
      assert.equal(previous,posts);
      // Disable one ordinary row, keep the other values. Simulate a lost
      // right between the host claiming the request and applying it.
      await step('refuse');
      await submit();
      assert.equal(state.refused,true);
      assert.equal(state.present,false);
      assert.equal(await draft.getByRole('alert').count(),1);
      assert.equal(await first.isChecked(),false);
      assert.equal(await last.isChecked(),true);
      await submit();
      assert.equal(state.refused,false);
      assert.equal(state.present,true);
      assert.equal(posts,previous+2);
      await page.goto(url);
      await compare(parent,fixture,0);
      const disabled=await draft.locator('[data-unchecked]').evaluateAll(els=>els.map(el=>el.dataset.switch));
      assert.deepEqual(disabled,[names[0]]);
      assert.equal(await draft.getByRole('switch',{disabled:false}).count(),names.length);
    }
    child.stdin.write(discard?'cancel\n':'next\n');
    assert.equal(controls,73);
    assert.equal(posts,discard?0:12);
    console.log(width+'px',discard?'discard':'refuse, retry and reopen',pin.observed.length+' settings and forms',controls+' switches',posts+' POSTs');
  } finally {
    child.stdin.end();
    await page.close();
    const [code]=await ended;
    assert.equal(code,0);
  }
}
try {
  for (const width of [390,1280]) for (const discard of [false,true]) await run(width,discard);
} finally {await browser.close();}
