// Run the pinned components and stand-in callback bodies on a synthetic
// browser host. Compare their decisions to the shipped Vroom UI module.
import assert from 'node:assert/strict';
import {source,renderCases} from './lib-pinned-react.mjs';
import '../hashish/internal/canvas/apps.js';

const original='plugins/things/test/app-cannot-show.stand-ins.test.tsx';
const fragment=[
  source('test/plugins/framing-host/link-base.ts','export const LINK_BASE','/** The window event'),
  source('test/page-tools.ts','export function pathTo','/**'),
  source('src/things/fold.ts','export function foldName'),
  source('plugins/chrome/switcher.ts','export function useSwitcherEntries'),
  source('plugins/chrome/app-tiles.tsx','export function AppTilesPart'),
  'const AppTiles=AppTilesPart;',
  source('plugins/things/app-cannot-show.tsx','export function AppCannotShowView'),
  '{',
  source(original,'const CANNOT','/** Pi >'),
  'let page; async function opened(address,viewport,own) { page=openPage(address+(own?"?app="+own.app:""),viewport); return page }',
  source(original,'function present('),
  '}',
  '{',
  source('plugins/chrome/test/app-tiles.test.tsx','const APPS ='),
  '}',
].join('\n');
const {names,fallbacks,searches,matches,listed,drawing}=await renderCases('pi-product-pages.tsx',fragment);
assert.equal(names.length,8);
assert.equal(fallbacks.length,48);
assert.equal(searches.length,6);
assert.equal(matches.length,66);
const v=globalThis.VroomPageOrder;
for(const {ready,pick,target,action,moves,tiles} of fallbacks) {
  const next=v.fallback(ready,pick,target);
  assert.equal(next,action,target+' '+pick);
  assert.deepEqual(moves,next>=2?['replace']:[]);
  const visible=listed.filter(([id,,shown=true])=>v.tile(ready,shown,id===drawing));
  assert.deepEqual(tiles,visible.map(([id])=>id));
}
for(const {entries,search} of searches)assert.equal(v.searchable(entries),search);
for(const {title,query,match} of matches)assert.equal(v.matches(title,query),match,title+' '+query);
console.log('PASS',names.length,'pinned Pi component callbacks on stand-ins,',fallbacks.length,
  'fallback and tile states,',searches.length,'menu sizes,',matches.length,'word searches');
