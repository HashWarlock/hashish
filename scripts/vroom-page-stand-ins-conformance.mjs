// Run the pinned test helpers in memory. History uses a synthetic origin.
// No plugin source, URLs, credentials or browser profiles are opened.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo,mode]=process.argv.slice(2);
assert.ok(repo && process.argv.length===4 && ['--write','--check'].includes(mode));
const revision='24110871cb139a4a4cfb77fcec32cc6ceb147708';
function source(name) {
  return execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',
    revision+':apps/roam/src/api/v1/testing/page/'+name+'.ts'],
    {encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}});
}
const helpers=['origin','calls','recorded-window'].map(name=>source(name)
  .replace(/^import [^\n]+$/gm,'').replace(/^export /gm,'')).join('\n');
const {RecordedWindow,StandInCalls,ORIGIN}=Function('"use strict";\n'+stripTypeScriptTypes(helpers)+
  '\nreturn {RecordedWindow,StandInCalls,ORIGIN}')();
assert.equal(ORIGIN,'http://pi.test');
const calls=new StandInCalls((call,ctx)=>{
  if(call.method==='read')return [ctx.case,call.params.id,call.args];
  if(call.method==='write')return null;
  if(call.method==='refuse')throw new Error('Refused');
});
const answers=[];
for(const [op,method] of [['record','read'],['respond','read'],['answer','write'],
    ['answer','missing'],['answer','refuse'],['answer','read']]) {
  const call={contract:'billing',method,params:{id:42},args:'invoice'};
  let value='',failure='';
  try {value=JSON.stringify(await calls[op](call,{case:'case-a'}))??''} catch(e) {failure=e.message}
  answers.push({op,method,value,failure,log:calls.log.map(c=>c.method)});
}

const start=[{url:'/old',sameDocument:false},{url:'/billing'},{url:'/audit'}];
const steps=[
  ['back',-1],['replace','/older','{"title":"Archive"}'],['pop',2],
  ['back',-1],['go','e0'],['turn'],['go','e2'],['pop',1],['turn'],
  ['go','e2'],['push','/new','{"roamSheet":null}'],['turn'],['replace','','false'],
  ['push','','null'],['update'],['go','absent'],['turn'],['back',-2147483648],
  ['pop',2147483647],['back',1],['go','e1'],['end'],['turn'],['go','e0'],
  ['push','/ignored','null'],['replace','/ignored','null'],['pop',-1],['end']
];
let win,nav='',moves=0,events=[],pending,key;
function emit(kind,entry,info='') {
  events.push({kind,navigation:nav,url:new URL(entry.url,ORIGIN).pathname,index:entry.index,
    key:entry.key,id:entry.id,info});
}
win=new RecordedWindow(start,1,null,()=>{
  for(;moves<win.moves.length;moves++) {
    const move=win.moves[moves];
    assert.equal(move.to,win.url);
    nav=move.kind;
    emit('move',win.navigation.currentEntry);
  }
  emit('land',win.navigation.currentEntry);
});
win.navigation.addEventListener('navigate',event=>{
  nav=event.navigationType;
  emit('navigate',win.navigation.currentEntry,event.info);
});
win.navigation.addEventListener('currententrychange',event=>{
  assert.equal(event.navigationType??'',nav);
  emit('change',event.from);
});
win.addEventListener('popstate',()=>emit('popstate',win.navigation.currentEntry));
const history=[];
for(const [op,input='',state='null'] of steps) {
  let failure='';
  const left=win.navigation.currentEntry;
  events=[];
  nav='';
  switch(op) {
    case 'push':win.history.pushState(JSON.parse(state),'',input||undefined);break;
    case 'replace':win.history.replaceState(JSON.parse(state),'',input||undefined);break;
    case 'go':{
      key=input;
      const attempt=win.navigation.traverseTo(key,{info:'testing'});
      assert.equal(attempt.committed,attempt.finished);
      pending=attempt.committed.then(()=>'',e=>e.message);
      if(history.some(h=>h.op==='end')) {failure=await pending;pending=undefined}
      break;
    }
    case 'turn':if(pending){failure=await pending;pending=undefined}break;
    case 'pop':case 'back':case 'end':
      if(op==='end')win.end();else win.traverse(input,op==='pop'?'popstate':'both');
      if(pending) {
        assert.equal(await pending,'AbortError');
        pending=undefined;
        events.unshift({kind:'abort',navigation:'traverse',url:new URL(left.url).pathname,
          index:left.index,key:left.key,id:left.id,info:key});
      }
      break;
    case 'update':win.updateNavigationState();break;
    default:assert.fail(op);
  }
  history.push({op,input:String(input),state,failure,index:win.index,events,calls:[...win.calls],
    slots:win.entries.map(e=>({location:{path:e.url,state:JSON.stringify(e.state),same_document:e.sameDocument},
      key:e.key,id:e.id}))});
}
const out=new URL('../hashish/testing/testdata/pi-page-stand-ins.json',import.meta.url);
const body=JSON.stringify({revision,answers,history},null,2)+'\n';
if(mode==='--write')writeFileSync(out,body);
else assert.equal(readFileSync(out,'utf8'),body);
console.log('Vroom page stand-ins',answers.length,'call cases,',history.length,'steps,',
  history.reduce((total,h)=>total+h.events.length,0),'history events');
