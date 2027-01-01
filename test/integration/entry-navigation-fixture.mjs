// Offline host for Pi Chrome's tall-view fixture. Use actual browser history,
// layout, input, storage and observers. Only the plugin views and transport
// are local substitutes. No expected test values are returned by the host.
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {mkdtemp,readFile,rm} from 'node:fs/promises';
import {join} from 'node:path';
import {tmpdir} from 'node:os';
import {setTimeout as delay} from 'node:timers/promises';
import {chromium} from 'playwright';

const moduleText = readFileSync(new URL('../../hashish/internal/canvas/viewport.js',import.meta.url),'utf8');

function fixture(generation) {
  let main = document.querySelector('main');
  const root = document.documentElement.dataset;
  const bind = () => new VroomEntries.EntryView(main,{
    storage:sessionStorage,namespace:'pi.chrome',allowed:() => true,
  });
  let owner = bind();
  const cache = new Set();
  function mount() {
    if (!owner.listen(() => queueMicrotask(render))) throw new Error('Navigation API required');
    render();
  }
  window.replaceFrame = () => {
    owner.leave();
    owner.close();
    const frame = main.parentNode;
    const replacement = frame.cloneNode(false);
    replacement.dataset.applied = '';
    main = document.createElement('main');
    replacement.append(main,frame.querySelector('header'));
    frame.replaceWith(replacement);
    mounted = '';
    owner = bind();
    mount();
  };
  window.swapPane = tag => {
    generation = tag;
    const pane = document.createElement('div');
    pane.dataset.swapPane = tag;
    pane.innerHTML = '<p>line</p>'.repeat(Number(root.swapLines ?? 50));
    main.replaceChildren(pane);
  };
  window.addEventListener('swap-pane.drop',() => { main.innerHTML = '<p data-swap-dropped></p>' });
  window.addEventListener('keydown',e => {
    if (e.ctrlKey && e.key === '=') {
      e.preventDefault();
      const style = document.documentElement.style;
      style.fontSize = (parseInt(style.fontSize || '100')+20)+'%';
    }
  });
  function prose() {
    root.tallWithProse = '';
    for (let i = 0; i < 30; ++i) {
      const p = document.createElement('p');
      p.dataset.tallParagraph = '';
      p.textContent = 'words wrapping with the window’s width '.repeat(12);
      view.prepend(p);
    }
  }
  window.addEventListener('tall-view.prose',prose);
  let blocked = false, mounted = '', view;
  root.heldFlood = '0';
  root.tallGo = '';
  function rowCount(count) {
    const field = view.querySelector('[data-tall-field],[data-tall-mark]');
    const rows = view.querySelectorAll('[data-tall-row]');
    for (let i = count; i < rows.length; ++i) rows[i].remove();
    for (let i = rows.length; i < count; ++i) {
      const row = document.createElement('p');
      row.dataset.tallRow = String(i);
      row.textContent = String(i);
      view.insertBefore(row,field);
    }
  }
  function writePiece(value) {
    const prefix = location.pathname.split('/-/')[0];
    const query = new URLSearchParams(location.search);
    history.replaceState(history.state,'',prefix+'/-/'+encodeURIComponent(value)+'?'+query);
  }

  function render() {
    const url = new URL(location.href);
    const [path,piece=''] = url.pathname.split('/-/');
    const kind = url.searchParams.get('view');
    const key = path+'?'+kind;
    const entry = {url:url.href,id:navigation.currentEntry.id,screen:history.state.screen};
    if (blocked && !cache.has(key)) {
      dispatchEvent(new CustomEvent('frame',{detail:{key,blocked:true}}));
      root.gated = '1';
      owner.draw({...entry,shows:'loading'});
      return;
    }
    dispatchEvent(new CustomEvent('frame',{detail:{key,blocked:false}}));
    cache.add(key);
    const whole = kind?.endsWith('.whole');
    if (mounted !== key) {
      mounted = key;
      main.dataset.area = whole ? 'page' : 'main';
      if (kind === 'swap-pane.pane') {
        view = null;
        window.swapPane(generation);
      } else if (!kind) {
        main.innerHTML = '<section data-things-settings>Settings</section>';
        view = null;
      } else {
        view = document.createElement('div');
        view.dataset.tall = path.split('/').at(-1);
        view.dataset.tallListening = '';
        view.innerHTML = '<p data-tall-sticky>head</p>'+
          (root.tallSideways === undefined ? '' : '<p data-tall-wide></p>')+
          '<button data-tall-field>field</button><p data-tall-mark>mark</p>';
        if (root.tallWithPane !== undefined) {
          const pane = document.createElement('div');
          pane.dataset.tallPane = '';
          pane.innerHTML = '<p>line</p>'.repeat(50);
          view.prepend(pane);
        }
        if (root.tallWithProse !== undefined) prose();
        rowCount(Number(root.tallRows ?? 100));
        main.replaceChildren(view);
        if (root.tallPieceAtMount !== undefined && root.tallPieceAtMount !== piece) {
          writePiece(root.tallPieceAtMount);
          return;
        }
      }
    }
    if (view) {
      view.dataset.tallPiece = piece;
      if (piece === 'plain') view.querySelector('[data-tall-field]')?.remove();
    }
    if (url.searchParams.has('modal')) {
      if (!document.querySelector('[data-me]')) {
        const modal = document.createElement('aside');
        modal.dataset.me = '';
        document.body.append(modal);
      }
    } else document.querySelector('[data-me]')?.remove();
    owner.draw({...entry,shows:whole ? 'page' : 'main'});
  }

  function step(path,replace=false) {
    const url = new URL(path,location.origin);
    if (replace && navigation.entries()[navigation.currentEntry.index-1]?.url === url.href) {
      history.back();
      return;
    }
    const here = new URL(location.href);
    const changed = here.href !== url.href;
    for (const at of [here,url]) at.searchParams.delete('modal');
    const screen = changed && here.href === url.href ? history.state.screen : crypto.randomUUID();
    if (replace) history.replaceState({screen},'',path);
    else history.pushState({screen},'',path);
  }
  window.addEventListener('tall-view.rows',e => rowCount(e.detail));
  window.addEventListener('tall-view.go',e => step(e.detail));
  window.addEventListener('tall-view.redirect',e => step(e.detail,true));
  window.addEventListener('tall-view.piece',e => writePiece(e.detail));
  document.querySelector('[data-account]').onclick = () => step(location.href);
  window.hold = () => { blocked = true };
  window.release = () => { blocked = false; render() };
  window.evict = () => {
    cache.clear();
    cache.add(mounted);
    root.heldFlood = String(Number(root.heldFlood)+1);
  };
  if (!history.state?.screen) history.replaceState({screen:crypto.randomUUID()},'');
  mount();
}

