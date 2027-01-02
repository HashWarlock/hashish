// Pi MCP file-credentials, file-sign-in, oauth-server and fake-tools.
// See docs/vroom/PI-LICENSE. Only local examples and synthetic accounts.
import {strict as assert} from 'node:assert';
import {execFileSync} from 'node:child_process';
import {createHash} from 'node:crypto';
import {createServer} from 'node:http';
import test from 'node:test';
import {evaluate,revision,save,source} from './lib-pinned-roam.mjs';
import {upstreamOAuth} from '../test/integration/mcp-oauth.mjs';

const read=name=>source('plugins/mcp/'+name);
const tools=evaluate(read('test/fake-tools.ts'),{},'{FIRST_TOOLS,respond}');
const {oauthMcp,browse}=evaluate(read('test/oauth-server.ts'),{...tools,createServer,createHash},'{oauthMcp,browse}');

// Run the pinned 65-address callback against the original credential
// service. There are no sign-ins in this test. Use an empty document
// adapter and load the challenge parser from the same immutable tree.
function mcp(name){
  return execFileSync('git',['--no-replace-objects','-C',process.argv[2],'cat-file','blob',
    revision+':packages/mcp/src/'+name+'.ts'],{encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}});
}
const parser=mcp('oauth/discovery');
const parseWwwAuthenticate=evaluate(parser.slice(parser.indexOf('function field('),
  parser.indexOf('async function fetchMetadata(')),{},'parseWwwAuthenticate');
const names=mcp('naming');
const mcpNamespace=evaluate(names.slice(names.indexOf('export function mcpNamespace('),
  names.indexOf('export function mcpServerSummary(')),{},'mcpNamespace');
const own=read('own.ts');
const isLoopback=evaluate(source('src/api/v1/shared/loopback.ts'),{},'isLoopback');
const serverKey=evaluate(own.slice(own.indexOf('export function serverKey'),own.indexOf('const OWN_WORKER:')),
  {isLoopback,invalid:()=>Error('refused')},'serverKey');
const original=read('file-credentials.ts');
const serve=evaluate(original.slice(original.indexOf('const CHALLENGES')),{
  McpFileCredentials:'credentials',McpFilesStore:'store',Secrets:'secrets',Things:'things',
  MachineConnections:0,McpFileAuth:'auth',ownWorker:()=>{},SIGN_IN:{kind:'signIn'},parseWwwAuthenticate,
},'serveFileCredentials');
let service;
serve({serve:(id,make)=>{
  if(id==='credentials')service=make({},{
    get:()=>({signIns:{get:async()=>undefined}}),registry:()=>({}),open:()=>{},
  });
}});
const probes=[];
const files='files',box='d2cc1ae0-42a0-4011-88ec-3ee28bbff183';
const api={...service,release:()=>{},challenge:async({files,key})=>{
  const answer=await service.challenge({files,key});
  probes.push({index:Number(key.split('/').at(-1)),scope:answer.scope});
  return answer;
}};
const script=read('test/file-sign-in.test.ts');
const challengeTest=evaluate('const run='+script.slice(script.indexOf('it("keeps the last challenge'),
  script.indexOf('it("signs out:')),{assert,mcpNamespace,serverKey,files,box,
  k:{pi:'root',host:{get:async()=>api}},context:{},McpFileCredentials:'credentials',it:(_,run)=>run},'run');
await challengeTest();
assert.deepEqual(probes,[{index:0,scope:''},{index:1,scope:'read'},{index:64,scope:'read'}]);
const challengeCases=[
  '', 'Bearer', 'Bearer resource_metadata="https://example.com/rm", scope="read"',
  'bearer scope="read write", error="insufficient_scope"',
  'Bearer error_description="Message, omitted", scope="read"',
  'Bearer resource_metadata="https://example.com/rm", scope=""',
].map(header=>{
  const hint=parseWwwAuthenticate(header);
  return {header,metadata:hint.resourceMetadataUrl?.href??'',scope:hint.scope??''};
});
// The first three file-sign-in callbacks use the original OAuth client,
// server, provider, selection store and credential service. Substitute
// only the machine fetch boundary, user interaction, documents and vault.
const lib={createHash};
for(const name of ['protocol/jsonrpc','protocol/types','oauth/errors','oauth/types','oauth/discovery',
  'oauth/flow','oauth/provider','oauth/client-settings','oauth/auth-provider','oauth/sign-in']){
  const ts=mcp(name);
  const members=Array.from(ts.matchAll(/^export (?:async )?(?:function|class|const) (\w+)/gm),m=>m[1]);
  Object.assign(lib,evaluate(ts,lib,'({'+members.join(',')+'})'));
}
const noop=()=>{};
const declarations=read('files-store.ts');
const serveStore=evaluate(declarations.slice(declarations.indexOf('const SWITCH_NAMES')),{
  McpFilesStore:'store',Switches:'switches',SignIns:'credentials',policySnapshot:noop
},'serveFilesStore');
const {PI_CLIENT,targetKey,SecretOAuthStore,encodeCredential}=evaluate(read('credential.ts'),{
  mcpNamespace,serverKey,withSecret:async(vault,{token},fn)=>fn(vault.bytes.get(token).slice()),
},'{PI_CLIENT,targetKey,SecretOAuthStore,encodeCredential}');

