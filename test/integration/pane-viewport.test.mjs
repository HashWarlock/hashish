import assert from 'node:assert/strict';
import test from 'node:test';
import '../../hashish/internal/canvas/viewport.js';

const {EntryPositions,scrollerRecord,redraw,target} = globalThis.VroomViewport;

test('viewport redraw keeps the reader, preserves momentum or follows the end',() => {
  assert.equal(redraw(false,false,false),0);
  assert.equal(redraw(true,true,false),0);
  assert.equal(redraw(true,false,true),1);
  assert.equal(redraw(true,true,true),1);
  assert.equal(redraw(true,false,false),2);
  assert.equal(target(18.75,1,10,4,250),255.75);
});

test('invalid offsets and incomplete anchors cannot displace a valid entry',() => {
  const map = new Map();
  const storage = {getItem:key => map.get(key),setItem:(key,value) => map.set(key,value)};
  const positions = new EntryPositions(storage);
  const panes = scrollerRecord(storage);
  positions.set('__proto__',[0.25,-3.5,'ignored']);
  positions.set('__proto__',[Infinity,0]);
  assert.deepEqual(positions.get('__proto__'),[0.25,-3.5]);
  const good = [[[['SECTION','log',0]],16,32,false,[['row-5',5.5]]]];
  panes.set('page',good);
  for (const bad of [null,42,[[],0,0,'false',[]],[[],0,0,true,[['bad',NaN]]],
    [[['DIV','',1.5]],0,0,false,[]]]) {
    panes.set('page',[...good,bad]);
    assert.deepEqual(panes.get('page'),good);
  }
  assert.deepEqual([...map.keys()],['vroom.scroll','vroom.scrollers']);
  assert.equal(new EntryPositions(storage,'other').get('__proto__'),undefined);
});

test('no storage means no position shared between frames',() => {
  const first = new EntryPositions();
  first.set('A',[1,2]);
  first.move('A','B');
  assert.equal(first.get('A'),undefined);
  assert.deepEqual(first.get('B'),[1,2]);
  assert.equal(new EntryPositions().get('B'),undefined);
});
