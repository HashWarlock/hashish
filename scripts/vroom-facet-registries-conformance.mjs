// Run the pinned Roam facet composers over the same lifecycle as the V host.
// Native functions and component tokens are represented by opaque references.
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

const roam=name=>source('apps/roam/src/'+name+'.ts');
const things=name=>roam('things/'+name);
const server=roam('server');
const keyedEntries=load(block(source('packages/chord/src/registries/entries.ts'),
  'export function keyedEntries<'),'keyedEntries',{});
const {collectedByKey,collectedByPlugin}=load(block(things('collect'),'export function collectedByKey'),
  '({collectedByKey,collectedByPlugin})',{});
const parseKey=load(block(roam('api/v1/shared/key-names'),'export function parseKey('),'parseKey',{});
const composeCommands=load(block(roam('api/v1/web/commands'),'export function composeCommands('),
  'composeCommands',{parseKey,collectedByKey});
const composedComponents=load(block(roam('web/components'),'export function composedComponents('),
  'composedComponents',{keyedEntries});
const configCandidates=load(block(roam('config/config-file'),'export function configCandidates(','/**'),
  'configCandidates',{});
const piSettingsOf=load(block(things('pi-settings'),'export function piSettingsOf('),'piSettingsOf',{collectedByKey});
const byKind=load(block(things('make-elsewhere'),'export function byKind('),'byKind',{});
const requestTypesOf=load(block(things('request-server'),'export function requestTypesOf(','/**'),
  'requestTypesOf',{keyedEntries});
const names=['ServerRuntime','WorkerRunners','WorkerRunnerWraps','WorkerRefusals','LinkOpened',
  'PageHeadScripts','ConfigFiles','ServerCommands','WorkerRuntime','WorkerBusy','PageRoot','Components',
  'PageConnection','LinkBase','Commands','KeyRules','CommandMenu','KeyLog','ThingPages','WorkspacePages',
  'InterfaceHeadings','RequestViews','RequestTypes','PersonViews','GroupViews','ModalRoutes','PiSettings',
  'PageHolds','MakeElsewhere'];
const tokens=Object.fromEntries(names.map(name=>[name,name]));
const composers=new Map();
const host={serve(name,{compose}) {
  if(!name)return; // Adjacent registries outside these comparisons.
  assert.equal(composers.has(name),false);
  composers.set(name,compose);
}};
const defineFacet=setup=>setup;
const noOp=()=>{};
const failures=[];
const serverFacet=load(block(server,'export function serverCoreFacet(','/**')+
  block(server,'function linkOpened(','/**\n * The route')+
  block(server,'function headScripts(','/**'),'serverCoreFacet',{
    ...tokens,defineFacet,servePluginStateStore:noOp,configCandidates,keyedEntries,
    SIGN_IN_STORAGE:'sign-in',HEAD_SIGNED_OUT:'signed-out',BACKGROUND_CONTEXT:null,
    reportError:(_,error)=>failures.push(error.message),
  });
serverFacet('server_runtime')(host);
load(block(roam('worker'),'export function workerCoreFacet(','\n}')+'\n}',
  'workerCoreFacet',{...tokens,defineFacet})('worker_runtime')(host);
load(block(roam('web/page-facet'),'export function pageFacet('),'pageFacet',
  {...tokens,defineFacet,contribute:noOp,composeCommands,composedComponents})({})(host);
const serveViews=load(block(things('views'),'export function serveViewRegistries(','/**'),
  'serveViewRegistries',{...tokens,WorkspaceViews:null,collectedByKey});
const servePageHolds=load(block(things('page-holds'),'export function servePageHolds('),
  'servePageHolds',{...tokens,pluginPathOf:item=>item.plugin});
const serveModalRoutes=load(block(things('modal-routes'),'export function serveModalRoutes('),
  'serveModalRoutes',{...tokens,collectedByKey});
load(block(things('page-registries'),'export function servePageRegistries(','workspacePage(self')+'}',
  'servePageRegistries',{...tokens,PluginTexts:null,MoveOptions:null,Recommended:null,
    serveViewRegistries:serveViews,servePageHolds,serveModalRoutes,serveApps:noOp,
    collectedByKey,collectedByPlugin,piSettingsOf,byKind,composePluginTexts:noOp})(host,{});
load(block(things('server'),'host.serve(RequestTypes','serveRequestTypes(self'), 'true',
  {host,RequestTypes:'RequestTypes',requestTypesOf});
