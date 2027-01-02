// Only this process sees Pi's test globals. No resources, user plugins or
// scripts are loaded in jsdom. The separate V suite consumes the observations.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {createHash} from 'node:crypto';
import {getEventListeners} from 'node:events';
import {readFileSync,writeFileSync} from 'node:fs';
import {createRequire,stripTypeScriptTypes} from 'node:module';
import {setFlagsFromString} from 'node:v8';
import {runInNewContext} from 'node:vm';

const [repo,mode]=process.argv.slice(2);
assert.ok(repo && process.argv.length===4 && ['--check','--write'].includes(mode));
const revision='24110871cb139a4a4cfb77fcec32cc6ceb147708';
const imports=createRequire(new URL('../test/integration/package.json',import.meta.url));
const {JSDOM}=imports('jsdom');
assert.equal(imports('jsdom/package.json').version,'31.0.1');
function source(path) {
  return execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',revision+':apps/roam/'+path],
    {encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}});
}
function expose(src,bindings,names) {
  const code=stripTypeScriptTypes(src.replace(/^import .*$/gm,'').replace(/^export /gm,''));
  assert.doesNotMatch(code,/\bimport\s*[(\x27"]|^\s*import\s/m);
  return Function(...Object.keys(bindings),'"use strict";\n'+code+'\nreturn {'+names+'}')( ...Object.values(bindings));
}
const [origin,historyImpl,windowImpl,suite,until]=[
  ...['origin','recorded-window','window'].map(s=>'src/api/v1/testing/page/'+s+'.ts'),
  'test/stand-in-window.test.tsx','test/until.ts'
].map(source);
const digest=createHash('sha256').update(JSON.stringify([origin,historyImpl,windowImpl,suite,until])).digest('hex');
const {openWindow,RecordedWindow}=expose([origin,historyImpl,windowImpl].join('\n'),{JSDOM},'openWindow,RecordedWindow');
const {collected}=expose(until.slice(until.indexOf('export async function collected'),until.indexOf('/** A deadline')),
  {setFlagsFromString,runInNewContext},'collected');

// Only the page entry points used by this test file. A synthetic click
// delivers the two pointer events. No hit testing or focus is inferred.
function pageStandIns({address='/',sizes=[]}) {
  const recorded=new RecordedWindow([{url:address}],0,null,url=>dom.reconfigure({url:new URL(url,location.origin).href}));
  const dom=openWindow(address,{history:recorded.history,navigation:recorded.navigation},sizes);
  const errors=[];
  dom.window.addEventListener('error',e=>errors.push(e.message));
  return {
    user:{click:async button=>{
      for(const type of ['pointerdown','pointerup'])button.dispatchEvent(new window.PointerEvent(type,{bubbles:true,pointerId:1}));
    }},
    errors,close(){recorded.end();dom.window.close()}
  };
}
const cases=[];
expose(suite,{assert,getEventListeners,context:{},pageStandIns,collected,
  describe:(_,body)=>body(),it:(name,body)=>cases.push({name,body})},'');
assert.equal(cases.length,11);
for(const {name,body} of cases){
  const after=[];
  try {await body({after:fn=>after.push(fn)})}
  catch(error){console.error(name);throw error}
  finally {for(const fn of after.reverse())await fn()}
  console.log('passed',name);
}

const sizes=[{selector:'[data-scroller]',height:800,width:600},{selector:'[data-wide]',width:300}];
const page=pageStandIns({sizes});
const dimensions=[];
for(const attrs of [['scroller'],['wide'],['wide','scroller'],[]]) {
  const el=document.createElement('div');
  for(const attr of attrs)el.setAttribute('data-'+attr,'');
  document.body.append(el);
  dimensions.push([el.clientHeight,el.clientWidth]);
}
const signals=[];
for(const action of ['aborted','removed','once','held','pre-aborted']) {
  const controller=new AbortController(),signal=controller.signal;
  const count=()=>getEventListeners(signal,'abort').length;
  let hits=0;
  const heard=()=>hits++;
  if(action==='pre-aborted')controller.abort();
  for(const kind of ['x','y','z'])document.addEventListener(kind,heard,{signal,once:action==='once'});
  const subscribed=count();
  if(action==='aborted')controller.abort();
  if(action==='removed')document.removeEventListener('x',heard);
  for(let i=0;i<2;i++)document.dispatchEvent(new Event('x'));
  signals.push({action,subscribed,hits,remaining:count(),signal});
}
const captures=[];
for(const kind of ['pointermove','pointerup','pointercancel']) {
  for(const stop of [false,true])for(const transfer of [false,true]){
    const first=document.createElement('button'),second=document.createElement('div');
    document.body.append(first,second);
    const seen=()=>[first.hasPointerCapture(1),second.hasPointerCapture(1),first.hasPointerCapture(2)];
    first.setPointerCapture(1);first.setPointerCapture(2);
    const before=seen();
    if(transfer){second.setPointerCapture(1);first.releasePointerCapture(1)}
    let local=[],later=[];
    first.addEventListener(kind,e=>{local=seen();if(stop)e.stopPropagation()});
    const last=()=>{later=seen()};
    window.addEventListener(kind,last);
    first.dispatchEvent(new window.PointerEvent(kind,{pointerId:1,bubbles:true}));
    window.removeEventListener(kind,last);
    const after=seen();
    second.releasePointerCapture(1);first.releasePointerCapture(1);first.releasePointerCapture(2);
    captures.push({kind,stop,transfer,before,local,later,after,released:seen()});
    first.remove();second.remove();
  }
}
assert.deepEqual(page.errors,[]);
page.close();
for(const row of signals){
  row.closed=getEventListeners(row.signal,'abort').length;
  delete row.signal;
}
const out=new URL('../hashish/testing/testdata/pi-page-window.json',import.meta.url);
const body=JSON.stringify({revision,digest,dimensions,signals,captures})+'\n';
if(mode==='--write')writeFileSync(out,body);
else assert.equal(readFileSync(out,'utf8'),body);
console.log('Vroom window',cases.length,'Pi cases,',dimensions.length,'sizes,',signals.length,'signals,',captures.length,'pointer dispatches');
