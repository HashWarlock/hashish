// Run the pinned Roam slot implementation with a synthetic Me signal and
// deterministic Storage. The declared slot code runs unchanged.
import {runSlotScenarios} from '../test/integration/slot-scenarios.mjs';
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo,mode]=process.argv.slice(2);
assert.ok(repo && process.argv.length===4 && ['--write','--check'].includes(mode));
const {revision,projects}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.equal(revision,'24110871cb139a4a4cfb77fcec32cc6ceb147708');
const git=(...args)=>execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'},
});
const root=revision+':apps/roam';
assert.equal(git('cat-file','-t',revision).trim(),'commit');
assert.equal(git('rev-parse','--verify',root).trim(),projects['apps/roam'].tree);
const source=git('cat-file','blob',root+'/src/api/v1/web/page-slot.ts');
const start=source.indexOf('export type SlotValue');
assert.ok(start>0);
const js=stripTypeScriptTypes(source.slice(start));
assert.doesNotMatch(js,/\bimport\s*[(.'"]|^\s*import\s/m);
const fixture='const Me={}, BACKGROUND_CONTEXT={}, withAbortSignal=x=>x, paramsKey=()=>"", heldStoreOf=host=>host;\n';
const pi=await import('data:text/javascript;base64,'+Buffer.from(fixture+js).toString('base64'));
function open(storage,clock) {
  let value,notify;
  const me={
    get value(){ if (!value) throw Error('Waiting for identity');return value; },
    watch:async()=>({start:fn=>{notify=fn;}}),
  };
  const slots=new pi.Slots({take:()=>({kind:'ok',ref:{me}})},storage,clock);
  return {
    handle:(...args)=>slots.handle(...args),
    async identify(person){
      await Promise.resolve();
      value=person===null?{kind:'anonymous'}:{kind:'person',person};
      await notify?.();
    },
  };
}
const define=(name,initial,stored)=>pi.definePageSlot(name,{initial,stored});
const cases=await runSlotScenarios({define,open});
const target=new URL('../hashish/internal/canvas/testdata/pi-page-slots.json',import.meta.url);
const out=JSON.stringify({revision,cases},null,2)+'\n';
if (mode==='--write') writeFileSync(target,out);
else assert.equal(readFileSync(target,'utf8').replaceAll('\r\n','\n'),out);
console.log(cases.length,'page slot scenarios,',cases.reduce((n,c)=>n+c.events.length,0),'observations');
