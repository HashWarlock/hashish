// Register the statically declared SDK bindings from the pinned provider
// modules. Replay Pi's own synthetic streaming provider on each chat pair.
// No account, vendor endpoint, generated model catalog or credential required.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';
const [repo,mode]=process.argv.slice(2);
assert.ok(repo && process.argv.length===4 && ['--write','--check'].includes(mode));
const revision='24110871cb139a4a4cfb77fcec32cc6ceb147708';
const tree=revision+':packages/ai';
const git=(...args)=>execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}
});
assert.equal(git('rev-parse','--verify',tree).trim(),'632bae16d2937e4e72c73f8065d75cf1525757fc');
const file=name=>git('cat-file','blob',tree+'/src/'+name+'.ts');
const types=file('types');
function names(name) {
  const part=types.split('export type '+name+' =')[1].split(';')[0];
  return [...part.matchAll(/"([\w-]+)"/g)].map(m=>m[1]);
}
const providers=names('KnownProvider'),chat=names('KnownApi'),classifier=names('KnownClassifierApi');
const routes=[];
for(const provider of providers) {
  const source=file('providers/'+provider);
  const apis=[...new Set([...source.matchAll(/from "\.\.\/api\/([\w-]+)\.lazy\.ts"/g)].map(m=>m[1]))].sort();
  for(const api of apis) {
    if(!chat.includes(api)&&!classifier.includes(api))continue;
    routes.push({provider,api,kind:chat.includes(api)?1:2});
  }
  assert.ok(routes.some(r=>r.provider===provider),provider);
}
assert.deepEqual(new Set(routes.filter(r=>r.kind===1).map(r=>r.api)),new Set(chat));
const table=[
  'module durable','','// Generated from the pinned Pi provider modules. See scripts/vroom-pi-providers-conformance.mjs.',
  '// 1 accepts an assistant event stream. 2 accepts a classifier result.',
  'fn pi_binding(provider string, api string) int {',
  "\treturn match provider + '/' + api {",
  ...routes.map(r=>"\t\t'"+r.provider+"/"+r.api+"' { "+r.kind+" }"),
  '\t\telse { 0 }','\t}','}',''
].join('\n');
function section(text,first,last) {
  const i=text.indexOf(first),j=text.indexOf(last,i+first.length);
  assert.ok(i>=0 && j>i,first);
  return text.slice(i,j);
}
const faux=file('providers/faux');
const code=[
  file('utils/streaming-json').replace(/^import .*;$/gm,'').replace(/^export /gm,''),
  section(faux,'const DEFAULT_USAGE','export interface FauxModelDefinition'),
  section(faux,'function estimateTokens(','function cloneMessage('),
  section(faux,'function createErrorMessage(','export function createFauxCore('),
].join('\n');
const {streamWithDeltas,withUsageEstimate,createErrorMessage}=Function(stripTypeScriptTypes(code)+
  '\nreturn {streamWithDeltas,withUsageEstimate,createErrorMessage}')();
const examples={};
let frames=0;
const zero={input:0,output:0,cacheRead:0,cacheWrite:0,totalTokens:0,
  cost:{input:0,output:0,cacheRead:0,cacheWrite:0,total:0}};
for(const {provider,api,kind} of routes) {
  const model='test/'+provider;
  const id={provider,api,model};
  const cases=[];
  if(kind===1) {
    for(const reason of ['stop','toolUse','error']) {
      const content=[{type:'thinking',thinking:'Approved status summary.'},{type:'text',text:'Billing is ready.'}];
      if(reason==='toolUse')content.push({type:'toolCall',id:'call1',name:'lookup',arguments:{product:'billing'}});
      const message=reason==='error'?{...createErrorMessage('redacted-fixture-diagnostic',api,provider,model),timestamp:1}:
        withUsageEstimate({role:'assistant',...id,content,stopReason:reason,timestamp:1},
          {messages:[{role:'user',content:'Check Billing'}]},{},new Map());
      const trace=[];
      let ended;
      await streamWithDeltas({push:evt=>trace.push(structuredClone(evt)),end:x=>{ended=x}},message,1,1);
      assert.deepEqual(ended,message);
      assert.equal(trace.at(-1).reason,reason);
      cases.push({reason,trace,usage:message.usage});
    }
  } else {
    // Pi's boolean classifier result has no stream or assistant blocks.
    for(const reason of ['stop','error']) {
      const usage={...zero,input:3,output:reason==='stop'?1:0,totalTokens:reason==='stop'?4:3};
      const answers=reason==='stop'?{approved:{type:'bool',probability:0.75}}:{};
      const result={...id,answers,stopReason:reason,usage,timestamp:1};
      if(reason==='error')result.errorMessage='redacted-fixture-diagnostic';
      cases.push({reason,trace:[result],usage});
    }
  }
  frames+=cases.reduce((sum,c)=>sum+c.trace.length,0);
  // Content is identical across synthetic SDK calls. Store traces once and
  // assert exact agreement after removing the three substituted identities.
  const normalized=JSON.stringify(cases,(name,v)=>['provider','api','model'].includes(name)?'@'+name+'@':v);
  if(examples[kind]) assert.equal(normalized,examples[kind]);
  else examples[kind]=normalized;
}
const dir=new URL('../hashish/internal/durable/',import.meta.url);
for(const [name,data] of [['pi_provider_routes.v',table],['testdata/pi-providers.json',JSON.stringify({
  revision,routes,frames,chat:JSON.parse(examples[1]),classifier:JSON.parse(examples[2])
},null,2)+'\n']]) {
  const dest=new URL(name,dir);
  if(mode==='--write')writeFileSync(dest,data);
  else assert.equal(readFileSync(dest,'utf8'),data);
}
console.log('Vroom provider SDK',providers.length,'providers,',routes.filter(r=>r.kind===1).length,
  'chat pairs,',routes.filter(r=>r.kind===2).length,'classifier pairs,',frames,'events');
