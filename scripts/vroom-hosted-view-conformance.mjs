// Pi components and the test callbacks execute in a blank network-isolated
// browser. Only registered components, Locate, grants and command storage
// are supplied by the test host.
import assert from 'node:assert/strict';
import {renderCases,source} from './lib-pinned-react.mjs';
import {save} from './lib-pinned-roam.mjs';

const lib='src/things/', plugin='plugins/things/';
const fragment=[
  source(lib+'target-key.ts','export function targetKey('),
  source(lib+'hosted-route.ts','const CurrentContext'),
  source(lib+'locate.ts','export function locatedThing('),
  source(lib+'thing-part.ts','export function ThingPart(','/** What `KindMake`'),
  source(lib+'view-order.ts','export function orderWorkspace('),
  source(plugin+'hosted-view.tsx','export function HostedViewPart('),
  source(plugin+'page-view.tsx','export function PageViewPart('),
  '{',source(plugin+'test/hosted-view.test.tsx','const pi = ids.workspace('),'}',
  '{',source(plugin+'test/thing-part.stand-ins.test.tsx','const pi = ids.workspace('),'}',
].join('\n');
const result=await renderCases('pi-hosted-view.tsx',fragment);
assert.equal(result.checks.length,8);
assert.equal(result.tabs.length,48);
assert.equal(result.parts.length,24);
assert.deepEqual(result.corrections,[0,1,1]);
assert.deepEqual(result.renders,[1,1,2]);
save('internal/roomregistry/testdata/pi-hosted-view.json',result);
console.log('PASS',result.checks.length,'Pi callbacks,',result.tabs.length,'tabs,',result.parts.length,
  'embedded parts, app memoization and deferred correction');
