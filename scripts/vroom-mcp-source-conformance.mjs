// Pi McpSignIns and the server kind (MIT, docs/vroom/PI-LICENSE).
// The host supplies a registry, store and event delivery. The source
// ownership, edit, follow, refusal and deletion handlers run from the pin.
import assert from 'node:assert/strict';
import {createServer} from 'node:http';
import test from 'node:test';
import {evaluate,source,save} from './lib-pinned-roam.mjs';

const read=name=>source('plugins/mcp/'+name);
const rejected=(code,message,details)=>Object.assign(Error(message),{code,details});
const common={McpSignIns:'signIns',McpStore:'store',Secrets:'secrets',McpSignInSources:'sources',
  McpServerKind:{name:'mcp'},ThingKinds:'kinds',ServerRuntime:'runtime',ThingBlocks:'blocks',
  McpPrepared:{},Things:'things',McpConnection:'connection',
  messages:{message:key=>({key})},forbidden:(...args)=>rejected('forbidden',...args),
  invalid:(_,msg,details)=>rejected('invalid',msg,details),
  isChordError:(e,code)=>e.code!==undefined&&(!code||e.code===code),
  policySnapshot:()=>({}),reportError:()=>assert.fail('unexpected failure')};
const signInsText=read('sign-ins.ts');
const serve=evaluate(signInsText.slice(signInsText.indexOf('export function serveSignIns')),common,'serveSignIns');
let kind;
const serveKind=evaluate(read('mcp-server.ts'),{...common,thingServer:(_host,_kind,impl)=>{kind=impl;}},'serveMcpServer');
serveKind({});
const addresses={a:'https://a.example/mcp',b:'https://b.example/mcp'};
const server='files',MAKER='cloud.plugin';
const http={url:addresses.a};
function product(){
  let current='a',doc,signIns,move,deny=false,archived=false,fail=false;
  const gone=[],ordered=[];
  const entry={maker:MAKER,url:()=>addresses[current],gone:async id=>{
    ordered.push('notify');if(fail)throw Error('retry');gone.push(id);
  }};
  const sources={value:new Map([['test',entry]])};
  const store={servers:{get:async()=>structuredClone(doc),at:()=>({get value(){return doc;}})},
    make:async input=>{doc={...input,life:'instance'};},
    clear:async()=>{ordered.push('clear');doc=undefined;},
    setTransport:async args=>{
      if(archived||doc.life!==args.life)return 'gone';
      if(deny)throw common.forbidden('policy',{message:{key:'policyNotAllowed'}});
      doc.transport=args.transport;return 'written';
    }};
  const self={get:key=>({store,signIns})[key]??{},registry:key=>key==='sources'?sources:{},
    open(){},onLive(){},on:(state,fn)=>{if(typeof state.value==='number')move=fn;},
    writable:value=>({value,set(n){this.value=n;}}),
    derive:(deps,fn)=>({get value(){return fn(deps.map(dep=>dep.value));}})};
  serve({serve:(_,factory)=>{signIns=factory({},self);}});
  const context={get:key=>self.get(key)};
  const k={pi:'workspace',person:async()=>({person:'editor'}),
    holding:async(_who,_space,thing,run)=>run(kind.implement({thing,self}),context),
    things:{make:async({by,input})=>{
      await kind.making({thing:server,by,prepared:input},context);return server;
    },remove:async()=>kind.deleted(server,context)}};
  return {k,context,signIns,gone,ordered,fail:value=>{fail=value;},doc:()=>doc,
    set:to=>{current=to;},remove:()=>sources.value.clear(),
    async follow(to,denied,inactive){
      current=to;deny=denied;archived=inactive;
      const before=doc.transport.url;
      await signIns.followSource({server},context);await move({},context);
      const blocked=Object.hasOwn(signIns.refusedMoves.value,server);
      return {selected:doc.transport.url===addresses.a?'a':'b',blocked,changed:before!==doc.transport.url};
    }};
}
const original=read('test/source.test.ts');
const helpers=original.slice(original.indexOf('function makeBy'),original.indexOf('describe("a server signed'));
const tests=[];
for(const [start,end] of [['is made only','sends the source'],['keeps its address','is told to its source'],
  ['is told to its source','moves with its source to a new address']]){
  const at=original.indexOf('it("'+start),to=original.indexOf('it("'+end,at);
  assert.ok(at>0&&to>at);
  const host=product();
  const execute=[];
  evaluate(helpers+original.slice(at,to),{...common,...host,assert,http,MAKER,ids:{plugin:x=>x},
    withTicks:ref=>ref,eventually:async(read,check)=>assert.ok(check(await read())),
    it:(title,run)=>{tests.push(title);execute.push(run);}});
  assert.equal(execute.length,1);await execute[0]();
}
assert.equal(tests.length,3);
const makers=[];
for(const [name,by,at,route] of [
  ['person','person','a','a'],['other plugin','other.plugin','a','a'],['another address',MAKER,'a','b'],
  ['local program',MAKER,'a','program'],['missing source',MAKER,'missing','a'],
  ['no address',MAKER,'off','b'],['matching owner',MAKER,'a','a']]){
  const host=product();
  if(at==='missing')host.remove();else host.set(at);
  const transport=route==='program'?{kind:'stdio',command:'worker',args:[]}:{kind:'http',url:addresses[route]};
  try{
    await host.k.things.make({by:by==='person'?{kind:'person'}:{kind:'plugin',plugin:by},input:{transport,source:'test'}});
  }catch(e){assert.equal(e.details?.message?.key,'sourceFixed');}
  makers.push({name,by,at,route,accepted:!!host.doc()});
}
const host=product();
await host.signIns.makeWithSource({server,source:'test',by:MAKER,transport:{kind:'http',url:addresses.a}},host.context);
const moves=[];
for(const [at,denied,archived] of [['a',false,false],['b',true,false],['a',false,false],
  ['b',true,false],['b',false,false],['a',false,true],['a',false,false],['off',false,false],
  ['b',false,false],['b',false,false]]){
  moves.push({at,denied,archived,...await host.follow(at,denied,archived)});
}
host.fail(true);
await assert.rejects(host.signIns.deleted({server},host.context),/retry/);
assert.ok(host.doc());
host.fail(false);await host.signIns.deleted({server},host.context);
assert.equal(host.doc(),undefined);
assert.deepEqual(host.ordered,['notify','notify','clear']);
save('internal/mcpclient/testdata/pi-mcp-source.json',{tests,makers,moves,deletion:host.ordered});
console.log('PASS',tests.length,'original source cases,',makers.length,'maker cases,',moves.length,'moves and deletion retry');

if(process.env.HASHISH_SOURCE_FIXTURE&&process.env.HASHISH_TEST_KEYSTORE==='1'){
  const {managedSource}=await import('../test/integration/mcp-source.mjs');
  const fake=evaluate(read('test/fake-tools.ts'),{},'{FIRST_TOOLS,respond}');
  const httpMcp=evaluate(read('test/http-server.ts'),{...fake,createServer},'httpMcp');
  test('Managed MCP source, restarts and system keystore',t=>managedSource(t,httpMcp));
}