assert.equal(composers.size,names.length);
const snake=name=>name.replace(/[A-Z]/g,m=>'_'+m.toLowerCase()).slice(1);
const owners=[['z',''],['a','tools'],['b',''],['a','']];
const keys=['shift+mod+t','mod+k mod+s','alt+[KeyA]','ctrl+ctrl+k','cmd+t','f13','pageUP','a b c'];
function contribution(name,plugin,object_type) {
  const id=object_type || plugin;
  const one={reference:id};
  const keyed={...one,key:'review'};
  const other={reference:id+'-other',key:id};
  const again={...keyed,reference:id+'-again'};
  let items=[one];
  switch(name){
    case 'WorkerBusy':items=[{count:{a:2,tools:0,b:5,z:3}[id]}];break;
    case 'PageConnection':items=[{reference:id==='a'?'waiting':'connected'}];break;
    case 'KeyLog':case 'LinkBase':if(id==='a')items=[{reference:''}];break;
    case 'ServerCommands':items=[keyed];break;
    case 'PageHeadScripts':items=[{...one,signed_out:id==='a'||id==='b'}];break;
    case 'Commands':items=[{...keyed,keys},other,again];break;
    case 'WorkerRefusals':items=[keyed,other];break;
    case 'PageHolds':items=[one,{reference:id+'-next'}];break;
    case 'Components':items=[keyed,other,again];
      if(id==='b'||id==='z')items.push({...keyed,replaces:true,reference:id+'-override'});
      break;
    case 'PiSettings':items=[{...keyed,order:7},{...other,order:id==='a'?10:5}];break;
    case 'ConfigFiles':case 'ThingPages':case 'WorkspacePages':case 'RequestViews':case 'PersonViews':
    case 'GroupViews':case 'InterfaceHeadings':case 'RequestTypes':case 'ModalRoutes':case 'MakeElsewhere':
      items=[keyed,other,again];break;
  }
  return {plugin,object_type,items};
}
function value(name,items,events) {
  const ref=items[0].reference;
  switch(name){
    case 'WorkerBusy':return items[0].count;
    case 'LinkBase':return ref||null;
    case 'KeyLog':return ref||undefined;
    case 'LinkOpened':return ()=>{events.push(ref);return ()=>events.push('-'+ref);};
    case 'WorkerRefusals':return Object.fromEntries(items.map(i=>[i.key,i.reference]));
    case 'PageHeadScripts':return {when:items[0].signed_out?'signedOut':'always',source:ref};
    case 'ConfigFiles':case 'RequestTypes':return items.map(i=>({name:i.key,ref:i.reference}));
    case 'ServerCommands':return {name:items[0].key,ref};
    case 'Components':return items.map(i=>({token:{name:i.key},replaces:i.replaces,ref:i.reference}));
    case 'Commands':case 'PersonViews':case 'GroupViews':case 'ModalRoutes':
      return items.map(i=>({id:i.key,ref:i.reference,keys:i.keys}));
    case 'ThingPages':case 'WorkspacePages':case 'MakeElsewhere':return items.map(i=>({kind:i.key,ref:i.reference}));
    case 'RequestViews':return items.map(i=>({type:{name:i.key},ref:i.reference}));
    case 'InterfaceHeadings':return items.map(i=>({interface:{name:i.key},ref:i.reference}));
    case 'PiSettings':return items.map(i=>({part:i.key,order:i.order,ref:i.reference}));
    case 'PageHolds':return items.map(i=>i.reference);
    default:return ref;
  }
}

