import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';

await import('../../hashish/internal/canvas/tiling.js');
const engine = globalThis.VroomPanes;
const fixture = JSON.parse(readFileSync(new URL(
  '../../hashish/internal/durable/testdata/pi-scroll.json',import.meta.url)));
const pin = JSON.parse(readFileSync(new URL('../../docs/vroom/upstream.json',import.meta.url)));
assert.equal(fixture.revision,pin.revision);

// Each sample is a single transition. Coordinates can be fractional,
// negative in reversed lists, or zero even for an app-originated write.
const events = ['scroll','up','lifted'];
const outcomes = ['hold','follow','pin'];
assert.equal(fixture.cases.length,48);
for (const [code,event] of events.entries()) {
  test('V transcript '+event+' matches pinned Roam follow decisions',()=>{
    const cases = fixture.cases.filter(t=>t.event===event);
    assert.equal(cases.length,[37,6,5][code]);
    for (const t of cases) {
      assert.equal(t.startTop,t.reversed?t.client-t.height:0,t.name);
      assert.equal(t.endTop,t.reversed?0:t.height-t.client,t.name);
      assert.equal(t.fromEnd,t.endTop-t.top,t.name);
      assert.ok(outcomes.includes(t.expected),t.name);
      const actual = engine.transcript_scroll(code,t.follow,t.height,t.client,
        t.top,t.last,t.reversed,t.gesture,t.programmatic??NaN,t.pinnedFrom??NaN);
      assert.equal(outcomes[actual],t.expected,t.name);
    }
  });
}

test('a paused transcript grows at most one page and discards invalid or reset anchors',()=>{
  const end=engine.transcript_end;
  assert.equal(end(51,50,30,50,20,false),51);
  assert.equal(end(90,50,30,50,20,false),70);
  assert.equal(end(90,70,30,70,20,false),70);
  assert.equal(end(90,70,15,70,20,false),70);
  assert.equal(end(90,70,15,35,20,false),35);
  assert.equal(end(90,70,15,35,20,true),90);
  for (const [first,limit,size] of [[-1,35,20],[16,16,20],[3,72,20],[15,35,0]]) {
    assert.equal(end(90,70,first,limit,size,false),90);
  }
  assert.equal(end(4,70,15,35,20,false),4);
});
