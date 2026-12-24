import assert from 'node:assert/strict';
import test from 'node:test';

await import('../../hashish/internal/canvas/tiling.js');
const engine = globalThis.VroomPanes;

test('composer leaves input methods and consumed keys alone across all modifier combinations', () => {
  for (let bits = 0; bits < 256; bits++) {
    const [enter,ctrl,meta,shift,alt,repeat,composing,prevented] =
      Array.from({length:8}, (_, i) => Boolean(bits & (1 << i)));
    for (const code of [0,13,229]) {
      const available = !composing && !prevented && code !== 229;
      assert.equal(!!engine.key_available(composing,code,prevented),available);
      const send = available && enter && (ctrl || meta) && !(ctrl && meta) && !shift && !alt;
      const actual = engine.composer_key(enter,ctrl,meta,shift,alt,repeat,composing,code,prevented);
      assert.equal(actual,send ? (repeat ? 1 : 2) : 0,'flags ' + bits + ', key code ' + code);
    }
  }
});

test('the V composer distinguishes an omitted note from whitespace and enforces byte limits', () => {
  for (const optional of [true,false]) {
    assert.equal(engine.composer_input(optional,false,0),optional ? 1 : 0);
    for (const bytes of [-1,0,1,4095,4096,4097,2147483647]) {
      assert.equal(engine.composer_input(optional,true,bytes),bytes > 0 && bytes <= 4096 ? 2 : 0);
      if (bytes !== 0) assert.equal(engine.composer_input(optional,false,bytes),0);
    }
  }
});
