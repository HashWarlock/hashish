// Pinned Pi parsers, server selection and switch policy. The only files
// read are git blobs. No user's MCP files, devices or servers are opened.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {evaluate, revision, save, source} from './lib-pinned-roam.mjs';

const mcp=name=>source('plugins/mcp/'+name);
const pkg=name=>execFileSync('git',['--no-replace-objects','-C',process.argv[2],'cat-file','blob',
  revision+':packages/mcp/src/'+name],{encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}});
const version=pkg('protocol/types.ts').match(/export const STATELESS_PROTOCOL_VERSION = "([^"]+)"/)[1];
const base=pkg('config.ts');
assert.ok(base.indexOf('const SERVER_NAME')>0);
const parse=evaluate(base.slice(base.indexOf('const SERVER_NAME'))+'\n'+mcp('file-entries.ts')+'\n'+mcp('file-config.ts'),
  {STATELESS_PROTOCOL_VERSION:version},'{parseMachineFile,parseProjectFile,locationConfig,sameServer}');

// Exercise the complete synchronous upstream file-config test module
// against its own parser before comparing the narrower approved V set.
let referenceTests=0;
evaluate(mcp('test/file-config.test.ts'),{
  ...parse,assert,describe:(_,run)=>run(),it:(_,run)=>{assert.equal(run(),undefined);referenceTests++}
});
assert.equal(referenceTests,17);

const defaults=evaluate(mcp('files-kind.ts').match(/export const FIRST_SWITCHES:[^;]+;/)[0],{},'FIRST_SWITCHES');
let policy;
const serve=evaluate(mcp('mcp-files.ts'),{
  FIRST_SWITCHES:defaults,SWITCHES:{},McpFilesKind:{},McpFilesStore:{},
  thingServer:(_,kind,hooks)=>{policy=hooks.policy}
},'serveMcpFiles');
serve({});
assert.deepEqual(policy.lock.withholds,['edit']);
let stored;
const ctx={get:async()=>({
  switches:{get:()=>stored},set:({switches})=>{stored={...defaults,...stored,...switches}}
})};
const initial=await policy.value.read('products',ctx);
assert.deepEqual(initial,{machineFile:true,projectFile:false});
const writes=[];
for(const patch of [{projectFile:true},{machineFile:false},{projectFile:false},{machineFile:true},{machineFile:false,projectFile:true}]){
  const applied=await policy.value.apply('products',patch,ctx);
  assert.deepEqual(Object.keys(applied),Object.keys(patch));
  writes.push({patch:JSON.stringify(patch),...await policy.value.read('products',ctx)});
}
const file=servers=>JSON.stringify({mcpServers:servers});
const local={command:'ext.mcp-files'},tasks={command:'ext.tasks'},web={url:'https://tools.example.org/mcp'};
const machine=file({fake:local,web}),project=file({fake:{enabled:false},tasks});
const rows=[];
function probe(machine,project='',machineFile=true,projectFile=false) {
  const a=machineFile?parse.parseMachineFile(machine):undefined;
  const b=projectFile?parse.parseProjectFile(project,a?.servers??[]):undefined;
  const result=parse.locationConfig(a,b);
  rows.push({machine,project,machineFile,projectFile,
    names:result.servers.map(s=>s.name),rejected:result.problems.length});
}
for(const m of [true,false])for(const p of [true,false])probe(machine,project,m,p);
for(const enabled of [true,false])for(const override of [undefined,true,false]){
  probe(file({fake:{...local,enabled}}),file({fake:{enabled:override},tasks}),true,true);
}
for(const t of ['', '   ', '\ufeff{}', '{no', '[]', '{"mcpServers":[]}', file({web:{...web,type:'http'}}),
  file({fake:{...local,type:'stdio',args:[],description:'Review'},web:{...web,enabled:false}}),
  file({'a-b':{command:'ext.left'},a_b:{command:'ext.right'}})])probe(t);
