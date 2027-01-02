// The reviewed data functions run directly from the upstream Git objects.
// Neither a test path nor a chrome option is opened by this generator.
import assert from 'node:assert/strict';
import {evaluate,source,save} from './lib-pinned-roam.mjs';
import {routes,face,target} from './lib-pinned-page.mjs';

const file=name=>source('src/api/v1/'+name+'.ts');
function between(text,start,end) {
  const i=text.indexOf(start),j=text.indexOf(end,i+1);
  assert.ok(i>=0&&j>i,start);
  return text.slice(i,j);
}
const paths=evaluate(file('shared/full-paths'),{},'{normalPath,PLACED_PATH_PATTERN}');
const {mintedFolder}=evaluate(between(file('shared/ids'),'export function mintedFolder(', '/** A stored column'),{
  normalPath:paths.normalPath,FolderPath:new RegExp(paths.PLACED_PATH_PATTERN),
  checkValue:(pattern,value)=>[...value].length<=4096&&pattern.test(value)?undefined:'invalid'
},'{mintedFolder}');
const {ids,ROOT_CONVERSATION}=evaluate(file('testing/test-ids'),{mintedFolder},'{ids,ROOT_CONVERSATION}');
const {idOf}=evaluate(between(source('src/things/kind.ts'),'export function idOf<','/**'),{},'{idOf}');
const run=[];
const Gauge={name:'test.gauge'},Meter={name:'test.meter'},Note={name:'test.note'};
const tests=source('test/ids.test.ts');
evaluate(tests.slice(tests.indexOf('\tit("`idOf`')).trim().slice(0,-3),{
  it:(title,fn)=>{fn();run.push(title)},assert,ids,idOf,Meter,Gauge,Note,obj:x=>x,int:x=>x,
});
assert.equal(run.length,4);
const names=Object.keys(ids);
assert.equal(names.length,16);
const literals=Object.fromEntries(names.map(k=>{
  const value=k==='folder'?'/home/dev/':k==='entry'?4:k==='epochMs'?1721469965010:'case:'+k;
  return [k,ids[k](value)];
}));
const folders=['/','/home/ann/w/','/a/../b/./c///','////','/../../billing','/team/data\\x',
  '/é/🇬🇧','/x/\0/drop','/a/\0/..','relative/w','~/x','z:','x:/','C:/Users/ann','d:\\a//b\\.\\c',
  '\\\\server/share','\\\\server\\share\\a/../b/','\\\\.\\vol\\x','\\\\..\\share\\',
  '\\\\?\\vol\\x','\\\\host/./x','\\\\host','\\\\host\\\\share','//dev/share','/hello/有/世界']
  .map(path=>{try{return {path,expected:ids.folder(path)}}catch{return {path,expected:''}}});
const entries=[];
for(const path of [['pi'],['pi','billing'],['org','billing','vroom:1']]){
  const workspace=path.at(-1);
  for(const [kind,id] of [['workspace',''],['thing','ticket:9'],['person','ana'],['group','docs/文'],['group','~team']]){
    const to=kind==='workspace'?{kind,workspace}:{kind,workspace,[kind]:id};
    const choices=[{kind:'none'},{kind:'view',view:'demo.files'},{kind:'app',app:'demo.home'}];
    if(['thing','workspace'].includes(kind))choices.push({kind:'settings'},{kind:'settings',from:'demo.home'});
    for(const which of choices)for(const piece of [[],['a/b','c:1','%?']]){
      if(which.from&&piece.length)continue;
      const address=routes.targetPath(path,to,which,piece);
      assert.equal(routes.routeOf(address).kind,'target');
      entries.push({path,target:target(to),face:face(which),piece,address});
    }
  }
}
const view=between(file('testing/browser'),'export const CHROMIUM =','/** A browser wait');
const options=[{}, {PI_ROAM_BROWSER_TESTS:'0',CHROMIUM_BIN:'chrome'},
  {PI_ROAM_BROWSER_TESTS:'1'}, {PI_ROAM_BROWSER_TESTS:'1',CHROMIUM_BIN:'chrome',PI_ROAM_SHOTS:'./shots/'},
  {PI_ROAM_BROWSER_TESTS:'1',CHROMIUM_BIN:'',PI_ROAM_SHOTS:''}]
  .map(env=>{
    const {BROWSER_SKIP,SHOTS,PHONE,DESKTOP}=evaluate(view,{process:{env}},'{BROWSER_SKIP,SHOTS,PHONE,DESKTOP}');
    return {env,skip:BROWSER_SKIP||'',shots:SHOTS,phone:PHONE,desktop:DESKTOP};
  });
