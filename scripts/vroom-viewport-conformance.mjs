// Run Pi's unchanged Chrome callbacks directly against the shipped V module
// and its DOM/storage adapter, including the upstream fake clock and boxes.
import assert from 'node:assert/strict';
import {mock} from 'node:test';
import {source,evaluate} from './lib-pinned-roam.mjs';
import '../hashish/internal/canvas/viewport.js';

const viewport = globalThis.VroomViewport;
assert.equal(viewport.quietMs,500);
const ns = 'pi.chrome';
const keys = ['Element','ResizeObserver','MutationObserver','requestAnimationFrame',
  'cancelAnimationFrame','getComputedStyle'];
const descriptors = keys.map(key => Object.getOwnPropertyDescriptor(globalThis,key));

for (const [suite,count] of [['restore',26],['entry-positions',7],['scrollers',2]]) {
  const cases = [],before = [],after = [];
  evaluate(source('plugins/chrome/test/' + suite + '.test.ts'),{
    it:(name,run) => cases.push({name,run}),describe:(_,fn) => fn(),
    beforeEach:fn => before.push(fn),afterEach:fn => after.push(fn),assert,mock,
    restore:viewport.restore,QUIET_MS:viewport.quietMs,
    EntryPositions:class extends viewport.EntryPositions {constructor(s) {super(s,ns)}},
    scrollerRecord:s => viewport.scrollerRecord(s,ns),chromePlugin:{id:t => ns + '.' + t},
  });
  assert.equal(cases.length,count);
  for (const {name,run} of cases) {
    try {
      for (const fn of before) await fn();
      await run();
    } catch (error) {
      throw new Error(suite + ' / ' + name,{cause:error});
    } finally {
      for (const fn of after) await fn();
      keys.forEach((key,i) => {
        if (descriptors[i]) Object.defineProperty(globalThis,key,descriptors[i]);
        else delete globalThis[key];
      });
    }
  }
  console.log('PASS',suite,cases.length,'pinned callbacks');
}

await import('../test/integration/viewport.mjs');
