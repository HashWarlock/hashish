// Each browser has a separate, fixed synthetic principal and V process.
// No HTTP service, credentials, public access or shared browser storage.
import assert from 'node:assert/strict';
import {mkdtemp, readFile, rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import test from 'node:test';
import {listener} from './review-listener.mjs';
import {chromium} from 'playwright';

const pageHTML = await readFile('examples/vroom/reviews/editor.html','utf8');
const fixture = JSON.parse(await readFile('hashish/internal/roomreviews/pi-review.json','utf8'));
const rangeTape = JSON.parse(await readFile('hashish/internal/roomreviews/pi-ranges.json','utf8'));
async function select(page,word,last=false) {
  await page.evaluate(([word,last])=>{
    const preview = document.querySelector('#preview');
    const first = last ? preview.textContent.lastIndexOf(word) : preview.textContent.indexOf(word);
    if (first < 0) throw Error('Missing passage');
    const nodes = document.createTreeWalker(preview,NodeFilter.SHOW_TEXT);
    let offset = 0;
    const range = document.createRange();
    for (let node = nodes.nextNode(); node; node = nodes.nextNode()) {
      const end = offset+node.length;
      if (first >= offset && first < end) range.setStart(node,first-offset);
      if (first+word.length <= end) {
        range.setEnd(node,first+word.length-offset);
        break;
      }
      offset = end;
    }
    getSelection().removeAllRanges();
    getSelection().addRange(range);
  },[word,last]);
  await page.waitForFunction(text=>document.querySelector('#picked').textContent===text,word);
  return page.evaluate(()=>{
    const editor = document.querySelector('#source');
    return [editor.selectionStart,editor.selectionEnd,editor.value.slice(editor.selectionStart,editor.selectionEnd),
      CSS.highlights.get('passage').values().next().value.toString()];
  });
}

async function edit(page) {
  await page.getByRole('button',{name:'Edit',exact:true}).click();
  await page.locator('#source:enabled').waitFor();
}
async function done(page) {
  await page.getByRole('button',{name:'Done',exact:true}).click();
  await page.locator('#preview').waitFor();
}
async function replace(page,start,end,text) {
  await page.locator('#source').evaluate((e,[a,b])=>{e.focus(); e.setSelectionRange(a,b)},[start,end]);
  if (text) await page.keyboard.insertText(text);
  else await page.keyboard.press('Backspace');
}

async function expectSource(page,rev,markdown) {
  await page.waitForFunction(([r,m])=>document.querySelector('#version').textContent==='Revision '+r &&
    document.querySelector('#source').value===m,[rev,markdown]);
}

async function expectMarks(page, words) {
  await page.waitForFunction(expected=>{
    const marks = [...(CSS.highlights.get('saved-notes') ?? [])];
    return JSON.stringify(marks.map(range=>range.toString()))===JSON.stringify(expected);
  },words);
}

async function expectCaret(page,at) {
  await page.waitForFunction(at=>{
    const marker = document.querySelector('#location b');
    return marker?.dataset.position===String(at) && marker.getClientRects().length>0 &&
      marker.nextSibling?.textContent.startsWith('first');
  },at);
}

test('Live review in two browsers survives an interrupted listener and a repeated send', {timeout:120000},async t=>{
  const root = await mkdtemp(join(tmpdir(),'vroom-review-'));
  const active = new Set(), browsers = [];
  const launch = actor => {
    const proc = listener(root,actor);
    active.add(proc);
    return proc;
  };
  t.after(async()=>{
    await Promise.all(browsers.map(b=>b.close()));
    await Promise.all([...active].map(l=>l.stop()));
    await rm(root,{recursive:true,force:true});
  });
  let anna = launch('anna');
  const ben = launch('ben'), agent = launch('agent');
  const seed = await anna.call({op:'create'});
  assert.equal(seed.revision,1);
  const sent = [], inputs = [];
  const barrier = Promise.withResolvers();
  const errors = [];
  async function open(who,mobile) {
    const browser = await chromium.launch({executablePath:process.env.CHROMIUM_PATH});
    browsers.push(browser);
    const page = await browser.newPage({viewport:mobile?{width:390,height:844}:{width:1280,height:820},
      isMobile:mobile,hasTouch:mobile});
    page.setDefaultTimeout(15000);
    page.on('pageerror',e=>errors.push(e.message));
    await page.exposeFunction('reviewCall',async cmd=>{
      // Hold both writes until they refer to the same observed head.
      if (cmd.op==='type' && inputs.length<2) {
        inputs.push(cmd.rev);
        if (inputs.length===2) barrier.resolve();
        await barrier.promise;
      }
      const reply = await who().call(cmd);
      if (cmd.op==='send') sent.push(reply);
      return reply;
    });
    await page.setContent(pageHTML);
    await expectSource(page,1,seed.markdown);
    return page;
  }
  const desktop = await open(()=>anna,false);
  const phone = await open(()=>ben,true);
  const pages = [desktop,phone];
  const item = fixture.selections[0];
  for (const p of pages) {
    assert.deepEqual(await select(p,item.selected),
      [item.start,item.end,item.source.slice(item.start,item.end),item.selected]);
    assert.equal(await p.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),true);
  }
  t.diagnostic('The rendered selection maps to the pinned source and visible highlights at 1280 and 390 px.');
  const note = 'Confirm <scope> & timing';
  const at = seed.markdown.indexOf('first');
  await select(desktop,'first');
  await desktop.locator('#comment').fill(note);
  await desktop.locator('#add').click();
  await desktop.getByText('Saved privately').waitFor();
  await expectMarks(desktop,['first']);
  await expectMarks(phone,[]);
  const draft = await anna.call({op:'view'});
  assert.ok(draft.request);
  assert.equal(draft.notes[0].quote,'first');
  assert.equal((await ben.call({op:'view'})).request,'');
  assert.equal((await agent.call({op:'view'})).notes.length,0);
  assert.ok((await ben.call({op:'send',request:draft.request})).error);
  await agent.call({op:'caret',rev:1,start:at});
  await Promise.all(pages.map(p=>expectCaret(p,at)));
  await Promise.all(pages.map(edit));
  const head = 'Ready. ', tail = ' Monday.', full = head+seed.markdown+tail;
  await Promise.all([replace(desktop,0,0,head),replace(phone,seed.markdown.length,seed.markdown.length,tail)]);
  await Promise.all(pages.map(p=>expectSource(p,3,full)));
  assert.deepEqual(inputs,[1,1]);
  await done(desktop);
  await expectMarks(desktop,['first']);
  await expectMarks(phone,[]);
  const shifted = at+head.length;
  await Promise.all(pages.map(p=>expectCaret(p,shifted)));
  assert.equal(await desktop.locator('#notes blockquote').textContent(),'first');
  assert.equal(await phone.locator('#notes li').count(),0);
  t.diagnostic('Both clients merged edits from revision 1 and the visible agent caret followed the original text.');
  assert.equal((await anna.call({op:'fold'})).floor,3);
  await desktop.close();
  await anna.stop();
  anna = launch('anna');
  const reopened = await anna.call({op:'view'});
  assert.equal(reopened.request,draft.request);
  assert.deepEqual([reopened.notes[0].start,reopened.notes[0].end,reopened.notes[0].text],[shifted,shifted+5,note]);
  const restored = await browsers[0].newPage();
  restored.setDefaultTimeout(15000);
  restored.on('pageerror',e=>errors.push(e.message));
  const refreshing = Promise.withResolvers(), resume = Promise.withResolvers();
  let holdRead = false, denyRead = false;
  await restored.exposeFunction('reviewCall',async cmd=>{
    if (denyRead && cmd.op === 'reader') return {error:'Operation refused'};
    const reply = await anna.call(cmd);
    if (holdRead && cmd.op==='reader') {
      holdRead = false;
      refreshing.resolve();
      await resume.promise;
    }
    if (cmd.op==='send') sent.push(reply);
    return reply;
  });
  await restored.setContent(pageHTML);
  await expectSource(restored,3,full);
  await expectMarks(restored,['first']);
  assert.equal(await restored.locator('#notes blockquote').textContent(),'first');
  assert.ok((await restored.locator('#notes li').textContent()).includes(note));
  await replace(phone,shifted,shifted+5,'');
  await expectSource(restored,4,full.replace('first',''));
  await replace(phone,shifted,shifted,'first');
  await expectSource(restored,5,full);
  await expectMarks(restored,[]);
  assert.equal(await restored.locator('#notes blockquote').textContent(),'Its text was deleted.');
  assert.equal((await anna.call({op:'fold'})).notes[0].deleted,true);
  t.diagnostic('The private note and request ID survived a fold and process restart. Reinserted text stayed detached.');
  await restored.locator('#send').click();
  await restored.getByText('Review received',{exact:true}).waitFor();
  assert.deepEqual(sent,[1]);
  assert.equal(await restored.locator('#sent li').textContent(),'Its text was deleted.'+note);
  assert.equal(await restored.locator('#sent scope').count(),0);
  assert.ok((await ben.call({op:'sent',request:draft.request})).error);
  assert.equal(await phone.locator('#sent').textContent(),'');
  assert.equal(await anna.call({op:'send',request:draft.request}),1);
  assert.equal((await anna.call({op:'view'})).request,'');
  await select(restored,'step');
  await restored.locator('#comment').fill('Check step');
  await restored.locator('#add').click();
  await expectMarks(restored,['step']);
  await select(restored,'Monday');
  await restored.locator('#comment').fill('Confirm day');
  await restored.locator('#add').click();
  await expectMarks(restored,['step','Monday']);
  await restored.getByRole('button',{name:'Remove note 1'}).click();
  await expectMarks(restored,['Monday']);
  assert.equal(await restored.locator('#notes li').count(),1);
  assert.equal(await restored.locator('#notes blockquote').textContent(),'Monday');
  // A refusal on the next fresh poll removes private material and
  // controls. The authorized writer can still recover their own draft.
  denyRead = true;
  await restored.getByText('Document unavailable.').waitFor();
  assert.equal(await restored.locator('#sent').textContent(),'');
  assert.deepEqual(await restored.evaluate(()=>[
    document.querySelector('#preview').textContent,document.querySelector('#source').value,
    document.querySelector('#notes').textContent,document.querySelector('#location').textContent,
    document.querySelector('#mode').hidden,document.querySelector('#form').hidden,
    document.querySelector('[data-markdown-documents-edit]')===null,
  ]),['','','','',true,true,true]);
  await expectMarks(restored,[]);
  denyRead = false;
  await restored.locator('#reload').click();
  await expectMarks(restored,['Monday']);
  await restored.locator('#discard').click();
  await expectMarks(restored,[]);
  assert.equal((await anna.call({op:'view'})).request,'');
  // The paragraphs are the inputs from Pi's two-browser document test.
  // Verify the actual DOM position. Both matches have the same label.
  const {source,selected,start,end} = rangeTape.marks[0];
  await edit(restored);
  await replace(restored,0,full.length,source);
  await Promise.all([restored,phone].map(p=>expectSource(p,6,source)));
  await done(restored);
  assert.deepEqual(await select(restored,selected,true),[start,end,selected,selected]);
  await restored.locator('#comment').fill('Confirm the second paragraph');
  // A slow poll must not cancel a click or later replace its new draft.
  holdRead = true;
  await refreshing.promise;
  try {
    assert.equal(await restored.locator('#add').isEnabled(),true);
    await restored.locator('#add').click();
    await expectMarks(restored,[selected]);
  } finally {
    resume.resolve();
  }
  const target = () => restored.evaluate(()=>{
    const range=CSS.highlights.get('saved-notes').values().next().value;
    const p = range.startContainer.parentElement.closest('p');
    return [p.textContent,range.startOffset,range.endOffset];
  });
  const paragraph=source.slice(0,start).split('\n').at(-1).length;
  const wanted=['Then the first rest.',paragraph,paragraph+selected.length];
  assert.deepEqual(await target(),wanted);
  const request=(await anna.call({op:'view'})).request;
  assert.ok((await anna.call({op:'remove',request})).error);
  const prefix='first ';
  await replace(phone,0,0,prefix);
  await expectSource(restored,7,prefix+source);
  await expectMarks(restored,[selected]);
  assert.equal((await anna.call({op:'fold'})).floor,7);
  assert.deepEqual(await target(),wanted);
  const shiftedNote=(await anna.call({op:'view'})).notes[0];
  assert.deepEqual([shiftedNote.start,shiftedNote.end],[start+prefix.length,end+prefix.length]);
  await expectMarks(phone,[]);
  await restored.locator('#discard').click();
  await expectMarks(restored,[]);
  t.diagnostic('The highlight stayed in the second paragraph after an earlier identical word was inserted.');
  assert.deepEqual(errors,[]);
  t.diagnostic('Only the author saw the saved highlights. Removing one kept the other.');
  t.diagnostic('Another person was denied. Repeating delivery produced one durable agent submission.');
});
