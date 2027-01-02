// Pinned settings code and assertions in isolated Chromium. Host grants,
// scheduling, the dropdown primitive and the phone shell are local doubles.
import assert from 'node:assert/strict';
import {source,renderCases} from './lib-pinned-react.mjs';
import {save} from './lib-pinned-roam.mjs';

const plugin='plugins/context/',harness='plugins/harness/';
const fragment=`
${source(harness+'tool-switches.ts','export const MANAGE =',';')};
${source(plugin+'contract.ts','export const CONTEXT_TOOLS =',';')};
${source(plugin+'contract.ts','export const DEFAULT_SEARCH_LIMIT =',';')};
${source('src/api/v1/web/action.ts','export function useAction(')}
const ManageRow=(()=>{
  ${source(harness+'messages.ts','export const messages =')}
  ${source(harness+'manage-row.tsx','export function ManageRow(')}
  return ManageRow;
})();
${source('plugins/things/rows.tsx','export function PickRow<','/** A wide viewport')}
${source(harness+'limit-row.tsx','export function LimitRow(')}
${source(plugin+'messages.ts','export const messages =')}
${source(plugin+'switches.tsx','const LABELS =')}
${source(plugin+'test/switches.stand-ins.test.tsx','const pi = ids.workspace(')}
${source(plugin+'test/search-limit.test.ts','it(\n')}
`;
const cases=await renderCases('context-panel-frame.tsx',fragment);
assert.equal(cases.length,7);
assert.equal(cases.filter(c=>c.phone).length,1);
save('internal/roomcontext/testdata/pi-context-panel.json',{cases});
console.log('Pi context settings',cases.length,'page tests,',cases.flatMap(x=>x.steps).length,'observations');
