// Pi MCP store (MIT, docs/vroom/PI-LICENSE). Exercise the pinned queue
// tests and store against a small host with a staged document transaction.
import assert from 'node:assert/strict';
import {createServer} from 'node:http';
import test from 'node:test';
import {setFlagsFromString} from 'node:v8';
import {runInNewContext} from 'node:vm';
import {evaluate,source,save} from './lib-pinned-roam.mjs';

const read=name=>source('plugins/mcp/'+name);
function from(text,start,end){
  const at=text.indexOf(start),to=end?text.indexOf(end,at):text.length;
  assert.ok(at>=0 && to>at,start);
  return text.slice(at,to);
}
const KeyedLine=evaluate(read('keyed-line.ts'),{},'KeyedLine');
const PendingSettles=evaluate(read('pending-settles.ts'),{},'PendingSettles');
const collected=evaluate(from(source('test/until.ts'),'export async function collected','/** A deadline'),
  {setFlagsFromString,runInNewContext},'collected');
const tests=[];
const harness={assert,describe:(_,run)=>run(),it:(name,run)=>tests.push({name,run}),context:{},
  withCancel:()=>{const c=new AbortController();return {context:{abortSignal:c.signal},cancel:()=>c.abort()};},
  collected,KeyedLine,PendingSettles};
for(const suite of ['keyed-line','pending-settles']) evaluate(read('test/'+suite+'.test.ts'),harness);
assert.equal(tests.length,6);
for(const {run} of tests) await run();

const own=read('own.ts');
const runsOfTransport=evaluate(from(own,'export function runsOfTransport','export const McpPrepared'),{},'runsOfTransport');
const sameTransport=evaluate(from(own,'export function sameTransport',"/** The MCP server's sign-in"),{},'sameTransport');
const sameRuns=evaluate(from(source('src/things/policy-compile.ts'),'export function sameRuns'),
  {sameNames:(a,b)=>a.length===b.length&&a.every((v,i)=>v===b[i])},'sameRuns');
const runBlock=evaluate(from(source('src/things/policy.ts'),'export function runBlock','/**\n * Why a write'),
  {sameRuns,CHECKING:{reason:'checking'}},'runBlock');
const serveStore=evaluate(from(read('store.ts'),'export function serveStore'),{
  KeyedLine,PendingSettles,sameTransport,runsOfTransport,sameRuns,runBlock,
  McpStore:'store',Servers:'servers',McpFile:'file',ThingKinds:'kinds',Things:'things',
  McpServerKind:{name:'mcp'},ThingBlocks:'blocks',configFile:()=>({current:g=>g===2}),
  policySnapshot:()=>({}),policyNow:p=>p,storeWork:(_ctx,live)=>live,
  writeBlock:(_policy,facts)=>facts.denied()?{reason:'notAllowed'}:undefined,
  policyRefusal:()=>Error('denied'),staleConfig:()=>Error('stale'),uuidv7:()=>'live',
  reportError:()=>assert.fail('unexpected settlement error')
},'serveStore');

const routes={a:{kind:'http',url:'https://a.example/mcp'},b:{kind:'http',url:'https://b.example/mcp'},
  c:{kind:'stdio',command:'worker',args:['--local'],folder:'/work'}};
