import assert from 'node:assert/strict';
import test from 'node:test';
import '../../hashish/internal/canvas/reader.js';

const {LiveRows,ScrollGesture,preview} = globalThis.VroomReader;

function scheduler() {
  const frames = [];
  return {frames, now:() => 0, frame:run => {
    const handle = {run,cancelled:false};
    frames.push(handle);
    return () => { handle.cancelled = true };
  }};
}

test('a burst of updates draws the latest row once per task',() => {
  const clock = scheduler(), rows = new LiveRows(clock), shown = [];
  for (let i = 0; i < 10000; i++) rows.publish('one',() => shown.push(i));
  rows.publish('two',() => shown.push('two'));
  assert.equal(clock.frames.length,1);
  clock.frames[0].run();
  clock.frames[0].run();
  assert.deepEqual(shown,[9999,'two']);
});

test('a late callback cannot drain the next room or the frame after a synchronous draw',() => {
  const clock = scheduler(), rows = new LiveRows(clock), shown = [];
  rows.publish('a',() => shown.push(1));
  rows.clear();
  rows.publish('a',() => shown.push(2));
  clock.frames[0].run();
  assert.deepEqual(shown,[]);
  rows.settle();
  rows.publish('a',() => shown.push(3));
  clock.frames[1].run();
  assert.deepEqual(shown,[2]);
  assert.ok(clock.frames.slice(0,2).every(x => x.cancelled));
  clock.frames[2].run();
  assert.deepEqual(shown,[2,3]);
});

test('replacing a room during an update retires the rest of its batch',() => {
  const clock = scheduler(), rows = new LiveRows(clock), shown = [];
  rows.publish('a',() => {
    rows.clear();
    rows.publish('a',() => shown.push('new'));
  });
  rows.publish('b',() => shown.push('old'));
  clock.frames[0].run();
  assert.deepEqual(shown,[]);
  clock.frames[1].run();
  assert.deepEqual(shown,['new']);
});

test('disposing a gesture invalidates even a frame already dispatched',(t) => {
  t.mock.timers.enable({apis:['setTimeout']});
  const clock = scheduler();
  const gesture = new ScrollGesture(() => assert.fail('retired gesture settled'),() => false,clock);
  gesture.wheel();
  t.mock.timers.tick(globalThis.VroomReader.settleMs);
  gesture.dispose();
  gesture.press();
  assert.ok(clock.frames[0].cancelled);
  clock.frames[0].run();
  assert.ok(gesture.pressed);
  gesture.dispose();
  assert.ok(!gesture.active);
});

test('only uncommitted running generations in the current room can publish previews',() => {
  for (let n = 0; n < 128; n++) {
    const [current,gen,live,done,text,before,after] = Array.from({length:7},(_,bit) => !!(n & (1 << bit)));
    const task = {kind:gen ? 'generation' : 'other', status:live ? 'running' : 'stopped',
      preview:text ? 'ok' : '', streamSteps:{before:before ? [1] : [],after:after ? [1] : []}};
    assert.equal(preview(current,task,done),current && gen && live && !done && (text || before || after));
  }
});

test('the shipped read cursor, receipt and resume decisions respect view boundaries',()=>{
  const {shown,dispatch,receipt,route}=globalThis.VroomReader;
  const counters=[-1,0,1,2,3,4,2147483647];
  let checked=0;
  for(let flags=0;flags<32;flags++){
    const [same,ready,online,pending,refused]=[1,2,4,8,16].map(bit=>!!(flags&bit));
    assert.equal(route(same,ready,online,pending,refused),
      !same||!ready||!online?0:pending&&refused?2:1);
    checked++;
    for(const previous of counters)for(const next of counters)
      for(const barrier of counters)for(const latest of counters){
        const advances=same&&ready&&previous>=0&&barrier>=0&&next>previous&&next>barrier&&next<=latest;
        assert.equal(shown(previous,next,barrier,latest,same,ready),advances?next:previous);
        const sends=advances&&online&&!pending&&!refused;
        assert.equal(!!dispatch(next,previous,barrier,latest,same,ready,online,pending,refused),sends);
        const accepted=same&&previous>0&&next>=previous&&next<=latest&&barrier>=0&&barrier<=3;
        assert.equal(!!receipt(previous,latest,next,barrier,same),accepted);
        checked+=3;
      }
  }
  assert.equal(checked,230528);
});
