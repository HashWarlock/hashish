// Replay five worker test callbacks. Pi supplies the assertions, tool
// declarations, script bodies and JSON-RPC responses. The in-memory
// workspace supplies only the holds, edits and connection callbacks.
import assert from 'node:assert/strict';
import {listed} from './lib-pinned-mcp-catalog.mjs';
import {evaluate,save,source} from './lib-pinned-roam.mjs';

const {respond,FIRST_TOOLS}=evaluate(source('plugins/mcp/test/fake-tools.ts'),{},'{respond,FIRST_TOOLS}');
const cases=[],servers=new Map(),listings=[],runs=[];
const http={url:'https://fake.invalid/'};
const McpConnection={},McpServerKind={contract:{}},Things={};
let counter=0,changed='',current,meeting,closed=0;
function register(name,more=[]){
  const id='ref'+(++counter);
  servers.set(id,{id,name,alias:'',tools:[...FIRST_TOOLS,...more]});
  return id;
}
register('Fake');
const local=register('Local');
const things={
  rename({thing,name}){servers.get(thing).name=name},
  remove({thing}){assert.ok(servers.delete(thing))}
};
const t={host:{
  root(task){
    return task({get(kind,params){
      if(kind===Things)return things;
      assert.equal(kind,McpServerKind.contract);
      return {setAlias({alias}){servers.get(params.thing).alias=alias}};
    }});
  },
  get(kind,{server}){
    assert.equal(kind,McpConnection);
    assert.equal(server,local);
    return {
      call({tool}){
        assert.equal(tool,'grow');
        const outcome=call(servers.get(server),tool,{});
        assert.equal(outcome.after,'listChanged');
        changed=server;
      },
      release(){closed++}
    };
  }
}};
function call(server,name,args){
  return respond({method:'tools/call',id:'call',params:{name,arguments:args}},server);
}
function listingOf(server){
  const listing=respond({method:'tools/list',id:'list'},server).reply.result;
  const index=listings.findIndex(row=>JSON.stringify(row)===JSON.stringify(listing));
  if(index>=0)return index;
  listings.push(structuredClone(listing));
  return listings.length-1;
}
async function script(code){
  const active=[...servers.values()];
  const held=active.map(({id,name,alias})=>({id,name,alias}));
  if(JSON.stringify(held)!==JSON.stringify(runs.at(-1)?.servers)){
    assert.equal(changed,'');
    runs.push({servers:held,steps:[]});
  }
  const declarations=listed(active.map(s=>({...s,granted:true,instructions:''})));
  const step={test:current,changed,listings:active.map(listingOf),
    names:declarations.map(d=>d.name),namespaces:declarations.map(d=>d.namespace.name)};
  runs.at(-1).steps.push(step);
  changed='';
  const tools=Object.fromEntries(declarations.map(({name})=>[name,async args=>{
    // These calls all use unique, unaliased names. Collision scenarios
    // inspect the full list and never use this test routing shortcut.
    const matches=active.flatMap(s=>s.tools.filter(tool=>name==='mcp__'+s.name+'__'+tool.name)
      .map(tool=>[s,tool.name]));
    assert.equal(matches.length,1);
    const [[server,raw]]=matches;
    const result=call(server,raw,args).reply.result;
    assert.equal(step.call,undefined);
    step.call={server:server.id,name,raw,args,result};
    return result;
  }]));
  // code comes only from the pinned worker suite below.
  const invoke=evaluate('async function run(tools){'+code+'}',{},'run');
  return invoke(tools);
}
const worker=source('plugins/mcp/test/worker.test.ts');
const start=worker.indexOf('describe("an MCP server');
assert.ok(start>0);
evaluate(worker.slice(start),{
  assert,t,script,McpConnection,McpServerKind,Things,local,http,context:{},h:{workspace:'demo'},
  describe:(_,body)=>body(),it:(title,body)=>cases.push({title,body}),
  eventually:async(read,accept)=>{const result=await read();assert.ok(accept(result));return result},
  machineOwner:()=>({person:'owner'}),withTicks:(ref,op)=>{assert.equal(op,'edit');return ref},
  httpMcp:({more})=>meeting={more,url:'https://meeting.invalid/',close(){closed++}},
  makeThing:(held,kind,{name,input})=>{
    assert.equal(held,things);
    assert.equal(kind,McpServerKind);
    const url=input.transport.url;
    assert.ok(url===http.url||url===meeting?.url);
    return {thing:register(name,url===http.url?[]:meeting.more)};
  }
});
assert.equal(cases.length,8);
for(const index of [0,1,2,3,6]){
  current=index+1;
  await cases[index].body();
}
const steps=runs.flatMap(r=>r.steps);
assert.equal(steps.length,9);
assert.equal(steps.filter(s=>s.call).length,3);
assert.deepEqual(steps.filter(s=>s.changed).map(s=>s.changed),[local]);
assert.equal(closed,2);
save('internal/durable/testdata/pi-mcp-worker.json',{listings,runs});
console.log('Pi MCP worker: 5 callbacks,',runs.length,'catalogs,',steps.length,'snapshots, 3 calls and one live tool change.');
