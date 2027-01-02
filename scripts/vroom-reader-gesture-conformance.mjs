// Run the upstream callback bodies against the shipped V gesture machine.
// The fake clock and frame scheduler are supplied by the pinned test.
import assert from 'node:assert/strict';
import {evaluate,source} from './lib-pinned-roam.mjs';
import '../hashish/internal/canvas/reader.js';

const {ScrollGesture,settleMs} = globalThis.VroomReader;
const reference = evaluate(source('plugins/transcript/list/gesture.ts'),{},'({SETTLE_MS,HELD_BACK_MS})');
assert.equal(settleMs,reference.SETTLE_MS);
const tests = [];
evaluate(source('plugins/transcript/test/gesture.test.ts'),{
  ScrollGesture,SETTLE_MS:settleMs,assert,
  describe:(_,run) => run(),it:(name,run) => tests.push({name,run}),
});
assert.equal(tests.length,6);
for (const {name,run} of tests) {
  try { await run() }
  catch (error) { throw new Error(name,{cause:error}) }
}
console.log('PASS',tests.length,'pinned gesture callbacks');

// Compare event order and clock ownership over mixed input. Simulate late
// delivery independently from the number of pending timers and frames.
function replay(Gesture) {
  let now = 0, moving = false, settled = 0, id = 0;
  const queue = new Map(), frames = new Map(), observations = [];
  const frame = fn => { const key = ++id; frames.set(key,fn); return () => frames.delete(key) };
  const timer = (fn,delay) => { const key = ++id; queue.set(key,{fn,due:now+delay}); return key };
  const saved = [globalThis.setTimeout,globalThis.clearTimeout];
  try {
    globalThis.setTimeout = timer;
    globalThis.clearTimeout = key => queue.delete(key);
    const gesture = new Gesture(() => settled++,() => moving,{now:() => now,frame});
    function advance(delta) {
      now += delta;
      for (const [key,{fn,due}] of [...queue]) if (due <= now && queue.delete(key)) fn();
      for (const [key,fn] of [...frames]) if (frames.delete(key)) fn();
    }
    function step(event) {
      if (typeof event === 'number') advance(event);
      else if (event === 'movement') moving = !moving;
      else gesture[event]();
      assert.ok(queue.size + frames.size <= 1);
      observations.push([gesture.active,gesture.pressed,settled,queue.size,frames.size]);
    }
    for (const lapse of [reference.HELD_BACK_MS,reference.HELD_BACK_MS+1]) {
      for (const event of ['wheel',settleMs+lapse,16,16,'press','scrolled','lift',settleMs,lapse,16,'rested']) step(event);
    }
    const events = ['press','lift','scrolled','wheel','rested','movement',16,50,51,150,201,'dispose'];
    let seed = 51;
    for (let j=0;j<2000;j++) {
      seed = (Math.imul(seed,1664525) + 1013904223) >>> 0;
      step(events[(seed >>> 12) % events.length]);
    }
    step('dispose');
    assert.equal(queue.size + frames.size,0);
    return observations;
  } finally {
    [globalThis.setTimeout,globalThis.clearTimeout] = saved;
  }
}

const PiGesture = evaluate(source('plugins/transcript/list/gesture.ts'),{},'ScrollGesture');
const actual = replay(ScrollGesture);
assert.deepEqual(actual,replay(PiGesture));
console.log('PASS',actual.length,'input, timer and frame observations');
