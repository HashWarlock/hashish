// Invoke the pinned browser's event and input methods against a fake DevTools
// connection. Live contexts are exercised separately in browser-sessions.mjs.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo,mode]=process.argv.slice(2);
assert.ok(repo && process.argv.length===4 && ['--write','--check'].includes(mode));
const revision='24110871cb139a4a4cfb77fcec32cc6ceb147708';
const tree=revision+':apps/roam';
const git=(...args)=>execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}
});
assert.equal(git('rev-parse','--verify',tree).trim(),'09930b9dc08cb858b6890b412fc852a84f9ed35b');
const src=f=>git('cat-file','blob',tree+'/src/api/v1/testing/'+f+'.ts');
const text=src('browser');
function method(name) {
  const begin=text.indexOf('\n\t'+name);
  const end=text.indexOf('\n\t}',begin);
  assert.ok(begin>0 && end>begin,name);
  return text.slice(begin,end+3);
}
const body=[
  src('warning-line').replace('export const','const'),
  ...['PHONE','DESKTOP'].map(n=>text.split('\n').find(l=>l.startsWith('export const '+n+':')).slice(7)),
  text.slice(text.indexOf('function argText('),text.indexOf('\n}',text.indexOf('function argText('))+2),
  'class Driver { #loads=0;#loaded=new Set();#warningsAllowed;#bars={width:0,height:0};#touch=false;',
  'console=[];errors=[];warnings=[];calls=[]; async call(op,data){this.calls.push([op,data]);return {windowId:1}}',
  'async click(s){this.calls.push(["click",s]);} feed(m){this.#received(m)}',
  ...['#received(','allowWarnings(','async size(','async colorScheme(','async type(','enter()','escape()','async #key('].map(method),
  '}'
].join('\n');
const {Driver,PHONE,DESKTOP}=Function(stripTypeScriptTypes(body)+'\nreturn {Driver,PHONE,DESKTOP}')();
const views=[];
for(const [view,dark] of [[DESKTOP,false],[PHONE,true]]) {
  const driver=new Driver();
  await driver.size(view);
  await driver.colorScheme(dark?'dark':'light');
  await driver.type('#input','hello');
  await driver.enter();
  await driver.escape();
  const metric=driver.calls.find(([op])=>op==='Emulation.setDeviceMetricsOverride')[1];
  const [scheme]=driver.calls.find(([op])=>op==='Emulation.setEmulatedMedia')[1].features;
  const inputs=driver.calls.filter(([op,data])=>op==='click'||op==='Input.insertText'||data?.type==='keyDown')
    .map(([op,data])=>op==='click'?data:data.key??data.text);
  views.push({width:metric.width,height:metric.height,phone:metric.mobile,dark:scheme.value==='dark',inputs});
}
const traces=[];
for(const allow of [false,true]) {
  const driver=new Driver();
  if(allow)driver.allowWarnings('fixture');
  const events=[];
  for(const [kind,value] of [['error','fixture error'],['warning','ordinary warning'],['warning','12:00 warning: missing read'],
    ['exception','Error: fixture exception'],['warning',' warning: empty time'],['error','second error']]) {
    if(kind==='exception')driver.feed({method:'Runtime.exceptionThrown',params:{exceptionDetails:{exception:{description:value}}}});
    else driver.feed({method:'Runtime.consoleAPICalled',params:{type:kind,args:[{value}]}});
    events.push({kind,text:value});
    traces.push({allow,events:[...events],errors:[...driver.errors],warnings:[...driver.warnings]});
  }
}
const out=new URL('../hashish/testing/testdata/pi-browser-sessions.json',import.meta.url);
const expected=JSON.stringify({revision,views,traces},null,2)+'\n';
if(mode==='--write')writeFileSync(out,expected);
else assert.equal(readFileSync(out,'utf8'),expected);
console.log('Vroom browser sessions',views.length,'viewports,',traces.length,'event histories');

