import assert from 'node:assert/strict';
import test from 'node:test';

await import('../../hashish/internal/canvas/tiling.js');
const engine = globalThis.VroomPanes;

test('mobile panel navigation wraps in both directions at every supported tile count', () => {
  const index = engine.panel_index;
  for (let count = 1; count <= 48; count++) {
    for (let current = 0; current < count; current++) {
      const next = index(count,current,1), previous = index(count,current,-1);
      assert.equal(next,current === count-1 ? 0 : current+1);
      assert.equal(previous,current === 0 ? count-1 : current-1);
      assert.equal(index(count,next,-1),current);
      assert.equal(index(count,previous,1),current);
    }
    assert.equal(index(count,count,1),-1);
    assert.equal(index(count,-1,-1),-1);
  }
  for (const count of [-1,0,49,2147483647]) assert.equal(index(count,0,1),-1);
  for (const delta of [-2147483648,-2,0,2,2147483647]) assert.equal(index(3,0,delta),-1);
});

test('swipes require a deliberate horizontal gesture and select one adjacent panel', () => {
  const swipe = engine.panel_swipe;
  for (const [width,distance] of [[240,44],[320,48],[375,56.25],[390,58.5],[640,96],[900,96]]) {
    for (const direction of [-1,1]) {
      assert.equal(swipe(direction*(distance-0.01),0,width),0);
      assert.equal(swipe(direction*distance,0,width),-direction);
      for (const vertical of [-1,1]) {
        assert.equal(swipe(direction*120,vertical*80,width),-direction);
        assert.equal(swipe(direction*120,vertical*80.01,width),0);
        assert.equal(swipe(direction*120,vertical*120,width),0);
        assert.equal(swipe(0,vertical*160,width),0);
      }
    }
    assert.equal(engine.panel_index(3,2,swipe(-180,12,width)),0);
    assert.equal(engine.panel_index(3,0,swipe(180,-12,width)),2);
  }
  for (const invalid of [NaN,Infinity,-Infinity,Number.MAX_VALUE,-Number.MAX_VALUE]) {
    assert.equal(swipe(invalid,0,390),0);
    assert.equal(swipe(100,invalid,390),0);
    assert.equal(swipe(100,0,invalid),0);
  }
  for (const width of [-1,0]) assert.equal(swipe(100,0,width),0);
});

test('mobile shortcuts preserve text editing, browser history and IME composition', () => {
  // Only these combinations act. Empty or mistyped shortcuts stay with the browser.
  const shortcuts = [
    {plain:[1,2,3,4,5], shift:[4], alt:[6,7,8,9,10,11,12,13,14,15]},
    {plain:[5], shift:[], alt:[1,2,6,7,8,9,10,11,12,13,14,15]},
  ];
  for (let bits = 0; bits < 128; bits++) {
    const [ctrl,meta,shift,alt,repeat,composing,prevented] =
      Array.from({length:7}, (_, i) => Boolean(bits & (1 << i)));
    const chord = bits === 0 ? 'plain' : bits === 4 ? 'shift' : bits === 8 ? 'alt' : '';
    for (const code of [0,39,229]) {
      for (const target of [-1,0,1,2]) {
        for (const key of [-1,0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,2147483647]) {
          const allowed = code !== 229 && shortcuts[target]?.[chord]?.includes(key);
          const expected = allowed ? key>6 ? -(key-6) : key : 0;
          const actual = engine.mobile_key(key,target,ctrl,meta,shift,alt,repeat,composing,code,prevented,9);
          if (actual !== expected) assert.equal(actual,expected,JSON.stringify({bits,code,target,key}));
        }
      }
    }
  }
});

test('single mobile commands have numeric IDs and keep catalog names out of WebAssembly', () => {
  const {mobileWords, mobile_command:command} = engine;
  const actions = {previous:1, next:2, help:3, panels:4, map:5, initial:6, ready:7, back:1, matrix:5};
  assert.ok(Object.isFrozen(mobileWords));
  assert.deepEqual(mobileWords,['',...Object.keys(actions),'panel']);
  for (const [word,action] of Object.entries(actions)) {
    const id = mobileWords.indexOf(word);
    assert.equal(command(1,id),action);
    for (const length of [-1,0,2,3,300,2147483647]) assert.equal(command(length,id),0);
  }
  for (const id of [-1,0,mobileWords.length,2147483647]) assert.equal(command(1,id),0);
  // A product called Next remains reachable through the shared desktop grammar.
  const select = engine.words.indexOf('select');
  assert.equal(command(2,mobileWords.indexOf('select')),0);
  const plan = engine.pane_command(2,select,0,0,0,0,1);
  assert.equal(engine.words[plan & 255],'show');
  assert.equal((plan >>> 16) & 255,1);
});

test('mobile jumps use saved ordinals only with panel, slash or an Alt digit', () => {
  const {mobileWords, mobile_command:command, mobile_key:key} = engine;
  const panel = mobileWords.indexOf('panel');
  for (const count of [-1,0,...Array.from({length:48},(_,i)=>i+1),49,2147483647]) {
    for (let n=1;n<=49;n++) {
      const target = count<=48 && n<=count ? -n : 8;
      assert.equal(command(2,panel,false,n,count),target);
      assert.equal(command(1,0,true,n,count),target);
      assert.equal(command(1,0,false,n,count),0); // A bare number is a catalog name.
      assert.equal(command(2,0,true,n,count),0);
      assert.equal(command(3,panel,false,n,count),0);
      assert.equal(command(2,mobileWords.indexOf('panels'),false,n,count),0);
      if (n<=9) for (const editor of [0,1]) {
        assert.equal(key(6+n,editor,false,false,false,true,false,false,48+n,false,count),target);
      }
    }
  }
  for (const invalid of [-2147483648,-1,0]) {
    assert.equal(command(2,panel,false,invalid,48),0);
    assert.equal(command(1,0,true,invalid,48),0);
  }
});
