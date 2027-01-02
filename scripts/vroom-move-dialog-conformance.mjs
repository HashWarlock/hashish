// Pi's actual MoveDialog, move hooks, probe, options, labels and original
// browser callbacks, on a small in-memory directory. No live credentials.
import assert from 'node:assert/strict';
import {renderCases,source} from './lib-pinned-react.mjs';
import {save} from './lib-pinned-roam.mjs';
const file=(name,start,end)=>source('plugins/things/'+name,start,end);
const lib=(name,start,end)=>source('src/things/'+name+'.ts',start,end);
const fragment=[
  file('page-messages.ts','const UNTIL'),
  lib('fold','export function foldName('),
  lib('move-read','export async function moveFrom('),
  lib('move-options','export async function offersOf('),
  lib('use-move','export function useMove('),
  file('move-dialog.tsx','export function MoveDialog('),
  'function makeProbe(location){',
  source('test/plugins/move-probe/web.tsx','let runs = 0;').replace('default defineFacet','defineFacet'),
  'return MoveProbe;}',
  '{',source('test/plugins/move-probe/messages.ts','export const messages ='),
  source('test/plugins/move-probe/server.ts','defineFacet((host)'),'}',
  source('test/things/move-pick.ts','export async function pickDestination('),
  '{',file('test/move-dialog.stand-ins.test.tsx','const a = ids.workspace('),'}',
  '{',file('test/move-dialog.test.ts','const PLUGINS ='),'}'
].join('\n');
const data=await renderCases('pi-move-dialog.tsx',fragment);
assert.equal(data.callbacks.length,8);
assert.equal(data.traces.length,11);
assert.ok(data.traces.every(t=>t.steps.length>0));
save('internal/roomregistry/testdata/pi-move-dialog.json',data);
console.log('PASS',data.callbacks.length,'original Pi MoveDialog callbacks,',data.traces.length,
  'interaction traces and',data.traces.flatMap(x=>x.steps).length,'visible states');