// Run the actual Pi gesture loops and predicate on synthetic layout boxes.
// Record semantic actions, leaving the DevTools wire format to the adapter.
const controls=[
  'const stopping = Promise.resolve()',
  src('warning-line').replace('export const','const'),
  text.split('\n').find(l=>l.startsWith('const STEPS =')),
  text.slice(text.indexOf('function argText('),text.indexOf('\n}',text.indexOf('function argText('))+2),
  'class Controls { #loads=0; #loaded=new Set(); #warningsAllowed; #touch=false; #bars={width:12,height:23};',
  'errors=[]; warnings=[]; console=[]; calls=[]; feed(event){this.#received(event)}',
  'async open(url){ if(url!=="about:blank")throw Error();for(const e of this.hide)this.feed(e); }',
  'async call(op,data){this.calls.push([op,data]);return this.reply}',
  'evaluate(expr){return Function("document","getComputedStyle","return "+expr)(this.doc,this.style)}',
  'async wait(expr){this.ready=this.evaluate(expr)}',
  ...['#received(','allowWarnings(','async leave(','async history(','async #step(','back()','forward()',
    'async size(','async colorScheme(','box(','async drag(','async swipe(','async settled('].map(method),
  '}',
].join('\n');
const Controls=Function(stripTypeScriptTypes(controls)+'\nreturn Controls')();
const example=new Controls();
function sample(layout) {
  const child={};
  const node={getBoundingClientRect:()=>layout,getAnimations:({subtree})=>{
    assert.equal(subtree,true);
    return Array(layout.animations);
  },contains:e=>e===child};
  example.doc={querySelector:q=>{
    assert.equal(q,'#tile');
    return layout.found?node:null;
  },elementFromPoint:(x,y)=>{
    assert.equal(x,layout.left+layout.width/2);
    assert.equal(y,layout.top+layout.height/2);
    return layout.hit ? child : null;
  }};
  example.style=()=>({opacity:layout.opaque?'1':'0.4'});
}
const poses=[];
for(let flags=0;flags<16;flags++){
  const state={found:!!(flags&1),animations:(flags&2)?2:0,opaque:!!(flags&4),hit:!!(flags&8)};
  sample({...state,left:6,top:4,width:84,height:20});
  await example.settled('#tile');
  poses.push({...state,ready:example.ready});
}
const gestures=[];
for(const [left,top,width,height,x,y,held] of [
  [10,20,81,44,370,600,true],[278.5,491.25,83.25,41.5,9.5,56.75,false],
  [-4.5,-9,21,26,6,4,true],[100,140,62,30,131,155,false]
]) {
  sample({left,top,width,height,found:true});
  const box=await example.box('#tile');
  example.calls=[];
  await example.drag('#tile',x,y,held?async()=>example.calls.push(['shot',{}]):undefined);
  const drag=example.calls.map(([op,d])=>{
    if(op==='shot')return {action:'screenshot',x:0,y:0};
    assert.equal(op,'Input.dispatchMouseEvent');
    const action=d.type==='mouseMoved'?(d.buttons?'mouse_move':'mouse_hover'):
      d.type==='mousePressed'?'mouse_down':'mouse_up';
    if(action!=='mouse_hover')assert.equal(d.button,'left');
    if(action==='mouse_up')assert.equal(d.buttons,0);
    return {action,x:d.x,y:d.y};
  });
  example.calls=[];
  await example.swipe(box.x+width/2,box.y+height/2,x,y);
  const swipe=example.calls.map(([op,d])=>{
    assert.equal(op,'Input.dispatchTouchEvent');
    const action={touchStart:'touch_start',touchMove:'touch_move',touchEnd:'touch_end'}[d.type];
    assert.equal(d.touchPoints.length,action==='touch_end'?0:1);
    return {action,...(d.touchPoints[0]??{x:0,y:0})};
  });
  gestures.push({box,x,y,held,drag,swipe});
}
const sizes=[];
example.reply={windowId:1};
for(const [v,dark] of [[DESKTOP,false],[PHONE,true],[{...PHONE,width:414},false],[DESKTOP,true]]){
  example.calls=[];
  await example.size(v);
  await example.colorScheme(dark?'dark':'light');
  const metrics=example.calls.find(([op])=>op==='Emulation.setDeviceMetricsOverride')[1];
  const media=example.calls.find(([op])=>op==='Emulation.setEmulatedMedia')[1].features[0];
  const bounds=example.calls.find(([op])=>op==='Browser.setWindowBounds')[1].bounds;
  assert.equal(bounds.width,metrics.width+12);
  assert.equal(bounds.height,metrics.height+23);
  const touch=example.calls.find(([op])=>op==='Emulation.setTouchEmulationEnabled')?.[1];
  sizes.push({width:metrics.width,height:metrics.height,phone:metrics.mobile,dark:media.value==='dark',toggle:!!touch});
}
const history=[];
for(const currentIndex of [0,1,2,3]){
  const base='http://127.0.0.1:3210';
  const entries=['about:blank','/w/pi','/w/pi/next','/w/pi'].map((s,i)=>({id:i+7,url:s.startsWith('/')?base+s:s}));
  example.reply={currentIndex,entries};
  const {index,urls}=await example.history();
  const row={index,paths:urls.map(s=>s.replace(base,''))};
  for(const [action,delta] of [['back',-1],['forward',1]]){
    const next=entries[currentIndex+delta];
    if(next){
      await example[action]();
      assert.deepEqual(example.calls.at(-1),['Page.navigateToHistoryEntry',{entryId:next.id}]);
    } else await assert.rejects(example[action](),/no history entry/);
  }
  history.push(row);
}
const warning=value=>({method:'Runtime.consoleAPICalled',params:{type:'warning',args:[{value}]}});
example.feed(warning('1 warning: before'));
example.allowWarnings('intentional read');
example.hide=['2 warning: late','unrelated','3 warning: final'].map(warning);
const leaving={delta:await example.leave(),errors:example.errors,warnings:example.warnings,lines:example.console};
const controlsPath=new URL('../hashish/testing/testdata/pi-browser-controls.json',import.meta.url);
const contents=JSON.stringify({revision,poses,gestures,sizes,history,leaving},null,2)+'\n';
if(mode==='--write')writeFileSync(controlsPath,contents);
else assert.equal(readFileSync(controlsPath,'utf8'),contents);
console.log('Vroom browser controls',gestures.length*2,'gestures,',poses.length,'layout states,',sizes.length,'resizes,',history.length,'histories and pagehide');

