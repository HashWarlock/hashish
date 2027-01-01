// Execute the pinned crash test's assertions with a controlled process
// observer. The V replay substitutes actual hosts and process trees.
import assert from 'node:assert/strict';
import {evaluate,save,source} from './lib-pinned-roam.mjs';

const file=source('plugins/mcp/test/file-kill.test.ts');
const offset=file.indexOf('describe("a worker killed hard"');
assert.ok(offset>0);

async function example(fault){
  const steps=[],tests=[];
  let launches=0,processes=[];
  evaluate(file.slice(offset),{
    assert,
    // Select the direct case. No Pi daemon is present in the V replay.
    process:{platform:'linux'},
    piEnvDaemons:()=>({}),
    describe:(_title,{skip},run)=>{assert.equal(skip,false);run()},
    it:(_title,{skip},run)=>{if(!skip)tests.push(run)},
    async worker(mode){
      assert.equal(mode,'node');
      launches++;
      processes=launches===1?[11,12]:fault==='reuse'?[12,13]:[13,14];
      return launches;
    },
    async alive(){return processes},
    async killHard(host){
      assert.equal(host,1);
      processes=fault==='orphan'?[12]:[];
    },
    async eventually(observe,accept){
      const current=await observe();
      assert.ok(accept(current),'Unexpected live process count');
      steps.push(current.length);
      return current;
    },
  });
  assert.equal(tests.length,1);
  await tests[0]();
  assert.equal(launches,2);
  return steps;
}

const counts=await example();
await assert.rejects(example('orphan'),/Unexpected live process count/);
await assert.rejects(example('reuse'),/only the next worker/);
save('internal/mcpclient/testdata/pi-mcp-lifetime.json',{counts,requireFresh:true});
console.log('MCP worker lifetime',counts.join(' -> '),'with fresh processes. Orphan and identity reuse rejected.');
