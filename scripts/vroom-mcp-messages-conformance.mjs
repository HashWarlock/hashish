// Pi MCP catalog, transport comparisons and problem mapping (MIT).
// Use the pinned Chord message formatter and the upstream catalog test.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync} from 'node:fs';
import {evaluate,source,save,revision} from './lib-pinned-roam.mjs';
import {translationReference} from './vroom-translations-reference.mjs';

const git=(...args)=>execFileSync('git',['--no-replace-objects','-C',process.argv[2],...args],
  {encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}});
const {projects}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
const chord=await translationReference(git,revision,projects);
const plugin=name=>({messages:rows=>chord.defineMessages(name,rows)});
const read=file=>source('plugins/mcp/'+file+'.ts');
const mcpPlugin=evaluate(read('plugin'),{plugin},'mcpPlugin');
const messages=evaluate(read('messages'),{mcpPlugin},'messages');
const checkCatalog=evaluate(source('test/things/catalog.ts'),{assert,plugin},'checkCatalog');
const original=messages.translations[0].messages;
const other=Object.fromEntries(Object.keys(original).map(k=>[k,'xx '+k]));
const translated=plugin(messages.namespace).messages({de:other,en:original});
const labels=Object.entries(original).map(([key,val])=>{
  const arity=typeof val==='function'?val.length:0;
  assert.ok(arity===0||arity===1);
  const args=arity?[1]:[];
  assert.ok(messages(key,...args).length>0);
  return {key,arity,translated:translated(key,...args)};
});

const tests=[];
const base={assert,describe:(_,fn)=>fn(),it:(name,fn)=>{fn();tests.push(name);}};
evaluate(read('test/messages.test'),{...base,messages,checkCatalog});
const own=read('own');
const readFn=(name,end)=>{
  const i=own.indexOf('export function '+name),j=own.indexOf(end,i);
  assert.ok(i>0&&j>i);return evaluate(own.slice(i,j),{},name);
};
const same=readFn('sameTransport',"/** The MCP server's sign-in");
const problem=readFn('statusProblem','/** Whether');
const transports=[],statuses=[];
evaluate(read('test/contract.test'),{...base,ids:{folder:x=>x},
  sameTransport:(a,b)=>{const equal=same(a,b);transports.push({a,b,equal});return equal;},
  statusProblem:input=>{
    const result=problem(input);
    statuses.push({status:input.kind,provided:!!input.problem,key:result?.message.key??''});return result;
  }});

// Remote errors in the upstream tests are native Error instances. Distinct
// classes stand in for worker error types when probing instanceof branches.
const errors=Object.fromEntries(['ConnectionClosed','Error','Http','InitializeRejected','SessionExpired','Timeout']
  .map(name=>['Mcp'+name+(name==='Error'?'':'Error'),class extends Error{}]));
const {problemOf,UNREACHABLE}=evaluate(read('problems'),{messages},'{problemOf,UNREACHABLE}');
evaluate(read('test/problems.test'),{...base,...errors,problemOf});
assert.deepEqual([tests.length,transports.length,statuses.length],[7,5,3]);
const cases=[];
function classify(kind,error,transport='http',code='',status=0){
  const result=problemOf(error,transport,'',errors);
  cases.push({kind,transport,code,status,key:result.message.key});
}
for(const code of [...UNREACHABLE,'ENOENT','EACCES','not_supported','unknown']){
  classify('request',Object.assign(Error(code),{code}),'http',code);
}
for(const [kind,Type] of [['closed',errors.McpConnectionClosedError],['expired',errors.McpSessionExpiredError],
  ['initialize',errors.McpInitializeRejectedError],['timeout',errors.McpTimeoutError],['rpc',errors.McpError]]){
  for(const mode of ['stdio','http'])classify(kind,new Type('example'),mode);
}
for(const status of [200,301,399,400,401,429,503]){
  classify('http',Object.assign(new errors.McpHttpError(),{status}),'http','',status);
}
classify('fetch',new TypeError('fetch failed'));
classify('lost',new Error('pi-env connection lost'));
save('internal/mcpclient/testdata/pi-mcp-messages.json',{tests,labels,transports,statuses,cases});
console.log('PASS',tests.length,'original tests,',labels.length,'catalog keys,',transports.length,
  'transport comparisons,',statuses.length,'statuses and',cases.length,'failure classifications');
