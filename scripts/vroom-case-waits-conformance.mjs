// Evaluate the pinned case and page helpers with explicit, synthetic test contexts.
import {posix} from 'node:path';
import {inspect} from 'node:util';
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo,mode]=process.argv.slice(2);
assert.ok(repo && process.argv.length===4 && ['--write','--check'].includes(mode));
const {revision}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.equal(revision,'24110871cb139a4a4cfb77fcec32cc6ceb147708');
const source=name=>execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',
  revision+':'+name],{encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}});
function block(text,from,to) {
  const first=text.indexOf(from),last=to ? text.indexOf(to,first+1) : text.length;
  assert.ok(first>=0 && last>first,from);
  return text.slice(first,last);
}
function load(text,entry,bindings) {
  const code=stripTypeScriptTypes(text.replace(/^export /gm,''));
  assert.doesNotMatch(code,/\bimport\s*[('"]|^\s*import\s/m);
  return Function(...Object.keys(bindings),'"use strict";\n'+code+'\nreturn '+entry+';')(...Object.values(bindings));
}

const api=path=>source('apps/roam/src/api/v1/testing/'+path+'.ts');
const chord=load(block(source('packages/chord/src/context/index.ts'),'export interface ContextKey',
  '/** Derive an independently cancellable'),'{BACKGROUND_CONTEXT,withAbortSignal}',{});
let current,before,after;
const logs=[];
const CaseWaits=load(block(api('case-waits'),'export class CaseWaits'),'CaseWaits',{getTestContext:()=>current});
const waits=load(block(api('waits'),'type Begun'),'{begin,within,pending,eventually,currentCase}',{
  CaseWaits,withAbortSignal:chord.withAbortSignal,isTestFile:()=>true,
  beforeEach:fn=>before=fn,afterEach:fn=>after=fn,console:{error:s=>logs.push(s)}
});
const {PageErrors,casePages,errorsReporter,firstLine}=load(block(api('page/page-errors'),'export class PageErrors'),
  '{PageErrors,casePages,errorsReporter,firstLine}',{...waits,inspect});
const waited=load(block(api('page/waits'),'function waited<','/**\n * The frames'),'waited',{firstLine});
const observed={error(){},warn(){}};
const recording=load(block(api('page/page-stand-ins'),'const HOLD_FAILURE =','\n}\n')+'\n}',
  'recording',{listen:()=>()=>{},console:observed,
    WARNING_LINE:load(block(api('warning-line'),'export const WARNING_LINE'),'WARNING_LINE',{})});

function start(){
  const controller=new AbortController();
  current={name:'release',controller,signal:controller.signal};
  before(current);
  return current;
}
function end(failed){
  const test=current;
  if(!failed) after(test);
  test.controller.abort();
  if(failed) after(test);
  assert.equal(waits.currentCase(),undefined);
  assert.ok(logs.length<=1);
  return logs.pop()??'';
}
const reason=signal=>signal.reason?.message??'';
const cases=[];
for(const failed of [false,true]) for(const parent of [false,true]) for(const settle of [false,true]){
  const a=start();
  const root=new AbortController();
  const child=waits.within('saved',chord.withAbortSignal(root.signal,chord.BACKGROUND_CONTEXT));
  const ticket=waits.pending(()=>'page');
  let label='first';
  const named=waits.begin(()=>label);
  const b=start();
  const other=waits.pending(()=>'other');
  current=a;
  if(parent) root.abort(new Error('parent closed'));
  if(settle){ticket.settle();ticket.settle();}
  label='last';
  const summary=end(failed);
  const late=waits.pending(()=>'late');
  const detached=waits.begin(()=>'detached');
  const signals=[child.abortSignal,ticket.signal,named,late.signal,detached,other.signal,root.signal].map(reason);
  current=b;
  cases.push({failed,parent,settle,summary,signals,sibling:end(true)});
}
const pages=[];
for(const expected of [false,true]) for(const when of ['none','host','earlier','during','later','settled']){
  start();
  const p=new PageErrors(expected), q=new PageErrors(false);
  const note=errorsReporter(p);
  note(); note(); errorsReporter(q)();
  assert.equal(casePages().length,2);
  const crash=()=>p.report('view failed\ninternal details',true);
  if(when==='earlier'){crash();crash();}
  if(when==='host') p.report('host rejected\nprivate');
  const where=()=>'review';
  const ticket=waits.pending(where);
  let finish;
  const result=waited(()=>new Promise(resolve=>{
    finish=resolve;
    if(when==='during') crash();
  }),ticket.signal,casePages(),where).then(()=>'ok',e=>e.message).finally(()=>ticket.settle());
  if(when==='later') crash();
  finish?.();
  const outcome=await result;
  if(when==='settled') crash();
  pages.push({expected,when,outcome,summary:end(true)});
  assert.deepEqual(casePages(),[]);
}
const warnings=[];
for(const allowed of [false,true]) for(const message of ['12:30 warning: missing','warning: ordinary',
  'a b warning: skip','\t warning: skip','\u00a0 warning: skip','\ufeff warning: skip','\u0085 warning: include','12 warning: '+ '🟡'.repeat(110)]){
  start();
  const page=new PageErrors(false), lines=[];
  errorsReporter(page)();
  const close=recording(e=>page.report(e),lines,allowed?'fixture':undefined,{});
  observed.warn(message);
  let failed=false;
  try{await close();}catch{failed=true;}
  warnings.push({allowed,message,failed,count:lines.length,summary:end(true)});
}
const probes=[];
for(const sequence of [['ready'],['error','ready'],['old','ready'],['predicate','ready'],['old','error','ready']]){
  start();
  let attempts=0;
  const answer=await waits.eventually(()=>{
    const value=sequence[attempts++];
    if(value==='error') throw new Error('unavailable');
    return value;
  },value=>{
    if(value==='predicate') throw new Error('not checked');
    return value==='ready';
  });
  assert.equal(attempts,sequence.length);
  probes.push({sequence,answer,summary:end(true)});
}
// Only named synthetic files are available to Pi's stack formatter. Never
// open paths from frames, even in the reference implementation.
const files={
  'billing.test.v':'  open()\n  view.wait_for(\n   "#saved",\n   fn () {\n    return true\n   })!\n  ignored()',
  'shared/review.v':'\tfirst()\r\n   check([1, 2])\r\n',
  'space here.v':'ready()',
  'limits.v':'call(\n  a\n    b\n  c\nd\ne\n)',
  'long.v':'🟡'.repeat(110),
  'single.v':'\ufeff  one() \t\nsecond()',
  'first.v':'[\n  {\n  }\n]\nnext()',
  'blank.v':'a\n\nc',
};
const root='/fixture/';
let reads=0;
const caller=load(block(api('page/waits'),'function callSite('),'callSite',{
  relative:posix.relative,process:{cwd:()=>root},fileURLToPath:s=>decodeURIComponent(new URL(s).pathname),
  readFileSync:path=>{
    assert.ok(path.startsWith(root));
    const name=path.slice(root.length);
    reads++;
    if(!Object.hasOwn(files,name))throw new Error('fixture no longer available');
    return files[name];
  }
});
const locations=[
  [],['billing.test.v:2'],['billing.test.v:1'],['space here.v:1','shared/review.v:2'],
  ['node_modules/runner/hook.v:1','src/api/v1/testing/page/waits.ts:19'],
  ['src/api/v1/testing/x.ts:2','billing.test.v:2','shared/review.v:2','node_modules/a.v:1','space here.v:1','limits.v:1'],
  ['removed.v:6','single.v:1'],['limits.v:1'],['long.v:1'],['first.v:1'],['blank.v:2'],['blank.v:4'],
  ['one/node_modules/runner/a.ts:1','single.v:1'],['shared/review.v:1','shared/review.v:1','blank.v:3'],
];
const stack=frames=>['Error','    at run (node:internal/process:1:2)',...frames.map((at,i)=>i%2
  ? '    at '+root+at+':2' : '    at test (file://'+root+at.replaceAll(' ','%20')+':9)')].join('\n');
const sites=locations.map(frames=>{
  const before=reads,description=caller(stack(frames));
  assert.ok(reads-before<=3);
  return {frames,description};
});

// Run the actual nameWaits hook. A controlled stack and timers expose
// exactly when a case reads source and terminates a polling callback.
let wrapper;
const baseline=stack(locations[5]);
class StackError extends Error {constructor(...args){super(...args);this.stack=baseline;}}
const nameWaits=load(block(api('page/waits'),'const LONGEST =','/**\n * The frames'),'nameWaits',{
  ...waits,casePages,firstLine,Error:StackError,callSite:caller,
  configure:({asyncUtilTimeout,asyncWrapper})=>{assert.equal(asyncUtilTimeout,2147483647);wrapper=asyncWrapper;}
});
nameWaits();
const hooks=[];
for(const action of ['settle','end','timeout','crash','earlier','late']){
  start();
  const p=new PageErrors(false);
  errorsReporter(p)();
  if(action==='earlier')p.report('view failed',true);
  if(action==='late')end(false);
  let ran=0,stops=0,summary='';
  const beforeReads=reads;
  const task=wrapper(()=>{
    ran++;
    if(action==='settle')return Promise.resolve('ok');
    return new Promise((_,reject)=>{
      const deadline=setTimeout(()=>{
        clearInterval(poll);
        stops++;
        reject(new Error('deadline'));
      },60000);
      const poll=setInterval(()=>{},60000);
      deadline.unref();poll.unref();
    });
  }).then(value=>value,e=>e.message);
  if(action==='crash')p.report('view failed',true);
  if(action==='end'||action==='timeout')summary=end(action==='timeout');
  const answer=await task;
  if(['settle','crash','earlier'].includes(action))summary=end(true);
  assert.equal(stops,['end','timeout','crash'].includes(action)?1:0);
  hooks.push({action,ran,stops,answer,summary,read:reads!==beforeReads});
}
// Call the actual reference formatter on the three nested V helpers.
// The fourth test frame falls outside Pi's limit. There is no source
// text for these files, so the comparison is exclusively about location.
const traced=caller(stack(['src/api/v1/testing/page/waits.ts:100','wait_trace_test.v:8',
  'wait_trace_test.v:12','wait_trace_test.v:16','wait_trace_test.v:20']));
const traceFile=new URL('../hashish/testing/testdata/pi-wait-trace.json',import.meta.url);
const traceBytes=JSON.stringify({revision,description:traced},null,2)+'\n';
if(mode==='--write')writeFileSync(traceFile,traceBytes);
else assert.equal(readFileSync(traceFile,'utf8'),traceBytes);
const siteFixture=new URL('../hashish/testing/testdata/pi-wait-sites.json',import.meta.url);
const siteBytes=JSON.stringify({revision,files,sites,hooks},null,2)+'\n';
if(mode==='--write')writeFileSync(siteFixture,siteBytes);
else assert.equal(readFileSync(siteFixture,'utf8'),siteBytes);
console.log('Vroom wait sites',sites.length,'framework hooks',hooks.length);

const result={revision,cases,pages,warnings,probes};
const fixture=new URL('../hashish/testing/testdata/pi-case-waits.json',import.meta.url);
const bytes=JSON.stringify(result,null,2)+'\n';
if(mode==='--write') writeFileSync(fixture,bytes);
else assert.equal(readFileSync(fixture,'utf8'),bytes);
console.log('Vroom case wait comparisons',cases.length,pages.length,warnings.length,probes.length);
