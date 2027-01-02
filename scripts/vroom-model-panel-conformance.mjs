// Render the pinned settings switches and run their page assertions.
import assert from 'node:assert/strict';
import {source,renderCases} from './lib-pinned-react.mjs';
import {save} from './lib-pinned-roam.mjs';

const model='plugins/model-tools/',harness='plugins/harness/';
const fragment=`
${source(harness+'tool-switches.ts','export const MANAGE =',';')};
${source(model+'contract.ts','export const MODEL_TOOLS =',';')};
${source('src/api/v1/web/action.ts','export function useAction(')}
const ManageRow=(()=>{
  ${source(harness+'messages.ts','export const messages =')}
  ${source(harness+'manage-row.tsx','export function ManageRow(')}
  return ManageRow;
})();
${source(model+'messages.ts','export const messages =')}
${source(model+'switches.tsx','const LABELS =')}
${source(model+'test/web.stand-ins.test.tsx','const pi = ids.workspace(')}
`;
const cases=await renderCases('model-panel-frame.tsx',fragment);
assert.equal(cases.length,4);
save('internal/roomplugins/testdata/pi-model-panel.json',{cases});
console.log('Pi model tools settings',cases.length,'page tests,',cases.flatMap(x=>x.snapshots).length,'observations');