for(const bad of [{auth:{}},{oauth:{}},{headers:{}},{shared:true},{runOn:'remote'},{enabled:1},{type:'sse'}]){
  probe(file({fake:local,web:{...web,...bad}}));
}
for(const config of [{fake:local},{web:{enabled:false,type:'http'}},{fake:{enabled:false,other:true}},
  {missing:{enabled:false}},{fake:{enabled:1}},{fake:{enabled:false},web:{enabled:false}},
  {fake:{enabled:false},tasks:{...tasks,enabled:false}}])probe(machine,file(config),true,true);
probe(file({'a-b':{command:'ext.left'}}),file({a_b:{command:'ext.right'}}),true,true);
assert.equal(rows.length,34);
assert.ok(rows.some(r=>r.names.length===2)&&rows.some(r=>r.rejected&&r.names.length));

// Exercise Pi's worker/read admissions, last-writer selection and
// reporter presence using a small synchronous watchable implementation.
const own=mcp('own.ts'), board=mcp('file-board.ts');
const constant=value=>({value});
const shared={constant,allow:()=>true,deny:()=>false};
const ownWorker=evaluate(own.slice(own.indexOf('const OWN_WORKER:'),own.indexOf('/** Resolves once \x60watchable')),
  shared,'ownWorker');
const members={};
const serveBoard=evaluate(board.slice(board.indexOf('export function serveFileBoard')),{
  ...shared,ownWorker,callerKey:p=>p.kind,SessionAccess:'access',
  FileReporters:'index',FileBoard:'board',McpFileReport:'write',McpFileStatus:'read'
},'serveFileBoard');
const refs=constant([]);
serveBoard({references:()=>refs,serve:(id,build,security)=>{members[id]={build,...security}}});
const boards=new Map();
const self={
  writable:value=>({value,set(x){this.value=x}}),
  derive:(items,calc)=>({get value(){return calc(items.map(i=>i.value))}}),
  get:(id,{session})=>{
    if(id==='access')return {answer:constant(member?true:null)};
    if(id==='index')return index;
    if(id==='board'){
      if(!boards.has(session))boards.set(session,members.board.build({session},self));
      return boards.get(session);
    }
    throw Error(id);
  }
};
const index=members.index.build({},self);
const admissions=[];
let member;
for(const [kind,here] of [['server',true],['person',true],['person',false],['worker',true],['worker',false]]){
  member=here;
  const principal={kind,session:here?'one':'two'};
  admissions.push({kind,here,read:members.read.admit({session:'one'},principal,self).value,
    write:members.write.admit({session:'one'},principal,self).value});
}
const state=[];
const lookup=(id,session)=>members[id].build({session},null,null,self);
for (const [op,session,who] of [
  ['bind','one','a'],['report','one','a'],['bind','one','b'],['close','one','a'],
  ['report','one','b'],['bind','two','c'],['report','two','c'],['reset','one','b'],
  ['report','two','c'],['report','one','b'],['close','one','b'],['close','two','c']
]){
  if(op==='bind')refs.value.push({params:{session},incarnation:who});
  if(op==='close')refs.value=refs.value.filter(r=>r.incarnation!==who);
  if(op==='report')await lookup('write',session).report({status:{kind:'known'}},{incarnation:who});
  if(op==='reset')boards.clear();
  const show=id=>lookup('read',id).status.value?.kind??'missing';
  state.push({op,session,who,one:show('one'),two:show('two')});
}
assert.equal(admissions.filter(v=>v.write).length,1);
assert.equal(admissions.filter(v=>v.read).length,2);
assert.equal(state.filter(v=>v.one==='known').length,6);
assert.equal(state.filter(v=>v.two==='known').length,4);
save('internal/mcpclient/testdata/pi-mcp-files.json',{initial,writes,rows,admissions,state});
console.log('PASS Pi file config',referenceTests,'source tests,',rows.length,'selections,',writes.length,'partial writes,',admissions.length,'role pairs and',state.length,'report states');
