// Run Pi's listing loop and fake MCP responder at the reviewed revision.
// No sockets, workers or imports from the checkout are needed.
import assert from 'node:assert/strict';
import {evaluate,save,source} from './lib-pinned-roam.mjs';

const {respond,FIRST_TOOLS}=evaluate(source('plugins/mcp/test/fake-tools.ts'),{},'{respond,FIRST_TOOLS}');
const follow=evaluate(source('plugins/mcp/mcp-session.ts'),{
  awaitWithContext:async result=>await result
},'followTools');
const profiles=[
  ['prompts',undefined],['tools',undefined],['resources',{resources:{}}],
  ['empty',{}],['static',{tools:{}}],['mixed',{prompts:{},tools:{listChanged:false}}]
];
const cases=[];
for(const [name,override] of profiles){
  const state={tools:FIRST_TOOLS,withoutTools:name==='prompts'};
  const ask=method=>respond({jsonrpc:'2.0',method,id:'probe'},state).reply;
  const init=ask('initialize').result;
  if(override)init.capabilities=override;
  if(name==='prompts')assert.equal(ask('tools/list').error.code,-32601);
  let close,changed,off=0;
  const seen=['initialize','notifications/initialized'],listed=[];
  const release=()=>{off++};
  const client={
    serverCapabilities:init.capabilities,protocolVersion:init.protocolVersion,
    onClose(callback){close=callback;return release},
    onError(){return release},
    onNotification(type,callback){
      assert.equal(type,'notifications/tools/list_changed');
      changed=callback;
      return release;
    },
    async listTools(){
      seen.push('tools/list');
      return ask('tools/list').result.tools;
    }
  };
  await follow(client,'2026-07-28',({tools})=>{
    listed.push(tools.map(tool=>tool.name));
    if(listed.length===1)changed();
    else close();
  },{});
  const names=init.capabilities.tools?['echo']:[];
  assert.deepEqual(listed,[names,names]);
  assert.equal(off,3);
  assert.equal(seen.length,names.length?4:2);
  cases.push({name,init,listing:{tools:FIRST_TOOLS},names,seen});
}
save('internal/durable/testdata/pi-mcp-capabilities.json',{cases});
console.log('Pi MCP negotiation:',cases.length,'profiles, two listings each, no tool requests on three profiles.');
