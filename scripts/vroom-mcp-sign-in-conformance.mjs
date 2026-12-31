// Execute Pi's actual sign-in effect and ask-sign-in tool on the
// immutable tree. Only dependencies at the host boundary are fakes.
// See docs/vroom/PI-LICENSE.
import {strict as assert} from 'node:assert';
import {createHash} from 'node:crypto';
import {createServer} from 'node:http';
import test from 'node:test';
import {evaluate, save, source} from './lib-pinned-roam.mjs';

const read=name=>source('plugins/mcp/'+name);
const form=read('sign-in-form.tsx');
const block=form.slice(form.indexOf('useEffect(() => {'),form.indexOf('if (status === undefined'));
assert.ok(block.startsWith('useEffect') && block.includes('void answer({})'));
const transitions=[];
for(const kind of ['signIn','new','connecting','connected','failed']){
  for(const mode of ['live','refresh','pending','revoked','moved']){
    const challenge={kind:'signIn'};
    const status=kind==='signIn'?challenge:{kind:kind==='new'?'signIn':kind};
    const kept={url:'https://example.org/mcp',challenge};
    let retained=true,answered=false;
    evaluate(block,{
      useEffect:effect=>effect(),kept,status,url:mode==='moved'?'https://example.org/other':kept.url,
      canAnswer:mode!=='revoked',pending:mode==='pending',refreshing:mode==='refresh',
      setKept:value=>{assert.equal(value,undefined);retained=false},
      answer:value=>{assert.deepEqual(value,{});answered=true},
    });
    transitions.push({kind,mode,decision:answered?2:retained?1:0});
  }
}
assert.equal(transitions.filter(x=>x.decision===2).length,1);
const own=read('own.ts');
const helpers=evaluate(own.slice(own.indexOf('export function asksSignIn'),own.indexOf('/**\n * What a placed')),
  {},'{asksSignIn,firstConnect}');
const request=evaluate(read('sign-in-request.ts'),{
  editor:'editor',obj:v=>v,WorkspaceId:'place',McpServerId:'server',
  mcpPlugin:{request:(name,fields)=>({name:'pi.mcp.'+name,...fields})},
},'McpSignInRequest');
assert.equal(request.answeredBy.atLeast,'editor');
assert.equal(request.raisedBy,'agents');
assert.deepEqual(request.answer,{});
const tools=read('agent-tools.ts');
const ask=tools.slice(tools.indexOf('function askSignIn('));
const code=ask.slice(0,ask.indexOf('\n}',ask.indexOf('function isNotGiven('))+2);
assert.ok(code.includes('async function heldAt('));
const asks=[];
for(const scenario of ['challenge','first','inherited','place','connected','sourced','failed','denied']){
  const input={server:'review',why:'Check the release.'};
  const initial=scenario==='first'?'connecting':['connected','failed'].includes(scenario)?scenario:'signIn';
  let waited=0,held='',raised=0;
  const session='session',person='owner',server='server',place='place';
  const factory=evaluate(code,{
    ...helpers,defineTool:v=>v,SERVER_FROM:'server',CHECK_CONNECTION:'check',agentTool:()=>'',Workspace:{name:''},
    obj:x=>x,described:x=>x,str:x=>x,Server:server,SessionRequestReceipt:'receipt',McpServerKind:{contract:server},
    McpSignInRequest:request,ThingPlace:place,invalid:()=>Error('invalid'),isChordError:()=>true,answered:x=>x,
    getThingWith:async()=>({source:{value:scenario==='sourced'?{}:null},status:{value:{kind:initial,problem:null}}}),
    chord:fn=>fn({get:async kind=>{
      if(kind===server && (scenario==='place'||scenario==='denied'))
        throw {code:'forbidden',details:{message:{namespace:'things',key:scenario==='place'?'notGiven':'other'}}};
      return {workspace:{value:person}};
    }}),
    thingsMessages:{namespace:'things'},withAbortSignal:()=>({}),
    until:async()=>{waited++;return {kind:'signIn'}},
    raiseAsAgents:async(type,{input:actual,why})=>{
      assert.equal(type,request);assert.equal(why,input.why);assert.equal(actual.server,input.server);
      held=actual.workspace;raised++;
      return {request:'r1',status:'open'};
    },
  },'askSignIn');
  try{
    const got=await factory({info:{value:{workspace:session}}}).execute(input,{},{});
    assert.deepEqual(got,{request:'r1',status:'open'});
  }catch(e){
    if(!['connected','sourced','failed','denied'].includes(scenario))throw e;
    assert.ok(e.message==='invalid'||e.code==='forbidden');
  }
  assert.equal(raised,Number(['challenge','first','inherited','place'].includes(scenario)));
  asks.push({scenario,held,waited,raised});
}
const cases=Array.from(read('test/sign-in-form.test.tsx').matchAll(/^\s*it\("([^"]+)"/gm),x=>x[1]);
assert.equal(cases.length,6);
save('internal/mcpclient/testdata/pi-mcp-sign-in.json',{transitions,asks,cases});
console.log('PASS Pi MCP sign-in effect',transitions.length,'transitions,',asks.length,'agent asks,',cases.length,'form cases');

if(process.env.HASHISH_TEST_KEYSTORE==='1' && process.env.HASHISH_MCP_FIXTURE){
  const {browserSignIn}=await import('../test/integration/mcp-sign-in.mjs');
  const fake=evaluate(read('test/fake-tools.ts'),{},'{FIRST_TOOLS,respond}');
  const isolated=serve=>createServer((req,res)=>{
    assert.ok(!req.headers.cookie && !req.headers.referer,'app identity leaked to provider');
    return serve(req,res);
  });
  const oauthMcp=evaluate(read('test/oauth-server.ts'),{...fake,createServer:isolated,createHash},'oauthMcp');
  test('MCP request from worker to browser, OS keyring, tools and Chord receipt',t=>browserSignIn(t,oauthMcp));
}
