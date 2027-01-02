// Pinned Pi file permission declarations, agent tools and original
// scripts. Local registry, document and Chord stand-ins, no real identity.
import assert from 'node:assert/strict';
import {evaluate,save,source} from './lib-pinned-roam.mjs';
const read=name=>source('plugins/mcp/'+name);
const noop=()=>0;
const {McpFilesKind:kind,FIRST_SWITCHES:first}=evaluate(read('files-kind.ts'),{
  admin:4,editor:3,viewer:1,bool:noop,map:noop,nul:noop,str:noop,obj:noop,opt:noop,method:noop,
  AttemptId:0,McpAlias:0,McpServerKey:0,McpUrl:0,MachineId:0,messages:{message:noop},
  mcpPlugin:{thing:(_,x)=>x},
},'{McpFilesKind,FIRST_SWITCHES}');
assert.deepEqual(kind.make.atLeast,kind.ticks.edit.atLeast);
const own=read('own.ts');
const isLoopback=evaluate(source('src/api/v1/shared/loopback.ts'),{},'isLoopback');
const {serverKey,personOf}=evaluate(own.slice(own.indexOf('export function serverKey'),own.indexOf('const OWN_WORKER:')),
  {isLoopback,invalid:()=>Error('refused')},'{serverKey,personOf}');
const machine='cfbe5185-8d89-4696-a78d-14cf92d87294';
let keyTests=0;
evaluate(read('test/own.test.ts'),{Machine:0,ids:{thing:()=>machine},serverKey,assert,
  it:(_,test)=>{test();keyTests++},describe:(_,fn)=>fn()});
assert.equal(keyTests,1);
const keys=['https://tools.example.org/mcp','https://localhost/mcp','https://127.0.0.2:8/mcp',
  'http://127.0.0.1:8080/mcp','https://tools.example.org:443/mcp','https://127.0.0.1.example.org/mcp']
  .map(url=>({url,machine,key:serverKey('mcp__web',url,machine)}));
let hooks;
evaluate(read('mcp-files.ts'),{
  McpFilesKind:kind,FIRST_SWITCHES:first,SWITCHES:{},thingServer:(_,__,x)=>{hooks=x}
},'serveMcpFiles')({});
const roles=[];
for(const actor of ['person','agent'])for(let rank=0;rank<=4;rank++)for(const locked of [false,true]){
  let person=true;
  try{personOf({kind:actor,person:'one'})}catch{person=false}
  const edit=rank>=kind.ticks.edit.atLeast[actor==='person'?'people':'agents']&&!(locked&&hooks.policy.lock.withholds.includes('edit'));
  roles.push({actor,rank,locked,read:rank>=kind.ticks.read.atLeast,edit,sign:edit&&person});
}

