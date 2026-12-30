// Pinned Pi components and test bodies, run inside a network-isolated
// React host. Compare the actual DOM outcomes with V's Wasm decisions.
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {renderCases,source} from './lib-pinned-react.mjs';
import {routeSource} from './lib-pinned-page.mjs';
import {save} from './lib-pinned-roam.mjs';

const p='plugins/things/',lib='src/things/';
const file=(name,start,end)=>source(p+name,start,end);
const suites=[
  ['title-in-place','function Dialog('],
  ['title-scope','const pi = ids.workspace('],
  ['picker-shell','function shows('],
  ['sheet-frame','const Save: Command'],
  ['row-sheet','let after: boolean'],
  ['confirm-popover','let ran = 0'],
  ['thing-settings','const pi = ids.workspace('],
  ['settings-back.stand-ins','const pi = ids.workspace(']
];
const fragment=[
  readFileSync(new URL('../hashish/internal/canvas/sheets.js',import.meta.url),'utf8'),
  'const {homePath,atPath,routeOf,targetPath}=(()=>{',routeSource,'return {homePath,atPath,routeOf,targetPath}})();',
  'const arrival=(()=>{',source(lib+'destination.ts','export function arrivalAt('),'return arrivalAt})();',
  'const resolveAt=(()=>{',source(lib+'app-order.ts','export function pickApp('),'return arrivalOf})();',
  source(lib+'target-key.ts','export function targetKey('),
  source(lib+'locate.ts','export function locatedThing('),
  source(lib+'workspace.ts','export const NAME_MAX',';')+';',
  file('page-messages.ts','const UNTIL'),
  file('title-scope.ts','export const ThingTitleScope'),
  file('title-in-place.tsx','export function TitleInPlace('),
  file('thing-title.tsx','export function Name(','/** A hold'),
  file('row-sheet.tsx','export function SmallSheet('),
  file('sheet-frame.tsx','export function FramedSheet('),
  file('picker-shell.tsx','export function PickerShell('),
  file('confirm-popover.tsx','export function ConfirmPopover('),
  file('settings-up.tsx','export function SettingsUp('),
  file('thing-settings.tsx','export function ThingSettings('),
  ...suites.flatMap(([name,start])=>['{',file('test/'+name+'.test.tsx',start),'}'])
].join('\n');
const result=await renderCases('pi-page-sheets.tsx',fragment);
assert.equal(result.checks.length,28);
assert.equal(result.menus.length,64);
assert.equal(result.paths.length,3);
assert.equal(result.titles.length,8);
assert.equal(result.forms.length,6);
assert.equal(result.events.length,19);
assert.equal(result.focus.length,4);
save('internal/roomregistry/testdata/pi-page-sheets.json',result);
console.log('PASS',result.checks.length,'Pi callbacks,',result.menus.length,'Settings menus,',
  result.paths.length,'Settings routes,',result.titles.length,'title edits,',result.forms.length,'picker changes and',
  result.events.length,'dismissals,',result.focus.length,'focus checks');
