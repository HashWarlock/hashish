import assert from 'node:assert/strict';
import test from 'node:test';

await import('../../hashish/internal/canvas/tiling.js');
const engine = globalThis.VroomPanes;

test('map layout keeps three products staggered and other counts in a square grid', () => {
  for (let count = 1; count <= 100; count++) {
    const cols = Math.ceil(Math.sqrt(count));
    for (let i = 0; i < count; i++) {
      const point = count === 3 ? [[0, 0], [420, 160], [36, 320]][i]
        : [(i % cols) * 400, Math.floor(i / cols) * 280];
      assert.deepEqual([1, 2].map(axis => engine.map_initial(i, count, axis)), point);
    }
  }
});

test('map moves and tray drops round ties upward and respect persistent coordinate limits', () => {
  const bound = n => Math.max(-100000, Math.min(100000, Math.round(n))) || 0;
  for (const n of [-1e8, -99999.5, -13.51, -10.5, -0.5, 0, 0.49999, 0.5, 3.5, 99999.6, 1e8]) {
    assert.equal(engine.map_bound(n), bound(n));
    assert.equal(engine.map_drag(4, n, 0.5, 18, 10, false), bound(4 + 2 * n));
    assert.equal(engine.map_drag(4, 12, 0.5, n, 10, true), bound(n - 10));
    for (const shift of [false, true]) {
      const step = shift ? 50 : 10;
      for (const [key, dx, dy] of [[1, -1, 0], [2, 1, 0], [3, 0, -1], [4, 0, 1]]) {
        assert.equal(engine.map_nudge(n, key, 1, shift), bound(n + dx * step));
        assert.equal(engine.map_nudge(n, key, 2, shift), bound(n + dy * step));
      }
    }
  }
});

test('zoom anchors the cursor and fit can show very distant products', () => {
  for (const amount of [-1, 0.01, 0.1, 0.8, 1.1, 2, 4]) {
    const scale = engine.map_scale(amount);
    assert.equal(scale, Math.min(2, Math.max(0.1, amount)));
    const world = engine.map_world(205, -108, 0.5);
    assert.equal(world, 626);
    const origin = engine.map_origin(205, world, scale);
    assert.ok(Math.abs(engine.map_world(205, origin, scale) - world) < 1e-10);
  }
  for (const width of [80, 360, 700, 701, 1440]) {
    for (const [height, w, h] of [[900, 1000, 300], [230, 200, 340], [560, 1e5, 2e5], [780, 100, 100]]) {
      const x = Math.max(100, width - (width > 700 ? 124 : 44)) / w;
      assert.equal(engine.map_fit(width, height, w, h), Math.min(1, x, Math.max(100, height - 184) / h));
    }
  }
});

test('product details panel chooses the outer margin and stays within viewport insets', () => {
  for (const viewport of [240, 640, 1220]) {
    for (const start of [-100, 0, 333, 400, 680, 1300]) {
      const end = start + 200, space = viewport - end;
      const after = Math.min(start, space) >= 333 ? start > space : start < space;
      const inset = n => Math.max(10, Math.min(viewport - 310, n));
      assert.equal(engine.map_panel(1, start, end, viewport, 300), inset(after ? end + 23 : start - 323));
      assert.equal(engine.map_panel(2, start, end, viewport, 300), inset(start - 50));
    }
  }
});

test('connectors pick facing ports for stacked and crossing cards and cap the curve', () => {
  for (const dx of [-1000, -600, -125, 0, 124, 125, 126, 500, 3000]) {
    for (const dy of [-1000, -500, -100, 0, 100, 430, 2000]) {
      const horizontal = Math.abs(dx) > Math.abs(dy) * 1.25;
      const side = horizontal ? dx > 0 ? 2 : 1 : dy > 0 ? 4 : 3;
      const distance = horizontal ? Math.abs(dx) - 300 : Math.abs(dy) - 180;
      assert.equal(engine.map_side(dx, dy), side);
      assert.equal(engine.map_reach(dx, dy, 300, 180), Math.max(44, Math.min(260, distance * 0.52)));
    }
  }
});

test('pointer routing preserves priority, read-only inspection and active link selection', () => {
  for (const tool of [1, 2, 3, 4]) {
    for (let bits = 0; bits < 256; bits++) {
      const flags = Array.from({length: 8}, (_, i) => !!(bits & (1 << i)));
      const [editable, source, tray, viewport, card, port, body, control] = flags;
      let gesture = 0;
      if (tray && editable) gesture = 1;
      else if (viewport && (tool === 2 || (!card && !control))) gesture = 2;
      else if (port || (body && tool === 3)) gesture = 3;
      else if (body && tool === 1 && !source) gesture = editable ? 4 : 5;
      assert.equal(engine.map_gesture(tool, ...flags), gesture);
    }
  }
});