// Exercise the inputs used by bundled test cases, without loading a
// model, opening a remote location or installing a browser extension.
const pluginTest=(plugin,file)=>git('cat-file','blob',tree+'/plugins/'+plugin+'/test/'+file+'.test.ts');
const session=pluginTest('sessions','location-picker');
const provider=pluginTest('providers','model-picker');
const menu=pluginTest('commands','menu');
const editor=pluginTest('commands','keys-editor');
function helper(code,name) {
  const from=code.indexOf('async function '+name+'('),to=code.indexOf('\n}',from);
  assert.ok(from>=0 && to>from,name);
  return code.slice(from,to+2);
}
const declarations=(code,names)=>names.map(name=>{
  const line=code.split('\n').find(l=>l.startsWith('const '+name+':')||l.startsWith('const '+name+' ='));
  assert.ok(line,name);
  return line;
}).join('\n');
const keys=[];
for(const [code,names,masks] of [
  [session,['DOWN','UP','TAB','BACKSPACE'],[0]],
  [menu,['KEY_K','TAB','DOWN','UP'],[0,2,4,8]],
  [editor,['KEY_Y','EQUAL','ENTER'],[0,2,4,10,12]]
]){
  const {press,defs}=Function(stripTypeScriptTypes(helper(code,'press')+'\n'+declarations(code,names))+
    '\nreturn {press,defs:['+names.join(',')+']}')();
  for(const def of defs)for(const modifiers of (def.key==='Enter'?[0]:masks)){
    const calls=[];
    await press({call:async(op,data)=>{
      assert.equal(op,'Input.dispatchKeyEvent');
      calls.push(data);
    }},def,modifiers);
    const [down,up]=calls;
    assert.equal(down.type,'keyDown');
    assert.deepEqual(up,{...down,type:'keyUp'});
    keys.push({key:down.key,code:down.code,virtual:down.windowsVirtualKeyCode,
      modifiers:down.modifiers??0,commands:down.commands??[]});
  }
}
const {tap,axTree,pressRow,tipShows}=Function(stripTypeScriptTypes([
  helper(provider,'tap'),helper(provider,'axTree'),helper(session,'pressRow'),
  helper(session,'tipShows'),declarations(session,['PILL'])
].join('\n'))+'\nreturn {tap,axTree,pressRow,tipShows}')();
const contacts=[];
for(const {box} of gestures){
  const calls=[];
  const browser={
    async box(){return box},
    async wait(){calls.push('wait')},
    async settled(){calls.push('settled')},
    async evaluate(expr){
      return Function('document','return '+expr)({querySelector:()=>({getBoundingClientRect:()=>box})});
    },
    async call(op,data){
      if(op==='Accessibility.getFullAXTree')return {nodes:[{role:{value:'button'},name:{value:'Models'}}]};
      assert.ok(['Input.dispatchMouseEvent','Input.dispatchTouchEvent'].includes(op));
      calls.push(data);
    }
  };
  await tap({browser},'#tile');
  const release=await pressRow(browser,'Dispatch');
  await release();
  await tipShows({browser},'test');
  const [stable,touch,end,down,up,hover,wait]=calls;
  assert.deepEqual([stable,touch.type,end.type,down.type,up.type,hover.type,wait],
    ['settled','touchStart','touchEnd','mousePressed','mouseReleased','mouseMoved','wait']);
  assert.equal(end.touchPoints.length,0);
  assert.deepEqual([down.buttons,up.buttons],[1,0]);
  for(const {x,y} of [down,up,hover])assert.deepEqual({x,y},touch.touchPoints[0]);
  const {nodes}=await axTree({browser});
  assert.equal(nodes[0].name.value,'Models');
  contacts.push({box,point:touch.touchPoints[0]});
}
const pickersPath=new URL('../hashish/testing/testdata/pi-browser-pickers.json',import.meta.url);
const pickerJSON=JSON.stringify({revision,keys,contacts},null,2)+'\n';
if(mode==='--write')writeFileSync(pickersPath,pickerJSON);
else assert.equal(readFileSync(pickersPath,'utf8'),pickerJSON);
console.log('Vroom plugin browser inputs',keys.length,'key pairs and',contacts.length,'target centres for tap, press and hover');
