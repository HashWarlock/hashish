import assert from 'node:assert/strict';
import test from 'node:test';
import '../../hashish/internal/canvas/viewport.js';

// Run the embedded V module with explicit history handles, as ProductPages
// does. No browser or credentials required on the native CI runners.
function inspector(t) {
  const win = new EventTarget();
  const prior = globalThis.window;
  globalThis.window = win;
  t.after(() => {
    if (prior === undefined) delete globalThis.window;
    else globalThis.window = prior;
  });
  const state = new Map();
  let allowed = true;
  const el = {
    scrollTop:0,scrollLeft:0,clientHeight:200,scrollHeight:5000,clientWidth:320,scrollWidth:1000,
    scrollTo({top,left}) { this.scrollTop = top; this.scrollLeft = left },
  };
  const view = new VroomEntries.EntryView(el,{focus:false,panes:false,allowed:() => allowed,
    storage:{getItem:key => state.get(key),setItem:(key,value) => state.set(key,value)}});
  t.after(() => view.close());
  return {view,el,grant:value => { allowed = value },saved:() => JSON.parse(state.get('vroom.scroll') ?? '{}')};
}

test('pending draws, stale handles and retired owners cannot write inspector positions',t => {
  const {view,el,grant,saved} = inspector(t);
  view.draw({id:'one'});
  el.scrollTop = 500;
  el.scrollLeft = 80;
  view.leave();
  view.draw({id:'two',shows:'loading'});
  el.scrollTop = 20;
  view.leave();
  view.leave('one');
  view.draw({id:'one'});
  assert.deepEqual([el.scrollTop,el.scrollLeft],[500,80]);
  el.scrollTop = 95;
  view.leave('two');
  grant(false);
  view.leave();
  grant(true);
  view.draw({id:'two'});
  view.leave();
  window.dispatchEvent(new Event('pagehide'));
  assert.deepEqual(saved(),{one:[500,80]});
});

test('replace compares decoded routes and ordered duplicate parameters within one origin',t => {
  const {view,el,saved} = inspector(t);
  const from = {id:'one',url:'https://room.invalid/w/%41/-/old?view=x%2Ey&k=1&k=2&modal=a'};
  view.draw(from);
  el.scrollTop = 206;
  view.leave();
  const next = 'https://room.invalid/w/A/-/next?view=x.y&k=1&k=2&modal=b';
  for (const url of [next.replace('room','outside'),next.replace('/A/','/%zz/'),
    next.replace('/A/','/B/'),next.replace('k=1&k=2','k=2&k=1'),next.replace('x.y','x.z')]) {
    view.replace(from,{id:'denied',url});
    assert.deepEqual(saved(),{one:[206,0]});
  }
  view.replace(from,{id:'two',url:next});
  assert.deepEqual(saved(),{two:[206,0]});
  el.scrollTop = 64;
  view.leave('two',true);
  assert.deepEqual(saved(),{two:[206,0]});
  window.dispatchEvent(new Event('pagehide'));
  assert.deepEqual(saved(),{two:[64,0]});
});

test('a modal keeps the current view while a second visit restores its own position',t => {
  const {view,el} = inspector(t);
  const a = {id:'a',screen:'A',url:'https://room.invalid/w/a?view=a'};
  view.draw(a);
  el.scrollTop = 450;
  view.leave();
  view.draw({...a,id:'b',url:a.url+'&modal=me'});
  el.scrollTop = 330;
  view.leave();
  view.draw(a);
  assert.equal(el.scrollTop,330);
  view.draw({...a,id:'c',screen:'C'});
  view.draw(a);
  assert.equal(el.scrollTop,450);
});

test('whole pages have no offset and the next new page starts at the origin',t => {
  const {view,el,saved} = inspector(t);
  view.draw({id:'a',shows:'page'});
  el.scrollTop = 450;
  el.scrollLeft = 66;
  view.leave();
  view.draw({id:'b'});
  assert.deepEqual(saved(),{});
  assert.deepEqual([el.scrollTop,el.scrollLeft],[0,0]);
});

test('an empty history handle closes its owner without transferring positions',t => {
  const {view,el,saved} = inspector(t);
  view.draw({id:'a'});
  el.scrollTop = 909;
  view.draw({id:''});
  view.draw({id:'b'});
  view.leave();
  assert.deepEqual(saved(),{});
});


if (process.env.HASHISH_ENTRY_BENCH === '1') test('entry round trip timings',t => {
  const {view,el} = inspector(t);
  const a = {id:'a'}, b = {id:'b'};
  view.draw(a);
  el.scrollTop = 725;
  function batch() {
    const started = performance.now();
    for (let i = 0; i < 10000; ++i) {
      view.leave();
      view.draw(b);
      el.scrollTop = 140;
      view.leave();
      view.draw(a);
    }
    assert.equal(el.scrollTop,725);
    return (performance.now()-started)*100;
  }
  for (let i = 0; i < 3; ++i) batch();
  const ns = Array.from({length:31},batch).sort((a,b) => a-b);
  console.log('Entry round trip ns',JSON.stringify(ns.map(Math.round)));
});
