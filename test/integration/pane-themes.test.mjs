import assert from 'node:assert/strict';
import test from 'node:test';
import {readFileSync} from 'node:fs';
await import('../../hashish/internal/canvas/tiling.js');
const engine=globalThis.VroomPanes;
const word=name=>Math.max(0,engine.words.indexOf(name));

test('the built-in palettes match the pinned Chord selection for both color schemes',()=>{
  const fixture=JSON.parse(readFileSync(new URL('../../hashish/internal/chord/testdata/pi-themes.json',import.meta.url)));
  const ref=JSON.parse(readFileSync(new URL('../../docs/vroom/upstream.json',import.meta.url)));
  assert.equal(fixture.revision,ref.revision);
  const cases=fixture.active.filter(row=>row.themes.join(',')==='paper,midnight,grove');
  assert.equal(cases.length,8);
  for (const {pick,mode,expected} of cases) {
    const result=engine.active_theme(word(pick.light),word(pick.dark),mode==='dark');
    assert.equal(engine.words[result],expected);
    if (pick.light===null || pick.light==='grove') {
      const preference=word(pick.light===null?'system':'system-grove');
      assert.equal(engine.pane_theme(preference,mode==='dark'),result);
    }
  }
});
test('explicit themes stay fixed and cycling never stores an unknown preference',()=>{
  let current=word('paper');
  for(const name of ['paper','midnight','grove','system','system-grove']) {
    assert.equal(current,word(name));
    if (!name.startsWith('system')) for (const night of [true,false]) {
      assert.equal(engine.pane_theme(current,night),current);
    }
    current=engine.next_theme(current);
  }
  assert.equal(current,word('paper'));
  for(const invalid of [word('help'),0,999,-1]) assert.equal(engine.pane_theme(invalid,true),0);
});
