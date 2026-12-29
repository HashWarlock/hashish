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