// Real upstream make/config/configure closures. The pinned tests below
// provide the script bodies. Only the bounded grammar they use is parsed.
const rows=new Map(),id='342c7029-93d7-428a-83af-55b31dcc25da';
let role;
const ref=r=>({machineFile:{value:r.machineFile},projectFile:{value:r.projectFile}});
const allowed=task=>roles.find(r=>r.rank===role&&!r.locked&&r.actor==='agent')[task];
const access=task=>{if(!allowed(task))throw Error('Needs Admin')};
const tools=evaluate(read('files-agent-tools.ts'),{
  agentTool:noop,obj:noop,opt:noop,Workspace:{name:'here'},WorkspaceId:0,withTicks:x=>x,
  chord:fn=>fn({}),answered:x=>x,defineTool:x=>x,MAKER_NOTE:'',WORKSPACE_FROM:'',
  McpFilesId:0,McpFilesKind:kind,McpFilesSwitches:0,SomeFilesSwitches:0,
  inEffectAt:async()=>ref(first),
  makeAsAgents:async(_,__,___,args)=>{access('edit');assert.ok(!rows.has(id));rows.set(id,args.input);return id},
  getThingWith:async(_,key,tick)=>{
    access(tick);assert.ok(rows.has(key));
    return {...ref(rows.get(key)),set:change=>rows.set(key,{...rows.get(key),...change})};
  }
},'FILES_TOOLS').tools({here:'room'});
const replay=tools.map(t=>t.replay==='safe');
assert.deepEqual(replay,[false,true,false]);
const scripts=[], tests=[];
async function script(code){
  const match=code.match(/^return await tools\.pi__mcp__files__(make|config|configure)\((\{[a-zA-Z0-9":{}, \-]*\})\);$/);
  assert.ok(match);
  const input=JSON.parse(match[2].replace(/(\w+):/g,'"$1":'));
  let result;
  try{result=await tools.find(t=>t.name===match[1]).execute(input,{},{});}
  catch(e){if(e.message!=='Needs Admin')throw e;result={error:e.message}}
  scripts.push({rank:role,code,result});
  return result;
}
const module=read('test/files-agent-tools.test.ts');
evaluate(module.slice(module.indexOf('describe("the mcp.json switches"')),{
  describe:(_,fn)=>fn(),it:(_,run)=>tests.push(run),assert,script,
  agentsAt:async value=>{role={editor:3,admin:4}[value]}
});
assert.equal(tests.length,2);
for(const run of tests)await run();
assert.equal(scripts.length,5);

// Five unchanged Pi sign-in tests drive the original store mutations,
// credential selection, activation sweep and sign-out. The documents,
// vault, machine permission check and completed OAuth exchange are local.
const declarations=read('files-store.ts');
const serveStore=evaluate(declarations.slice(declarations.indexOf('const SWITCH_NAMES')),{
  McpFilesStore:'store',Switches:'switches',SignIns:'credentials',policySnapshot:noop
},'serveFilesStore');
const credentialCode=read('file-credentials.ts');
const serverCode=read('mcp-files.ts');
let number=0;
const files='product',box=machine,url='https://tools.example.org/mcp';
const key=()=>serverKey('mcp__secure',url,box);
const cleanup=[];
const signTests=[];
let bound,credential,store,session,personRole;
const api={release:noop};
const k={
  pi:'root',person:async person=>({person}),
  role:async(_,__,___,r)=>{personRole=r},reload:async()=>session.activate(),
  host:{get:async what=>session[what]},
  holding:async(person,_,__,run)=>run(session.methods(person),session.ctx),
};
const signedIn=async person=>credential.keep({files,person:person.person,attempt:'synthetic'},session.ctx);
const signIns=async()=>Object.keys((await store.signIns.get(files))?.signIns??{});
const signSource=read('test/file-sign-in.test.ts');
const slice=signSource.slice(signSource.indexOf('it("signs out:'),signSource.lastIndexOf('});'));
evaluate(slice,{
  assert,files,k,context:{},key,bound:()=>bound(),signedIn,signIns,tokenOf:async()=>
    (await credential.token({files,key:key(),url,machine:box})).kind,
  strayPending:async()=>{
    const token=await session.secrets.put({thing:files});
    await store.addPending({thing:files,token});
    return token;
  },
  withTicks:r=>r,Secrets:'secrets',McpFileCredentials:'credential',McpFilesStore:'store',
  eventually:async(read,check)=>assert.ok(check(await read())),
  box,fake:{url},it:(name,run)=>signTests.push({name,run}),
});
assert.equal(signTests.length,5);
for(const {name,run} of signTests){
  let doc;
  personRole='editor';
  const state=new Set();
  const secrets={...api,put:async()=>{const x='entry-'+(++number);state.add(x);return x},
    remove:async({token})=>state.delete(token),
    keepOnly:async({tokens})=>{for(const t of state)if(!tokens.includes(t))state.delete(t)}};
  const document={get:async()=>doc,at:()=>({value:doc}),keys:async function*(){if(doc)yield files},
    change:async(id,fn)=>{assert.equal(id,files);fn(doc??={signIns:{},retired:[],pending:[]})}};
  serveStore({serve:(_,make)=>{store={...api,...make({},{
    document:which=>which==='credentials'?document:{at:noop},
  })}}});
  let activate;
  const ctx={get:async what=>({store,credential,things:{}})[what]};
  const serve=evaluate(credentialCode.slice(credentialCode.indexOf('const CHALLENGES')),{
    McpFileCredentials:'credential',McpFilesStore:'store',Secrets:'secrets',Things:'things',
    MachineConnections:0,McpFileAuth:'auth',ownWorker:noop,SIGN_IN:{kind:'signIn'},
    MCP_FILES_FLOW:'files',BACKGROUND_CONTEXT:{},reportError:(_,err)=>{throw err},
    uuidv7:()=>String(++number),targetKey:()=>key(),
    saveSignInCredential:async(dest,prepare)=>{
      assert.equal(dest.thing,files);
      const value=prepare({target:{url},state:{}});
      return {token:await secrets.put({thing:files}),metadata:value.metadata};
    }
  },'serveFileCredentials');
  const self={get:what=>({store,credential,secrets,things:{}})[what],registry:noop,
    open:fn=>{activate=fn}};
  serve({serve:(id,make)=>{if(id==='credential')credential={...api,...make({},self)}}});
  let implement;
  evaluate(serverCode,{
    McpFilesKind:kind,FIRST_SWITCHES:first,SWITCHES:{},McpFilesStore:'store',McpFileCredentials:'credential',
    Things:'things',personOf,machineAnswer:async()=>personRole,checkMachine:(_,__,role)=>{
      if(role==='viewer')throw Error('Machine not available to the caller')
    },thingServer:(_,__,x)=>{implement=x.implement}
  },'serveMcpFiles')({});
  bound=async()=>[...state];
  session={secrets,credential,store,ctx,activate:()=>activate(ctx),
    methods:person=>implement({thing:files,workspace:k.pi,caller:{kind:'person',...person},self})};
  await run();
  cleanup.push({name,selected:(await signIns()).length,secrets:state.size});
}
assert.deepEqual(cleanup.map(r=>[r.selected,r.secrets]),[[0,0],[1,1],[0,0],[1,1],[0,0]]);

save('internal/durable/testdata/pi-mcp-workspace.json',{roles,replay,scripts,id,keys,cleanup});
console.log('PASS Pi MCP workspace',roles.length,'roles,',tests.length,'upstream agent callbacks,',scripts.length,'scripts,',keyTests,'upstream key test,',keys.length,'server keys,',cleanup.length,'credential callbacks');