const kind=file('testing/kind-server');
// Execute the original lifetime logic. The synthetic root records exactly
// when the callback stops, even if a later principal fails admission.
const {holdAll,followAll,depthOf}=evaluate(
  between(kind,'async function followAll(', '/**\n * Asserts that')+
  kind.slice(kind.indexOf('function depthOf(')),{},'{holdAll,followAll,depthOf}');
const holds=[];
for(const people of [[],['ada'],['ada','lin'],['ada','blocked'],['blocked','lin']]){
  const opened=[],closed=[],followed=[];
  const host={root:async(fn,_,{principal})=>{
    try{return await fn(principal)}finally{if(opened.includes(principal))closed.push(principal)}
  }};
  const get=async p=>{
    if(p==='blocked')throw Error('forbidden');
    opened.push(p);
    await followAll({data:{watch:()=>({start:()=>followed.push(p)})}},['missing','data'],p);
    return p;
  };
  let refused=false;
  try{
    const h=await holdAll(host,people,get,{});
    assert.deepEqual(h.held.map(x=>x.ref),people);
    assert.deepEqual(closed,[]);
    await h.release();
    await h.release();
  }catch(e){assert.equal(e.message,'forbidden');refused=true}
  assert.deepEqual(closed,opened);
  holds.push({people,opened,closed,followed,refused});
}
const depths=['local','parent','missing'].map(k=>{
  try{return depthOf({local:{depth:0},parent:{depth:1}},k)}catch{return null}
});
const {refused,toolNames,runTool}=evaluate(between(kind,'export async function refused(', "/**\n * The session's objects"),
  {assert,isChordError:e=>e?.kind==='plugin'},'{refused,toolNames,runTool}');
const denials=[];
for(const [typed,code,actual,wanted,success] of [
  [true,'forbidden',null,null,false],[true,'forbidden','key','key',false],[true,'forbidden','other','key',false],
  [true,'invalid','key','key',false],[false,'forbidden',null,null,false],[true,'forbidden',null,'key',false],
  [true,'forbidden',null,null,true],[true,'forbidden','', '',false],[true,'forbidden',null,'',false],
]){
  const details=actual===null?undefined:{message:{key:actual}};
  const promise=success?Promise.resolve():Promise.reject({kind:typed?'plugin':'other',code,details});
  const ok=await refused(promise,'forbidden',wanted??undefined).then(()=>true,()=>false);
  denials.push({typed,code,actual,wanted,success,ok});
}
const parts=[];
for(const outputs of [[],[null],[[{type:'image',text:'hidden'},{type:'text',text:'left'},{type:'text',text:'right'}]],
  [[{type:'text',text:'first'}],[{type:'text',text:'second'}],[]]]){
  const part={tools:outputs.map((output,index)=>({name:index===2?'alpha':'review',execute:async()=>({output})}))};
  const result=await runTool(part,'review',{},{}).catch(e=>e.message);
  parts.push({outputs,names:toolNames(part),result});
}
const config=file('testing/test-config');
const configs=source('src/config/config-file.ts');
const {configCandidates}=evaluate(between(configs,'export function configCandidates(', '/*'),{},'{configCandidates}');
const setup=evaluate(between(config,'export function standInConfig(', '/**\n * The device policy'),
  {PiConfigFile:{name:'pi.json'},ATTACH_DECLARED:Symbol(),ConfigFiles:{},configCandidates},'{standInConfig,serveConfigFiles}');
const reader=setup.standInConfig();
const attached=await reader.attach({name:'rules.json'})();
const settings={pi:reader.piConfig,attached:attached.value,checked:await reader.check(),reports:await reader.reports(),
  kept:[0,1,2].map(generation=>reader.report('rules.json',{generation})),rows:[],conflicts:[]};
attached.detach();
setup.serveConfigFiles({serve:(_,spec)=>{
  const rows=spec.compose([{plugin:'one',value:[{name:'rules.json'},{name:'base.json'}]},
    {plugin:'two',value:[{name:'rules.json'}]}],{report:d=>settings.conflicts.push(d.plugins)});
  for(const [key,list] of rows)for(const {plugin} of list)settings.rows.push([key,plugin]);
}});
save('testing/testdata/pi-helpers.json',{run,literals,root:ROOT_CONVERSATION,folders,entries,options,denials,parts,settings,holds,depths});
console.log(holds.length,'ordered hold/release traces and',depths.length,'depth results');
console.log(run.length,'ID cases,',names.length,'literal helpers,',folders.length,'folders,',entries.length,
  'routes,',options.length,'browser settings,',denials.length,'refusals,',parts.length,'tool parts and config composition');