const html = generation => `<!doctype html><meta name="viewport" content="width=device-width">
<style>
body,p {margin:0}
body {overflow:hidden}
main {min-width:20rem;height:100vh;overflow:auto;position:relative;outline:none}
[data-tall-pane],[data-swap-pane] {block-size:200px;overflow:auto}
main[data-restoring],[data-tall] {overflow-anchor:none}
[data-tall-sticky] {position:sticky;top:0;background:Canvas}
[data-tall-row],[data-tall-wide] {block-size:40px}
[data-tall-wide] {inline-size:3000px}
[data-tall-mark] {position:absolute;top:0;white-space:pre}
[data-account] {position:fixed;right:0;top:0}
</style>
<div data-frame><main></main><header data-top-bar><button data-account>Account</button></header></div>
<script>${moduleText}</script><script>(${fixture})(${JSON.stringify(generation)});</script>`;

export async function host({frameSource}) {
  const engine = await chromium.launch({executablePath:process.env.CHROMIUM_PATH});
  const tab = await engine.newPage();
  tab.setDefaultTimeout(10000);
  const cdp = await tab.context().newCDPSession(tab);
  await cdp.send('Page.enable');
  let index = 0, generation, origin;
  const errors = [];
  tab.on('pageerror',e => errors.push(e));
  await tab.route('**/*',route => route.request().isNavigationRequest() &&
    new URL(route.request().url()).origin === origin ?
    route.fulfill({contentType:'text/html',body:html(generation)}) : route.abort());

  async function openPage({viewport={width:1280,height:900},builtIn}) {
    const scripts = [];
    origin = 'https://case-'+(++index)+'.invalid';
    generation = '';
    await tab.setViewportSize({width:viewport.width,height:viewport.height});
    const browser = {
      errors,
      async call(method,options) {
        assert.ok(['Input.dispatchKeyEvent','Input.dispatchMouseEvent','HeapProfiler.collectGarbage',
          'Page.addScriptToEvaluateOnNewDocument'].includes(method),method);
        // Playwright's local CDP round trips can all complete inside a
        // single compositor tick. Allow pending native scroll events to
        // drain even when page requestAnimationFrame callbacks are held.
        // Keep Pi's three collections, weak references and assertions.
        if (method === 'HeapProfiler.collectGarbage') await delay(60);
        const reply = await cdp.send(method,options);
        if (method === 'Page.addScriptToEvaluateOnNewDocument') scripts.push(reply);
        return reply;
      },
      evaluate:expression => tab.evaluate(expression),
      wait:async expression => {
        try { await (await tab.waitForFunction(expression,undefined,{polling:35})).dispose() }
        catch (error) {
          const state = await tab.evaluate(() => ({
            at:location.pathname,entry:navigation.currentEntry?.id,main:document.querySelector('main')?.scrollTop,
            pane:document.querySelector('[data-tall-pane]')?.scrollTop,
            flags:{...document.documentElement.dataset},positions:{...sessionStorage},
          }));
          throw new Error('Timed out waiting for '+expression+'\n'+JSON.stringify(state),{cause:errors[0] ?? error});
        }
      },
      back:() => tab.evaluate('history.back()'),
      forward:() => tab.evaluate('history.forward()'),
      reload:() => tab.reload(),
      box:selector => tab.locator(selector).first().boundingBox(),
      click:selector => tab.locator(selector).first().click(),
    };
    // Interpret just the two reviewed fixture edits. The host swaps real
    // nodes without executing a plugin supplied by the checkout.
    const userRoot = await mkdtemp(join(tmpdir(),'vroom-pane-'));
    const server = {
      userRoot,errors:[],host:{pi:'pi'},
      async apply() {
        if (builtIn) {
          const frame = await readFile(join(builtIn,'chrome','frame.tsx'),'utf8');
          assert.notEqual(frame,frameSource);
          assert.equal(frame,frameSource.replace('data-frame={page.kind}','data-applied="" data-frame={page.kind}'));
          await tab.evaluate('window.replaceFrame()');
        } else {
          const pane = await readFile(join(userRoot,'web.tsx'),'utf8');
          const tag = pane.match(/data-swap-pane="(g[0-9]+)"/)?.[1];
          assert.ok(tag);
          generation = tag;
          if (new URL(tab.url()).origin === origin) {
            await tab.evaluate(tag => window.swapPane(tag),tag);
            // A live plugin apply finishes after the replacement paints.
            // Chromium can retain the last scrolled layer until then.
            // Do not advance frames for navigation or hidden-tab drops.
            await tab.evaluate(() => new Promise(resolve =>
              requestAnimationFrame(() => requestAnimationFrame(() => resolve()))));
          }
        }
      },
    };
    return {browser,server,open:path => tab.goto(origin+path),async close() {
      for (const script of scripts) await cdp.send('Page.removeScriptToEvaluateOnNewDocument',script);
      await rm(userRoot,{recursive:true,force:true});
      if (errors.length) throw errors[0];
    }};
  }

  async function chromePage(user,run,options) {
    assert.equal(user,'anna');
    const page = await openPage(options);
    try { await run(page,{pi:'pi',A:'A',C:'C'}) }
    finally { await page.close() }
  }
  return {chromePage,openPage,close:() => engine.close()};
}
