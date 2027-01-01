// A real layout engine, production controller, and the embedded WASM modules.
// No credentials, service, clock substitution or outside HTTP requests.
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {chromium} from 'playwright';

const read = name => readFileSync(new URL('../../hashish/internal/canvas/' + name,import.meta.url),'utf8');
const controller = read('vroom.js').match(/class TranscriptScroll \{[\s\S]*?\n\}/)?.[0];
assert.ok(controller);
const browser = await chromium.launch({headless:true,executablePath:process.env.CHROMIUM_PATH});
try {
  const page = await browser.newPage();
  const errors = [];
  page.on('pageerror',e => errors.push(e.message));
  await page.route('**/*',r => r.abort());
  await page.setContent('<main><button class="room-end">End</button></main>');
  await page.addStyleTag({content:read('app.css')});
  await page.addScriptTag({content:read('tiling.js') + '\n' + read('viewport.js') + '\n' + read('reader.js') + '\n' + controller});
  const result = await page.evaluate(async () => {
    const tick = () => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
    function log() {
      const el = document.createElement('div');
      el.className = 'vroom-log';
      el.style.cssText = 'box-sizing:content-box;padding:0;width:400px;height:160px;overflow:auto';
      el.innerHTML = '<div><div style="height:120px"></div><div data-scroll-row="9" style="height:60px"></div>' +
        '<div style="height:600px"></div></div>';
      Object.assign(el.dataset,{first:0,end:20,total:20});
      document.querySelector('main').append(el);
      return el;
    }
    const room = new TranscriptScroll();
    const first = log();
    room.watch(first,{rows:[{row:'9',top:15}],follow:false,top:10});
    const initial = first.scrollTop;
    const anchor = getComputedStyle(first).overflowAnchor;
    first.firstChild.firstChild.style.height = '320px';
    await tick();
    const restored = first.scrollTop;
    const saved = room.capture();
    first.dispatchEvent(new WheelEvent('wheel',{deltaY:-10}));
    first.scrollTop = 80;
    first.firstChild.firstChild.style.height = '420px';
    await tick();
    const moved = first.scrollTop;
    const released = !first.hasAttribute('data-restoring');
    room.watch(first,{...saved,moving:true});
    const momentum = !first.hasAttribute('data-restoring');
    room.watch(first,saved);
    const next = log();
    room.watch(next);
    const replaced = !first.hasAttribute('data-restoring');
    next.firstChild.lastChild.style.height = '1000px';
    await tick();
    const following = next.scrollTop === next.scrollHeight - next.clientHeight;
    const touch = [];
    const child = next.firstChild.firstChild;
    child.dispatchEvent(new Event('touchstart',{bubbles:true}));
    touch.push(room.gesture.pressed);
    window.dispatchEvent(new PointerEvent('pointercancel',{pointerType:'touch'}));
    touch.push(room.gesture.pressed);
    child.remove();
    child.dispatchEvent(new Event('touchend'));
    touch.push(room.gesture.pressed);
    next.dispatchEvent(new Event('touchstart'));
    next.dispatchEvent(new PointerEvent('contextmenu',{pointerType:'touch'}));
    touch.push(room.gesture.pressed);
    room.stop();

    const inputs = [];
    for (const type of ['keydown','pointerdown','touchstart','wheel','scroll']) {
      const el = log();
      let ends = 0;
      const task = VroomViewport.restore(el,() => ({position:[9000,0],final:true}),() => { ends++ });
      if (type === 'scroll') el.scrollTop = 22;
      el.dispatchEvent(new Event(type));
      const stopped = !el.hasAttribute('data-restoring');
      task.stop();
      task.stop();
      inputs.push([stopped,ends]);
      el.remove();
    }
    const quiet = log();
    let finishes = 0;
    VroomViewport.restore(quiet,() => ({position:[5000,0],final:true}),() => { finishes++ });
    await tick();
    await new Promise(resolve => setTimeout(resolve,VroomViewport.quietMs + 80));
    quiet.firstChild.lastChild.style.height = '8000px';
    await tick();
    const fractional = VroomViewport.restore(quiet,() => ({position:[quiet.scrollTop + 0.75,0],final:true}),
      () => { finishes++ }).kind;
    return {initial,anchor,restored,offset:saved.rows[0].top,moved,released,momentum,replaced,following,
      touch,inputs,finishes,late:quiet.scrollTop,fractional};
  });
  assert.deepEqual(errors,[]);
  assert.deepEqual(result,{
    initial:105,anchor:'none',restored:305,offset:15,moved:80,released:true,momentum:true,
    replaced:true,following:true,touch:[true,true,false,false],inputs:Array.from({length:5},() => [true,1]),
    finishes:1,late:620,fractional:'reached',
  });
  console.log('PASS Chromium reading anchor, delayed layout, momentum, replacement, follow, yield, quiet, fractional pixels and touch release');
} finally {
  await browser.close();
}