const server='sample';
const cases=[];
async function compare(name,options={}){
  const input={name,initial:'live',action:'change',desired:'b',writer:'caller',generation:2,
    denied:false,revoked:false,old:false,...options};
  const {initial,action,desired,writer,generation,denied,revoked,old}=input;
  let doc,row=null,store,marked=false,checking=false;
  const servers={get:async()=>structuredClone(doc),change:async(_,change)=>{
    doc??={transport:null,token:'',retired:[]};change(doc);
  }};
  const things={judgedRow:async()=>row,
    markRuns:async()=>{marked=true;row={runsState:2};return {token:'mark'};},
    settleRuns:async({current,token})=>{
      assert.equal(token,'mark');assert.equal(current.kind,'known');row={runsState:1,runs:current.runs};
    }};
  const ctx={get:async()=>({judged:{value:{block:denied?{reason:'notAllowed'}:null,runs:row?.runs??null}}})};
  const facts={denied:()=>denied||(checking&&revoked)};
  const self={document:()=>servers,get:()=>things,onLive:fn=>fn(ctx),on(){},writable:()=>({value:0,set(){}}),
    registry:()=>({value:new Map([['mcp',{value:{policy:facts}}]])}),
    tx:async run=>{
      const draft=structuredClone(doc);let check;
      const result=await run({draft:async()=>draft,check:fn=>{check=fn;}});
      checking=true;try{check?.();}finally{checking=false;}
      doc=draft;return result;
    }};
  serveStore({serve:(_,make)=>{store=make({},self);}});
  if(initial!=='gone'){
    await store.make({server,transport:routes.a},ctx);
    if(initial!=='pending'){
      row={runsState:1,runs:runsOfTransport(routes.a)};
      if(action!=='signin') doc.token='one';
      if(initial.startsWith('marked')) row={runsState:2};
      if(initial==='marked-after'){doc.transport=routes.b;doc.token='';}
    }
  }
  let outcome;
  try{
    if(action==='recover'){
      await store.recover({server},ctx);
      outcome='settled';
    }else if(action==='signin'){
      const added=await store.setToken({server,url:routes[desired].url,token:'one'},ctx);
      outcome=added?'signed':'stale';
    }else{
      outcome=await store.setTransport({server,life:old?'another':'live',
        writer:{kind:writer,generation,file:'mcp.json'},transport:routes[desired]},ctx);
    }
  }catch(error){
    if(!['denied','stale'].includes(error.message)) throw error;
    outcome='refused';
  }
  const selected=Object.keys(routes).find(k=>doc&&sameTransport(doc.transport,routes[k]))??'';
  if(row?.runs) assert.ok(sameRuns(row.runs,runsOfTransport(doc.transport)));
  const phase=!doc?0:!row?1:row.runsState===2?2:3;
  cases.push({...input,outcome,phase,selected,signed:!!doc?.token,marked});
}
await compare('never made',{initial:'gone'});
await compare('pending creation',{initial:'pending'});
await compare('previous life',{old:true});
await compare('healthy no-op',{desired:'a',denied:true});
await compare('old file no-op',{desired:'a',writer:'keeper',generation:1});
await compare('old file move',{writer:'keeper',generation:1});
await compare('current file',{writer:'keeper'});
await compare('caller move');
await compare('managed replacement',{writer:'source'});
await compare('program drops sign-in',{desired:'c'});
await compare('denied before mark',{denied:true});
await compare('revoked at commit',{revoked:true});
await compare('rewrite while checking',{initial:'marked-before',desired:'a'});
await compare('repair old route',{action:'recover',initial:'marked-before'});
await compare('repair new route',{action:'recover',initial:'marked-after'});
await compare('already settled',{action:'recover'});
await compare('matching sign-in',{action:'signin',desired:'a'});
await compare('wrong URL',{action:'signin'});
await compare('blocked sign-in',{action:'signin',desired:'a',denied:true});
await compare('checking sign-in',{action:'signin',desired:'a',initial:'marked-before'});
save('internal/mcpclient/testdata/pi-mcp-policy.json',{queues:tests.map(t=>t.name),cases});
console.log('PASS',tests.length,'pinned queue tests and',cases.length,'store comparisons');

if(process.env.HASHISH_TEST_KEYSTORE==='1'&&process.env.HASHISH_ROUTE_FIXTURE){
  const {routePolicy}=await import('../test/integration/mcp-policy.mjs');
  const fake=evaluate(read('test/fake-tools.ts'),{},'{FIRST_TOOLS,respond}');
  const httpMcp=evaluate(read('test/http-server.ts'),{...fake,createServer},'httpMcp');
  test('V route recovery and policy changes against two pinned peers',t=>routePolicy(t,httpMcp));
}