// Compare all phases, including an empty table and eviction of the first
// facet before the object from the same plugin. Never sort the outputs.
const compare=(a,b)=>a<b?-1:a>b?1:0;
function snapshot(name,live){
  const rows=[...live].sort((a,b)=>compare(a.plugin,b.plugin)||compare(a.object_type,b.object_type));
  const events=[],conflicts=[],entries=[];
  const table=rows.map(({plugin,object_type,items})=>({plugin,...(object_type?{type:object_type}:{}),
    value:value(name,items,events)}));
  const report=({plugins,message})=>{
    let key='';
    if(message.startsWith('config:'))key=message.split(' ')[1];
    else if(message.includes('"'))key=message.split('"')[1];
    conflicts.push({key,plugins});
  };
  const result=composers.get(name)(table,{report});
  const add=(ref,key='')=>{
    const row=rows.find(row=>row.items.some(item=>item.reference===ref));
    assert.ok(row,name+' '+ref);
    entries.push([row.plugin,row.object_type,key,ref].join('|'));
  };
  let busy=0,connection='';
  switch(name){
    case 'ServerRuntime':case 'WorkerRuntime':entries.push('pi|||'+result);break;
    case 'WorkerBusy':busy=result;break;
    case 'WorkerRunnerWraps':for(const ref of result)add(ref);break;
    case 'WorkerRefusals':for(const [key,ref] of Object.entries(result))add(ref,key);break;
    case 'LinkOpened':{
      const close=result({},noOp);
      for(const ref of events)add(ref);
      const opened=events.slice();
      close?.();
      assert.deepEqual(events,[...opened,...opened.map(ref=>'-'+ref)]);
      break;
    }
    case 'PageHeadScripts':{
      const groups=[...result.matchAll(/run\((\[.*\])\);/g)];
      assert.equal(groups.length,2);
      for(const [,list] of groups)for(const ref of JSON.parse(list))add(ref);
      break;
    }
    case 'ConfigFiles':for(const [key,group] of result)for(const item of group)add(item.token.ref,key);break;
    case 'ServerCommands':case 'MakeElsewhere':for(const [key,item] of result)add(item.ref,key);break;
    case 'Components':case 'Commands':case 'ThingPages':case 'WorkspacePages':case 'RequestViews':
    case 'RequestTypes':case 'PersonViews':case 'GroupViews':case 'ModalRoutes':
      for(const [key,item] of result)add(item.value.ref,key);break;
    case 'PiSettings':for(const item of result)add(item.ref,item.part);break;
    case 'PageHolds':for(const item of result)add(item.component,item.key);break;
    case 'InterfaceHeadings':for(const [key,group] of result)for(const item of group)add(item.value.ref,key);break;
    case 'PageConnection':connection=result;if(rows.length)add(result);break;
    default:if(result!=null)add(result);
  }
  return {entries,conflicts,busy,connection};
}
const tests=[];
for(const name of names){
  const rows=name.endsWith('Runtime')?[]:owners.map(([p,t])=>contribution(name,p,t));
  const live=[];
  const steps=[snapshot(name,live)];
  for(const row of rows){live.push(row);steps.push(snapshot(name,live));}
  while(live.length){live.pop();steps.push(snapshot(name,live));}
  tests.push({kind:snake(name),rows,steps});
}
const effects=[];
const hooks=['a','b','c','d'].map(plugin=>({plugin,value:()=>{
  effects.push('open '+plugin);
  if(plugin==='b')throw Error('start b');
  if(plugin==='c')return;
  return ()=>{effects.push('end '+plugin);if(plugin==='a')throw Error('stop a');};
}}));
composers.get('LinkOpened')(hooks)({},noOp)();
assert.deepEqual(failures,['start b','stop a']);
const bindings=[...keys,'a','F12','mod+enter','super+alt+shift+ctrl+mod+9','shift+[Digit1]',
  '[]','[0]','[9a]','[k-]','++','ctrl++','a  b','  ','mod','-','\\',';','escape','tab','f01','LEFT',
  'pageDown','right','shift+right','mod+shift+`','mod+;','ctrl+alt+delete','mod+mod+a'];
const table=rows=>rows.length?'[\n      '+rows.map(row=>JSON.stringify(row)).join(',\n      ')+'\n    ]':'[]';
const cases=tests.map(t=>'  {"kind":"'+t.kind+'",\n    "rows":'+table(t.rows)+',\n    "steps":'+table(t.steps)+'\n  }');
const body='{\n  "revision":"'+revision+'",\n  "effects":'+JSON.stringify(effects)+
  ',\n  "bindings":'+table(bindings.map(text=>({text,valid:parseKey(text).kind==='key'})))+
  ',\n  "tests":[\n'+cases.join(',\n')+'\n  ]\n}\n';
const file=new URL('../hashish/internal/roomregistry/testdata/pi-facets.json',import.meta.url);
if(mode==='--write')writeFileSync(file,body);
else assert.equal(readFileSync(file,'utf8'),body);
console.log(tests.length,'facet registries,',tests.flatMap(t=>t.steps).length,'snapshots,',
  bindings.length,'shortcut declarations and',effects.length,'hook events');
