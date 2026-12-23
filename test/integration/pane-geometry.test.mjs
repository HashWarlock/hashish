import assert from 'node:assert/strict';
import test from 'node:test';

await import('../../hashish/internal/canvas/tiling.js');
const engine = globalThis.VroomPanes;

// Keep the original DOM implementation's arithmetic as a regression oracle.
const snap = value => Math.min(90, Math.max(10, Math.round(value / 5) * 5));

test('pane dividers snap half steps upward and keep the grab offset', () => {
  for (let eighths = -800; eighths <= 1600; eighths++) {
    const proposal = eighths / 8;
    assert.equal(engine.clamp_ratio(proposal), snap(proposal));
  }
  for (const proposal of [-Infinity, -Number.MAX_VALUE, 37.49999999999999, 37.5, 37.50000000000001,
    Number.MAX_VALUE, Infinity]) {
    assert.equal(engine.clamp_ratio(proposal), snap(proposal));
  }
  assert.equal(engine.clamp_ratio(NaN), 50);
  for (let ratio = 10; ratio <= 90; ratio += 5) {
    for (const span of [0.5, 124, 397.125, 512, 901.25]) {
      for (const offset of [-span, -span / 40, -0.25, 0, 0.25, span / 40, span]) {
        assert.equal(engine.resize_ratio(ratio, offset, span), snap(ratio + 100 * offset / span));
      }
    }
    // A hidden view can lose its measurable width during a pointer gesture.
    for (const span of [0, -1, NaN]) assert.equal(engine.resize_ratio(ratio, 19, span), ratio);
    assert.equal(engine.resize_ratio(ratio, NaN, 440), ratio);
  }
});

test('divider keyboard commands respect axis, modifiers, balance and both limits', () => {
  for (const axis of [1, 2]) {
    const decrement = axis === 1 ? 1 : 3;
    for (let ratio = 10; ratio <= 90; ratio += 5) {
      for (const shift of [false, true]) {
        const step = shift ? 10 : 5;
        const commands = new Map([
          [decrement, snap(ratio - step)], [decrement + 1, snap(ratio + step)],
          [5, 10], [6, 90], [7, 50],
        ]);
        for (let key = 0; key <= 8; key++) {
          assert.equal(engine.divider_key(axis, key, shift, ratio), commands.get(key) ?? 0);
        }
      }
    }
  }
  // Shift+Left at the minimum is a handled key, even though the pane stays put.
  assert.equal(engine.divider_key(1, 1, true, 10), 10);
  assert.equal(engine.divider_key(0, 5, false, 50), 0);
  assert.equal(engine.divider_key(3, 7, false, 50), 0);
});

function box([left, top, width, height]) {
  return {left, top, width, height, right: left + width, bottom: top + height};
}

function expectedScore(direction, origin, target) {
  const a = box(origin), b = box(target);
  const primary = [0, a.left - b.right, b.left - a.right, a.top - b.bottom, b.top - a.bottom][direction];
  if (primary < -1) return -1;
  const horizontal = direction <= 2;
  const gap = horizontal ? Math.max(0, b.top - a.bottom, a.top - b.bottom)
    : Math.max(0, b.left - a.right, a.left - b.right);
  const offset = horizontal ? Math.abs(b.top + b.height / 2 - a.top - a.height / 2)
    : Math.abs(b.left + b.width / 2 - a.left - a.width / 2);
  // The old score can be as low as -1. Valid V scores start at zero.
  return gap * 8 + primary + offset / 4 + 1;
}

test('directional focus matches the previous ranking for uneven and fractional panes', () => {
  for (const origin of [[0, 0, 124, 114], [40.125, -223.75, 129.5, 512], [-400, 520.75, 481, 175.125]]) {
    for (const left of [-600, -124, 0, 112.5, 123, 151.125, 680]) {
      for (const top of [-511, -114, 0, 113, 183.25, 707.5]) {
        for (const [width, height] of [[124, 114], [267.125, 203.75], [1024, 510]]) {
          const target = [left, top, width, height];
          for (const direction of [1, 2, 3, 4]) {
            assert.equal(engine.navigation_score(direction, ...origin, ...target),
              expectedScore(direction, origin, target));
          }
        }
      }
    }
  }
});

test('focus accepts a one-pixel overlap and prefers the closer aligned neighbor', () => {
  const origin = [100, 100, 124, 114];
  const score = target => engine.navigation_score(2, ...origin, ...target);
  assert.equal(score([223, 100, 124, 114]), 0);
  assert.ok(score([222.99, 100, 124, 114]) < 0);
  assert.ok(score(origin) < 0);
  assert.ok(score([296, 100, 124, 114]) < score([236, 245, 124, 114]));
  assert.ok(score([236, 100, 124, 114]) < score([236, 70, 124, 114]));
  for (const invalid of [0, 5, 7]) {
    assert.ok(engine.navigation_score(invalid, ...origin, 236, 100, 124, 114) < 0);
  }
});

test('nested panes reserve one divider per split and grid sizes wrap', () => {
  const combine = (axis, first, second) => [
    engine.pane_minimum(axis, 1, first[0], second[0]),
    engine.pane_minimum(axis, 2, first[1], second[1]),
  ];
  const leaf = [124, 114];
  const columns = combine(1, leaf, leaf);
  const rows = combine(2, leaf, leaf);
  assert.deepEqual(columns, [260, 114]);
  assert.deepEqual(rows, [124, 240]);
  assert.deepEqual(combine(1, rows, columns), [396, 240]);
  assert.deepEqual(combine(2, rows, columns), [260, 366]);
  assert.deepEqual([0, 1, 2, 3, 4].map(size => engine.pane_size_next(size)), [0, 2, 3, 1, 0]);
});
