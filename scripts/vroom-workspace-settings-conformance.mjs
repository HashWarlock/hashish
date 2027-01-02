// Pi workspace Settings components and test bodies. The test document is
// isolated from the network and uses only synthetic people and workspaces.
import assert from 'node:assert/strict';
import {renderCases,source} from './lib-pinned-react.mjs';
import {routeSource} from './lib-pinned-page.mjs';
import {save} from './lib-pinned-roam.mjs';
const file=(name,start,end)=>source('plugins/things/'+name,start,end);
const lib=(name,start,end)=>source('src/things/'+name+'.ts',start,end);
const scoped=(names,code)=>'const {'+names+'}=(()=>{\n'+code+'\nreturn {'+names+'}})();';
const tests=[
  ['workspace-settings.stand-ins.test.tsx','const pi = ids.workspace('],
  ['settings-rows.stand-ins.test.tsx','const project = ids.workspace('],
  ['settings-manage.test.ts','describe('],
  ['settings-opens-with.test.ts','describe('],
  ['settings-opens-inert.test.ts','describe('],
  ['settings-opens-inert.stand-ins.test.tsx','const a = ids.workspace(']
];
const fragment=[
  scoped('targetPath,routeOf,homePath',routeSource),
  scoped('useDecided',lib('page-view','function isPathOf(')),
  file('page-view.tsx','export function PageViewPart('),
  lib('fold','export function foldName('),
  lib('kind-groups','export function kindGrouping(','export function useKindGrouping('),
  lib('override-state','const applies ='),
  lib('makes','export function mayMake(','/** A workspace kind'),
  lib('thing-page','export function workspaceFaceOf(','export function useThingFaces('),
  lib('app-order','export function pickApp('),
  lib('use-opens-with','const DEFAULT_FACE'),
  file('page-messages.ts','const UNTIL'),
  file('row-sheet.tsx','export function SmallSheet('),
  file('opens-with-choice.tsx','function sameChoice('),
  file('rows.tsx','export function FoldRow(','export function SearchField('),
  scoped('useSheetActions',file('row-actions.ts','export function useSheetActions(')),
  scoped('ThingRowSheet,ThingRowMenu',file('thing-row-sheet.tsx','export function useThingRowNote(')),
  scoped('WorkspaceSettings,WorkspaceSettingsPaneView,HereRowsView,KindGroups',file('workspace-settings.tsx','export function WorkspaceSettings(')),
  file('settings-view.tsx','export function Settings('),
  ...tests.map(([name,start])=>'\n{\n'+file('test/'+name,start)+'\n}\n')
].join('\n');
const result=await renderCases('pi-workspace-settings.tsx',fragment);
assert.equal(result.guests.length,4);
assert.equal(result.checks.length,20);
assert.deepEqual(result.guests.map(g=>g.kind),['app','unavailable','app','unavailable']);
assert.equal(result.menus.length,96);
assert.equal(result.actions.length,192);
assert.equal(result.options.length,24);
assert.equal(result.layouts.length,6);
save('internal/roomregistry/testdata/pi-workspace-settings.json',result);
console.log('PASS',result.checks.length,'Pi workspace callbacks,',result.menus.length,'menus,',
  result.actions.length,'row grants,',result.options.length,'opener lists,',result.layouts.length,'layouts and',result.guests.length,'guest routes');
