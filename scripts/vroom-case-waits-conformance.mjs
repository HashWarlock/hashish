// Evaluate the pinned case and page helpers with explicit, synthetic test contexts.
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
const result={revision,cases,pages,warnings,probes};
const fixture=new URL('../hashish/testing/testdata/pi-case-waits.json',import.meta.url);
const bytes=JSON.stringify(result,null,2)+'\n';
if(mode==='--write') writeFileSync(fixture,bytes);
else assert.equal(readFileSync(fixture,'utf8'),bytes);
console.log('Vroom case wait comparisons',cases.length,pages.length,warnings.length,probes.length);
