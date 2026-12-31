// Pi's host file parser and keeper (MIT, docs/vroom/PI-LICENSE).
// Use the pinned contract expressions with small schema adapters and a
// synthetic device. Do not read the host's own configuration files.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {createServer} from 'node:http';
import test from 'node:test';
import {evaluate,revision,source,save} from './lib-pinned-roam.mjs';

const mcp=name=>source('plugins/mcp/'+name);
const pkg=name=>execFileSync('git',['--no-replace-objects','-C',process.argv[2],'cat-file','blob',
  revision+':packages/mcp/src/'+name],{encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}});
const path=evaluate(source('src/api/v1/shared/full-paths.ts'),{},'{pathParts,isFullPath,FULL_PATH_PATTERN}');
const contract=mcp('contract.ts'),base=pkg('config.ts');
const version=pkg('protocol/types.ts').match(/export const STATELESS_PROTOCOL_VERSION = "([^"]+)"/)[1];
const declarations=source('src/api/v1/shared/ids.ts').match(/export const TypedPath = [^;]+;/)[0]+'\n'+
  ['McpUrl','Command','Argument','McpTransportInput','McpServerInput'].map(name=>
    contract.match(new RegExp('(?:export )?const '+name+' = [^;]+;'))[0]).join('\n');
const McpServerInput=evaluate(declarations,{
  FULL_PATH_PATTERN:path.FULL_PATH_PATTERN,
  str:({min=0,max=Infinity,pattern}={})=>v=>typeof v==='string'&&v.length>=min&&v.length<=max&&(!pattern||new RegExp(pattern).test(v)),
  arr:(accept,{max})=>v=>Array.isArray(v)&&v.length<=max&&v.every(accept),
  obj:fields=>v=>v!=null&&Object.entries(fields).every(([k,check])=>check(v[k]))&&Object.keys(v).every(k=>Object.hasOwn(fields,k)),
  lit:x=>v=>x===v,opt:check=>v=>v===undefined||check(v),union:checks=>v=>checks.some(check=>check(v))
},'McpServerInput');
const parser=evaluate(base.slice(base.indexOf('const SERVER_NAME'))+'\n'+mcp('file-entries.ts')+'\n'+mcp('pi-file-config.ts'),
  {STATELESS_PROTOCOL_VERSION:version,McpServerInput,isFullPath:path.isFullPath,checkValue:(check,v)=>check(v)?undefined:'schema'},
  'layerEntriesOf');
const tests=[],cases=[];
function compare(input){
  const entries=parser(input);
  for(const [name,entry] of entries){
    const t=entry.input?.transport;
    cases.push({name,raw:JSON.stringify(input[name]),kind:entry.kind,ignored:entry.notApplied??[],
      transport:{kind:t?.kind??'',url:t?.url??'',command:t?.command??'',args:t?.args??[],folder:t?.folder??''}});
  }
  return entries;
}
evaluate(mcp('test/pi-file-config.test.ts'),{assert,layerEntriesOf:compare,
  describe:(_,run)=>run(),it:(name,run)=>{assert.equal(run(),undefined);tests.push(name);}});
assert.equal(tests.length,6);
const url='https://a.example/mcp',command='worker',args=['--local'];
compare({runOn:{command,runOn:'other'},shared:{command,shared:false},auth:{url,auth:{}},
  valid:{command,protocol:version},bad:{url,protocol:'sse'},wrong:{command,args:[1]},
  timeout_ok:{url,timeout:.1},timeout_bad:{url,timeout:'2'},timeout_zero:{url,timeout:0},invalid:{url,description:2},
  windows:{command,args,cwd:'C:\\work'},share:{command,args,cwd:'\\\\server\\share'},
  posix:{command,args,cwd:'/work'},named:{url,type:'streamable-http'},both:{command,url},
  unsupported:{command,enabled:false,auth:{}},empty:{command:''},nested:{command,args:['','two words']},
  deleted:{command,cwd:'C:temp'},['a'.repeat(200)]:{command},type:{command,type:''}});
assert.equal(cases.length,51);

// Drive the real file contribution, including the keeper's update callback.
// The registration, device placement and sign-in writer are host stand-ins.
let keeper;
const device={value:''},events=[];
const signs={setTransport:async request=>{events.push(request);return request.server==='lost'?'gone':'written';}};
const self={get:key=>({device:{thing:device},signs,things:{pi:async()=>'orders'}})[key],contribute:()=>{}};
const host=evaluate(mcp('pi-file.ts'),{
  process:{platform:'linux'},McpSignIns:'signs',OneThing:'device',Things:'things',
  ThisDevice:{name:'host'},mcpPlugin:{name:'plugin',id:id=>id},McpFile:{name:'mcp.json'},
  McpServerKind:{name:'server'},KeptDeclarations:'declared',contribute:(_,id,run)=>run(self),
  keepThingsFrom:(_,file,options)=>{keeper=options;return {declarations:[]};},
  keptEntry:(_,record)=>record,layerEntriesOf:parser,pathParts:path.pathParts,isChordError:()=>false,
  placedTransport:async t=>t
},'serveMcpPiFile');
host({});
assert.equal(keeper.pointer('a/b~c'),'/mcpServers/a~1b~0c');
const placements=[];
for(const [ready,item] of [[false,{url}],[false,{command}],[false,{command,args,cwd:'/work'}],
  [true,{command,args,cwd:'/work'}],[true,{command,args,cwd:'C:\\work'}],
  [true,{url,protocol:'auto',timeout:1}],[true,{enabled:false}],[true,{url,auth:{}}]]){
  device.value=ready?'device':'';
  const read={layer:'admin',value:{mcpServers:{files:item}}};
  const entry=(await keeper.entries(read,{},{})).get('files');
  placements.push({ready,raw:JSON.stringify(item),kind:entry.kind});
  if(entry.kind==='entry'){
    await entry.entry.update('files',73,{});
    const event=events.at(-1);
    assert.equal(event.writer.generation,73);
    assert.equal(event.writer.kind,'keeper');
    assert.deepEqual(event.transport,entry.entry.prepared.transport);
    await assert.rejects(entry.entry.update('lost',74,{}),/missing/);
  }
}
assert.equal(events.length,8);
save('internal/mcpclient/testdata/pi-mcp-keeper.json',{tests,cases,placements});
console.log('PASS',tests.length,'original file tests,',cases.length,'entries,',placements.length,'placements,',events.length,'writer callbacks');
if(process.env.HASHISH_KEPT_FIXTURE&&process.env.HASHISH_TEST_KEYSTORE==='1'){
  const {keptServers}=await import('../test/integration/mcp-keeper.mjs');
  const fake=evaluate(mcp('test/fake-tools.ts'),{},'{FIRST_TOOLS,respond}');
  const httpMcp=evaluate(mcp('test/http-server.ts'),{...fake,createServer},'httpMcp');
  test('MCP local files, administrator overrides and cold restart',t=>keptServers(t,httpMcp));
}
