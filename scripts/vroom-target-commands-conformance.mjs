// Exercise the pinned commands, sheets, localization, destination and
// route functions. The isolated React host supplies grants and effects.
import assert from 'node:assert/strict';
import {renderCases,source} from './lib-pinned-react.mjs';
import {routeSource} from './lib-pinned-page.mjs';
import {save} from './lib-pinned-roam.mjs';

const plugin='plugins/things/',lib='src/things/';
const fragment=[
  'const {homePath,atPath}=(()=>{',routeSource,'return {homePath,atPath}})();',
  'const arrival=(()=>{',source(lib+'destination.ts','export function arrivalAt('),'return arrivalAt})();',
  source(lib+'target-key.ts','export function targetKey('),
  source(lib+'rungs.ts','export const RUNGS','/** A rung'),
  source(lib+'public-href.ts','export function usePublicHref('),
  source(plugin+'page-messages.ts','const UNTIL'),
  source(plugin+'invite-dialog.tsx','export const LINK_VALID_MS','/** How many times'),
  source(plugin+'target-commands.tsx','export const CopyLink:'),
  source(plugin+'link-rows.tsx','export function LinkRows('),
  source(plugin+'make-group.tsx','export function MakeGroup('),
  source(plugin+'settings-up.tsx','export function SettingsUp('),
  ...['target-commands','link-rows','make-group'].flatMap(file=>[
    '{',source(plugin+'test/'+file+'.test.tsx',file==='target-commands'?'const PI = ids.workspace(':'const pi = ids.workspace('),'}'
  ]),
].join('\n');
const result=await renderCases('pi-target-commands.tsx',fragment);
assert.equal(result.checks.length,17);
assert.equal(result.menus.length,60);
assert.equal(result.offers.length,8);
assert.equal(result.groups.length,3);
assert.ok(!JSON.stringify(result).includes('invite#'));
save('internal/roomregistry/testdata/pi-page-commands.json',result);
console.log('PASS',result.checks.length,'Pi callbacks,',result.menus.length,'menus,',result.offers.length,
  'role offers,',result.groups.length,'group outcomes,',result.lists.length,'invite lists and',result.up.length,'settings links');