async function referenceLogin(index){
  const fake=await oauthMcp();
  try{
    const boxes={fetched:[]};
    const machine=async(url,options={})=>{
      const address=new URL(url);
      assert.equal(address.origin,new URL(fake.url).origin);
      boxes.fetched.push((options.method??'GET')+' '+address.pathname);
      return fetch(address,{...options,redirect:'error'});
    };
    let document,store,credential,received;
    const bytes=new Map();
    const secrets={bytes,
      replace:async({token,value})=>{assert.ok(bytes.has(token));bytes.set(token,value.slice())},
      remove:async({token})=>bytes.delete(token),
    };
    const doc={get:async()=>document,keys:async function*(){if(document)yield files},
      change:async(id,fn)=>{assert.equal(id,files);fn(document??={signIns:{},retired:[],pending:[]})}};
    serveStore({serve:(_,make)=>{store=make({},{document:which=>which==='credentials'?doc:{at:noop}})}});
    const serveCredentials=evaluate(original.slice(original.indexOf('const CHALLENGES')),{
      McpFileCredentials:'credentials',McpFilesStore:'store',Secrets:'secrets',Things:'things',
      MachineConnections:0,McpFileAuth:'auth',ownWorker:noop,SIGN_IN:{kind:'signIn'},parseWwwAuthenticate,
      PI_CLIENT,targetKey,SecretOAuthStore,createMcpAuthProvider:lib.createMcpAuthProvider,
      McpOAuthAuthorizationRequiredError:lib.McpOAuthAuthorizationRequiredError,
      MCP_FILES_FLOW:'files',BACKGROUND_CONTEXT:{},reportError:(_,err)=>{throw err},
      machineFetch:()=>machine,uuidv7:()=>String(index),
      saveSignInCredential:async(dest,prepare)=>{
        assert.equal(dest.thing,files);
        const {value,metadata}=prepare(received);
        bytes.set('selected',encodeCredential(value));
        return {token:'selected',metadata};
      }
    },'serveFileCredentials');
    serveCredentials({serve:(id,make)=>{
      if(id==='credentials')credential=make({},{
        get:which=>({store,secrets,things:{}})[which],open:noop,registry:noop,
      });
    }});
    const key=()=>serverKey(mcpNamespace('secure'),fake.url,box);
    const k={pi:'root',person:async person=>({person}),host:{get:async()=>({...credential,release:noop})}};
    const context={};
    const tokenOf=evaluate(script.slice(script.indexOf('async function tokenOf('),
      script.indexOf('async function bound(')),{k,McpFileCredentials:'credentials',context,files,key,fake,box},'tokenOf');
    const signedIn=async person=>{
      const flow=read('sign-in-flow.ts');
      const store=evaluate(flow.slice(flow.indexOf('function memoryStore(')),{},'memoryStore')();
      const opts={serverUrl:fake.url,store,settings:{},...PI_CLIENT,redirectUrl:'http://127.0.0.1:8127/callback',fetch:machine};
      const authorization=await lib.startMcpSignIn(opts);
      assert.equal(authorization.kind,'redirect');
      const reply=new URL(await browse(authorization.authorizationUrl));
      const response=Object.fromEntries(reply.searchParams);
      await lib.completeMcpSignIn({...opts,authorization,response});
      received={target:{alias:'secure',url:fake.url,machine:box,workspace:k.pi},state:await store.load()};
      await credential.keep({files,person:person.person,attempt:'current'},context);
    };
    const tests=[];
    evaluate(script.slice(script.indexOf('it("goes through the box'),script.indexOf('it("keeps the last challenge')),
      {assert,k,key,fake,signedIn,boxes,tokenOf,signIns:async()=>Object.keys(document.signIns),
       bound:async()=>[...bytes.keys()],it:(_,run)=>tests.push(run)});
    assert.equal(tests.length,3);
    await tests[index]();
    return {requests:boxes.fetched,exchanges:fake.exchanges(),refreshes:fake.refreshes()};
  }finally{await fake.close()}
}
const reference=[];
for(let i=0;i<3;i++)reference.push(await referenceLogin(i));
console.log('PASS Pi file discovery, refresh and refused renewal',reference.length,'original callbacks');
save('internal/mcpclient/testdata/pi-mcp-oauth.json',{probes,challengeCases,reference});
console.log('PASS Pi challenge callback, 65 addresses,',challengeCases.length,'Bearer responses');

// Exercise the V public API against the unchanged server and browser
// helper. Observe only the method and pathname, never query or payload.
if(process.env.HASHISH_TEST_KEYSTORE==='1' && process.env.HASHISH_MCP_FIXTURE){
  const fixture=async options=>{
    const trace=[];
    const observe=serve=>createServer((request,response)=>{
      trace.push(request.method+' '+request.url.split('?')[0]);
      return serve(request,response);
    });
    const adapter=evaluate(read('test/oauth-server.ts'),{...tools,createServer:observe,createHash},'oauthMcp');
    return {...await adapter(options),trace};
  };
  test('V workspace login with Pi’s original OAuth server, browser redirect and tool responses',
    t=>upstreamOAuth(t,fixture,browse,reference));
}
