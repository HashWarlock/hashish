// Read the expected transitions from the four idle/session cases.
// Pi's suite supplies the checks. A small page adapter records what
// it asks to see. The V host and an independent OS probe replay them.
import assert from 'node:assert/strict';
import {evaluate,save,source} from './lib-pinned-roam.mjs';

const suite=source('plugins/mcp/test/files-page.test.ts');
const start=suite.lastIndexOf('for (const [form, viewport] of');
const end=suite.lastIndexOf('});');
assert.ok(start>0&&end>start);
const stopped=source('plugins/mcp/messages.ts').match(/filesStopped: "(.+?)",/)?.[1];
assert.ok(stopped);
const tests=[],cases=[];
function filesWorld(viewport,config,{started=true}={}){
  const steps=[];
  cases.push({viewport,steps});
  let running=started;
  return {
    steps,
    start(){assert.ok(!running);running=true},
    stop(){assert.ok(running);running=false},
    running(){return running},
    close(){}
  };
}
evaluate(suite.slice(start,end),{
  it:(title,body)=>tests.push(body),DESKTOP:'desktop',PHONE:'phone',
  assert,filesWorld,fake:()=>({}),openFromSettings:(_,depth)=>assert.equal(depth,2),
  textOf:()=>stopped,noErrors(){},
  async shows(w,selector){
    const live=selector==='[data-mcp-file-server="fake"] [data-mcp-status="connected"]';
    assert.ok(live||selector==='[data-mcp-files-state="filesStopped"]');
    assert.equal(await w.running(),live);
    w.steps.push({report:live?'known':'missing',processes:live?1:0});
  }
});
assert.equal(tests.length,4);
for(const test of tests)await test();
const views=['desktop','phone'].map(viewport=>{
  const [start,stop]=cases.filter(c=>c.viewport===viewport);
  assert.deepEqual(start.steps.map(x=>x.processes),[0,1]);
  assert.deepEqual(stop.steps.map(x=>x.processes),[1,0]);
  // Join the two traces at their common live state.
  assert.deepEqual(start.steps[1],stop.steps[0]);
  return {viewport,steps:[...start.steps,stop.steps[1]]};
});
save('internal/mcpclient/testdata/pi-mcp-file-view.json',{views});
console.log('Pi MCP file view: 4 idle and last-holder assertions, 2 lifecycle traces.');
