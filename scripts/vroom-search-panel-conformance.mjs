// Original message command, request hook, result rows and assertions.
// Only the command shell, hold provider and Elanor primitives are local.
import assert from 'node:assert/strict';
import {source,renderCases} from './lib-pinned-react.mjs';
import {save} from './lib-pinned-roam.mjs';

const plugin='plugins/search/';
const fragment=`
${source('src/things/lists.ts','export const QUERY_MAX =',';')};
${source('src/things/fold.ts','export function foldName(','/** Whether every word')}
${source('src/api/v1/web/action.ts','export function useAction(')}
${source(plugin+'messages.ts','export const messages =')}
${source(plugin+'message-query.ts','export function messageTerms(')}
${source(plugin+'message-search.ts','const PARAMS =')}
${source(plugin+'message-results.tsx','export function MessageResults(')}
${source(plugin+'web.tsx','const SearchMessages:').replace('default defineFacet','defineFacet')}
${source(plugin+'test/message-search.stand-ins.test.tsx','const PLACE =')}
`;
const cases=await renderCases('search-panel-frame.tsx',fragment);
assert.equal(cases.length,6);
save('internal/roomsearch/testdata/pi-search-panel.json',{cases});
console.log('Pi message command',cases.length,'Chromium callbacks,',cases.flatMap(c=>c.steps).length,'observations');
