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

// Run Pi's own matchMedia implementation and narrow viewport hook.
// The hook stand-in returns the real subscription function and snapshot.
const mediaCode=source('media').replace(/^import [^\n]+$/gm,'').replace(/^export /gm,'');
const {StandInMedia}=Function('"use strict";\n'+stripTypeScriptTypes(mediaCode)+'\nreturn {StandInMedia}')();
const viewportCode=execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',
  revision+':apps/roam/src/api/v1/web/viewport.ts'],
  {encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}}).replace(/^import [^\n]+$/gm,'').replace(/^export /gm,'');
const views=[
  [390,844,true,true],[767,900,false,false],[768,900,false,false],[769,900,true,false],
  [1280,900,false,true],[1280,900,true,false],[768,900,true,true],[767,900,false,true],
  [240,240,true,true],[4096,4096,false,false]
].map(([width,height,phone,dark])=>({width,height,phone,dark}));
const state=({width,height,phone,dark})=>({viewport:{width,height,phone},colorScheme:dark?'dark':'light'});
const media=new StandInMedia(state(views[0]));
let made=0;
const read=Function('matchMedia','useSyncExternalStore','"use strict";\n'+stripTypeScriptTypes(viewportCode)+
  '\nreturn useNarrowViewport')(q=>{made++;return media.matchMedia(q)},(subscribe,get)=>({subscribe,get}));
assert.equal(made,0);
const first=read(),second=read();
const transitions=[];
const a=first.subscribe(()=>transitions.push('a '+first.get()));
const b=second.subscribe(()=>transitions.push('b '+second.get()));
media.set(state(views[1]));
media.set(state(views[2]));
a();
media.set(state(views[7]));
b();
media.set(state(views[3]));
assert.equal(made,1);
assert.deepEqual(transitions,['a false','b false','b true']);
media.end();
const queries=[
  '(width < 48rem)','(width <= 48rem)','(width > 768px)','(width >= 768px)',
  '(width>=47.9375rem)','(width>767.5px)','(width<=.75rem)','(min-width: 768px)',
  '(max-width:48rem)','(min-width:767)','(max-width:768.5)','(max-width:1e3px)',
  '(min-width:0x300)','(min-width:-2rem)','(min-width:1000.)','(min-width:99.9rem)',
  '(prefers-color-scheme: dark)','(prefers-color-scheme: light)','(pointer: coarse)',
  '(pointer:fine)','(hover:none)','(hover:hover)','(hover:hover) and (pointer: fine)',
  '(width < 48rem) and (prefers-color-scheme: dark) and (hover: none)',
  ' ( min-width : 24rem ) \tand\n (max-width: 48rem) ','\uFEFF( width \u00a0< 768px ) ',
  '(width < 48)','(width == 320px)','(width>1.2.3px)','(width<48 rem)','(min-width:1..5rem)',
  '(max-width:1e)','(min-width:.)','(width:100px)','(min-height: 500px)','screen',
  '(orientation:portrait)','(pointer: COARSE)','(pointer: fine)and(hover:hover)',
  '(hover: none) or (hover: hover)','(hover: none), (pointer: coarse)',''
];
const lists=queries.map(q=>media.matchMedia(q));
const answersAt=views.map(v=>{media.set(state(v));return lists.map(list=>list.matches)});
media.set(state(views[0]));
const stream=[],updates=[],handlers=new Map();
function listener(id) {
  if(!handlers.has(id))handlers.set(id,e=>stream.push(id+' '+e.media+' '+e.matches));
  return handlers.get(id);
}
for(const [op,num=0,key=''] of [
  ['add',0,'a'],['add',0,'a'],['add',0,'b'],['on',0,'hook'],['add',16,'scheme'],['add',18,'pointer'],
  ['view',1],['view',2],['view',2],['remove',0,'a'],['view',0],['remove',0,'b'],['view',3],
  ['add',0,'c'],['view',2],['view',1],['end'],['view',4],['add',0,'a'],['view',7],
  ['remove',0,'missing'],['add',16,'scheme'],['view',6],['end'],['view',9],
]) {
  if(op==='view')media.set(state(views[num]));
  if(op==='end')media.end();
  if(op==='add')lists[num].addEventListener('change',listener(key));
  if(op==='remove')lists[num].removeEventListener('change',listener(key));
  if(op==='on')lists[num].onchange=listener(key);
  updates.push({op,num,key,events:stream.splice(0)});
}
const output=new URL('../hashish/testing/testdata/pi-page-media.json',import.meta.url);
const recording=JSON.stringify({revision,views,queries,matches:answersAt,updates,transitions},null,2)+'\n';
if(mode==='--write')writeFileSync(output,recording);
else assert.equal(readFileSync(output,'utf8'),recording);
console.log('Vroom media',queries.length*views.length,'answers,',updates.length,'steps,',
  updates.flatMap(r=>r.events).length,'listener events,',transitions.length,'shared viewport notifications');

// Run the original callbacks in Chromium in the isolated comparison job.
// A native-only checkout can still check the pin and recorded inputs.
const editSource=source('insert-text');
const editTests=execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',
  revision+':apps/roam/test/insert-text.test.tsx'],
  {encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}});
const mentionTests=execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',
  revision+':apps/roam/plugins/mentions/test/web.stand-ins.test.tsx'],
  {encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}});
const mentionType=stripTypeScriptTypes(mentionTests.slice(mentionTests.indexOf('const field = () =>'),
  mentionTests.indexOf('/** Picks suggestion')));
assert.ok(mentionType.includes('async function type('));
const implementation=stripTypeScriptTypes(editSource.slice(editSource.indexOf('export function insertText('))
  .replace('export function insertText','function applyText'));
const callbacks=stripTypeScriptTypes(editTests.slice(editTests.indexOf('function recorded(')));
for(const code of [implementation,callbacks,mentionType])assert.doesNotMatch(code,/\bimport\s*[('"]|^\s*import\s/m);
const editFile=new URL('../hashish/testing/testdata/pi-insert-text.json',import.meta.url);
const {createHash}=await import('node:crypto');
const digest=createHash('sha256').update(editSource).update(editTests).update(mentionTests).digest('hex');
if(process.env.CHROMIUM_PATH||mode==='--write'||process.env.HASHISH_INDEXEDDB_BROWSER==='1') {
  const {compareInsertText}=await import('../test/integration/insert-text-reference.mjs');
  const traces=await compareInsertText(implementation,callbacks,mentionType);
  const text=JSON.stringify({revision,digest,traces},null,2)+'\n';
  if(mode==='--write')writeFileSync(editFile,text);
  else assert.equal(readFileSync(editFile,'utf8'),text);
  console.log('Vroom insertText, 4 original cases and',traces.length,'Chromium edits');
} else {
  const saved=JSON.parse(readFileSync(editFile,'utf8'));
  assert.equal(saved.revision,revision);
  assert.equal(saved.digest,digest);
  assert.equal(saved.traces.length,17);
  console.log('Checked insertText pin only. Set CHROMIUM_PATH to replay DOM edits.');
}

const worldSources=['src/api/v1/testing/page-world.ts','test/page-tools.ts','test/page-world.test.ts',
  'src/api/v1/testing/kind-server.ts','src/things/contract.ts','src/api/v1/testing/identities.ts']
  .map(file=>execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',
    revision+':apps/roam/'+file],{encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}}));
const worldDigest=createHash('sha256').update(JSON.stringify(worldSources)).digest('hex');
const worldFile=new URL('../hashish/testing/testdata/pi-page-world.json',import.meta.url);
const liveWorld=!!process.env.CHROMIUM_PATH||mode==='--write'||process.env.HASHISH_INDEXEDDB_BROWSER==='1';
const {compareWorld}=await import('../test/integration/world-reference.mjs');
const worldData=await compareWorld(worldSources,liveWorld);
const worldPin={revision,digest:worldDigest,...worldData};
if(mode==='--write')writeFileSync(worldFile,JSON.stringify(worldPin,null,2)+'\n');
else {
  const saved=JSON.parse(readFileSync(worldFile,'utf8'));
  if(!liveWorld)delete saved.attributes;
  assert.deepEqual(saved,worldPin);
}
console.log('Vroom pageWorld',worldPin.results.length,'identity cases,',
  liveWorld?'pinned Chromium attribute test and document reset':'set CHROMIUM_PATH for attribute replay');
