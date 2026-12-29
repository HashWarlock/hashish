// Compare local checkout naming and facet caching using pinned Chord and Roam.
import {posix} from 'node:path';
import {pathToFileURL} from 'node:url';
import {createHash} from 'node:crypto';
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


const api=name=>source('apps/roam/src/api/v1/testing/'+name+'.ts');
const src=source('packages/chord/src/node/plugins/discover.ts');
const layout=load(block(src,'function accountFor(','/**\n * Whether the '),'manifestPlugins',{
  ...posix,FACET_EXTENSIONS:['.ts','.tsx','.js','.mjs'],
  pluginAt:(dir,name,facets,repo)=>({dir,name,facets,repo}),
  unlessUnknown:()=>undefined,
});
const io={stat:async()=>({isDirectory:()=>true}),realpath:async dir=>dir,readdir:async()=>['worker.ts','server.ts']};
const root='/fixtures', suite='@acme/suite', dir=root+'/'+suite;
const list=entries=>layout(dir,suite,entries,{kinds:['worker','server']},{io});
const plugins=await list(['stats','polls','stats']);
assert.deepEqual(plugins.map(p=>p.name),[suite+'/polls',suite+'/stats']);
const listings=[];
for(const entries of [['stats','polls'],['polls','polls/more'],['../outside'],[],['stats','stats']]){
  const found=await list(entries);
  listings.push({entries,accepted:found.every(row=>row.kind!=='problem'),names:found.filter(row=>row.name).map(row=>row.name)});
}

const builtins='/shipped', home='overview';
const shipped={name:home,dir:builtins+'/'+home};
const builds=[];
let fail=false;
const {pluginFacet,builtInPlugin,builtFacet}=load(block(api('plugin-facet'),'export function builtInPlugin('),
  '({pluginFacet,builtInPlugin,builtFacet})',{
    ...posix,realpath:async dir=>posix.normalize(dir),MODULES:{server:{},worker:{}},
    PLUGINS:builtins,PLUGIN_API:{},HOST_EXPORTS:{},FACET_CACHE:undefined,KINDS:{worker:{},server:{},web:{platform:"web"}},
    discoverPlugins:async ([path])=>({plugins:path===root?plugins:path===builtins?[shipped]:[],problems:[]}),
    discoverOneRepository:async dir=>({plugins:[{name:posix.basename(dir),dir}],problems:[]}),
    buildFacet:async (plugin,kind)=>{
      builds.push(plugin.name+' '+kind);
      return fail?{kind:'failed',errors:['refused']}:{kind:'script'};
    },
    evaluateFacet:()=>({}),
  });
const calls=[];
for (const [folder,kind,scope,failure,pair] of [
  [suite+'/polls','worker','plugins',false,true],
  [suite+'/polls','worker','plugins'],
  [suite+'/polls','server','plugins'],
  [suite+'/stats','worker','plugins',true],
  [suite+'/stats','worker','plugins',true],
  [suite+'/stats','worker','plugins'],
  [suite+'/stats','worker','plugins'],
  ['missing','server','plugins'],
  [home,'server','builtins'],
  ['standalone','server','standalone'],
  [suite+'/polls','web','plugins',false,true],
  [suite+'/polls','web','plugins'],
  [suite+'/stats','web','plugins',true],
  [suite+'/stats','web','plugins'],
  [suite+'/stats','web','plugins'],
  ['missing','web','plugins'],
]){
  fail=!!failure;
  const path=scope==='plugins'?root+'/'+folder:scope==='builtins'?builtInPlugin(folder):'/'+folder;
  const options=scope==='plugins'?{root}:{};
  const call=()=>kind==='web'?builtFacet(path,kind,{}, {},options):pluginFacet(path,kind,{},options);
  let name='';
  try{
    const result=pair?await Promise.all([call(),call()]):[await call()];
    if(pair)assert.equal(result[0],result[1]);
    name=result[0].name;
  }catch(err){assert.match(err.message,/failed to build|is no plugin/);}
  calls.push({folder,kind,scope,fail,pair:!!pair,name,builds:builds.splice(0)});
}
assert.equal(calls[0].builds.length,1);
assert.equal(calls[5].name,suite+'/stats');
assert.deepEqual(calls.slice(10).map(x=>[x.name,x.builds.length]),[
  [suite+'/polls',1],[suite+'/polls',0],['',1],[suite+'/stats',1],[suite+'/stats',0],['',0]
]);
// Exercise Chord's kept builds, with an in-memory filesystem and a
// content hash taken directly from the pinned implementation.
const within=load(block(src,'export function within(','/**\n * Whether the `/`-separated'),'within',posix);
const contentHash=load(block(source('packages/chord/src/node/plugins/base-inputs.ts'),
  'export function contentHash(','/** Reads `path`'),'contentHash',{createHash});
const checkout='/approved',polls='fixtures/'+suite+'/polls',stats='fixtures/'+suite+'/stats';
const inputs=[polls+'/theme.css',polls+'/node_modules/example/value.v',
  'modules/locale/labels.bin',stats+'/worker.v','fixtures/declined/worker.v'];
const fixture=(file,edit=false)=>file.endsWith('.v')?Buffer.from(edit?'module changed\n':'module fixture\n')
  :Buffer.from([0,255,0,edit?12:11]);
const contents=new Map(inputs.map(file=>[checkout+'/'+file,fixture(file)]));
const BuildMemo=load(block(source('packages/chord/src/node/surfaces/build-memo.ts'),
  'export class BuildMemo '),'BuildMemo',{
    ...posix,within,contentHash,realpathSync:{native:file=>file},
    statSync:file=>({isFile:()=>contents.has(file)}),
    readFileSync:file=>{if(!contents.has(file))throw new Error('gone');return contents.get(file);},
    awaitWithContext:async pending=>pending,
  });
const memo=new BuildMemo({under:[checkout]});
const records=files=>({inputs:new Map(files.map(file=>[checkout+'/'+file,
  contentHash(contents.get(checkout+'/'+file))]))});
const surface={entry:checkout+'/'+inputs[0],platform:'web',prefix:'',resolution:{conditions:[]}};
const worker={entry:checkout+'/'+inputs[3],conditions:[]};
const broken={entry:checkout+'/'+inputs[4],conditions:[]};
const kept=await memo.base(surface,async()=>records(inputs.slice(0,3)),{});
assert.equal(await memo.base(surface,async()=>assert.fail('rebuilt'),{}),kept);
await memo.workerBase(worker,async()=>records(inputs.slice(3,4)),{});
await assert.rejects(memo.workerBase(broken,async()=>{throw new Error('failed');},{}),/failed/);
const changes=[];
for(const [action,index] of [['check',0],['edit',4],['edit',1],['edit',2],['edit',0],
    ['delete',3],['restore',2],['restore',0],['restore',3],['delete',0],['restore',0]]) {
  const file=inputs[index],path=checkout+'/'+file;
  if(action==='delete')contents.delete(path);
  if(action==='edit')contents.set(path,fixture(file,true));
  if(action==='restore')contents.set(path,fixture(file));
  changes.push({action,file,changed:memo.changedInputs().map(name=>posix.relative(checkout,name)).sort()});
}
assert.equal(changes[5].changed.length,3);
assert.deepEqual(changes.at(-1).changed,[]);
// Use the worker's real before/after transformation. The identity of
// the raw source must survive rewriting and an unrelated failed build.
const workerSource=source('packages/chord/src/node/workers/base.ts');
const generatorFiles=['schema/rules.ts','schema/label.ts','schema/declined.ts'];
const raw=['export const where = import.meta.url;','export const label = "Review";','void __filename;'];
const generatedReads=new Map();
const readRecorded=load(block(source('packages/chord/src/node/plugins/base-inputs.ts'),
  'export async function readRecorded(','/**\n * An esbuild plugin'),'readRecorded',{
    contentHash,readFile:async path=>{
      generatedReads.set(path,(generatedReads.get(path)??0)+1);
      return contents.get(path);
    }
  });
const moduleLocations=load(block(workerSource,'const MODULE_URL =','\n\n')+'\n'+
  block(workerSource,'const LOCATIONS =','/**\n * The bundle as files:'),
  'moduleLocations',{...posix,pathToFileURL,readRecorded});
const memoGenerated=new BuildMemo({under:[checkout]});
const generatedSources=[];
const genPath=i=>checkout+'/'+generatorFiles[i];
for(let i=0;i<raw.length;i++)contents.set(genPath(i),Buffer.from(raw[i]));
async function generatedBuild(indices) {
  const observed=new Map();
  let transform;
  moduleLocations(observed).setup({onLoad:(_opts,fn)=>{transform=fn;}});
  for(const i of indices) {
    const path=genPath(i);
    assert.equal(await transform({path,namespace:'virtual'}),undefined);
    const result=await transform({path,namespace:'file'});
    assert.equal(result.loader,'ts');
    assert.equal(generatedReads.get(path),1);
    const hash=observed.get(path);
    assert.equal(hash,contentHash(contents.get(path)));
    const rewritten=contentHash(Buffer.from(result.contents))!==hash;
    assert.equal(rewritten,i!==1);
    generatedSources.push({file:generatorFiles[i],body:raw[i],hash,rewritten});
  }
  return {inputs:observed};
}
await memoGenerated.workerBase({entry:genPath(0),conditions:[]},()=>generatedBuild([0,1]),{});
await assert.rejects(memoGenerated.workerBase({entry:genPath(2),conditions:[]},async()=>{
  await generatedBuild([2]);throw new Error('declined');
},{}),/declined/);
const generatedChanges=[];
for(const [action,i] of [['check',0],['edit',2],['edit',0],['edit',1],['delete',0],
    ['restore',1],['restore',0],['delete',1],['restore',1]]) {
  if(action==='delete')contents.delete(genPath(i));
  else if(action!=='check')contents.set(genPath(i),Buffer.from(raw[i]+(action==='edit'?' ':'')));
  const changed=memoGenerated.changedInputs().map(path=>posix.relative(checkout,path)).sort();
  generatedChanges.push({action,file:generatorFiles[i],changed});
}
assert.deepEqual(generatedChanges.map(row=>row.changed.length),[0,0,1,2,2,1,0,1,0]);
const generatedFile=new URL('../hashish/testing/testdata/pi-facet-generated.json',import.meta.url);
const generatedText=JSON.stringify({revision,sources:generatedSources,changes:generatedChanges},null,2)+'\n';
if(mode==='--write')writeFileSync(generatedFile,generatedText);
else assert.equal(readFileSync(generatedFile,'utf8'),generatedText);
console.log(generatedSources.length,'worker sources,',generatedChanges.length,'generated input checks');

// Run the pinned onLoad hook on the files a two-hop consumer reads. The
// input set here is specified independently of V's automatic resolution.
const audited=['modules/messages/labels.v','modules/locale/names.bin',
  'modules/unused/other.v','modules/locale/words.v'];
for(const name of audited)contents.set(checkout+'/'+name,fixture(name));
const recordedSources=load(block(source('packages/chord/src/node/plugins/base-inputs.ts'),
    'export async function readRecorded('),'recordedSources',
  {contentHash,readFile:async file=>{assert.ok(contents.has(file));return contents.get(file);}});
const importedMemo=new BuildMemo({under:[checkout]});
const entry=checkout+'/'+polls+'/worker.v';
contents.set(entry,fixture(entry));
const visited=new Map();
await importedMemo.workerBase({entry,conditions:[]},async()=>{
  let onLoad;
  recordedSources(visited).setup({onLoad:(_options,cb)=>{onLoad=cb;}});
  for(const path of [entry,...[0,1,3].map(i=>checkout+'/'+audited[i])]){
    const read=await onLoad({namespace:'file',path});
    assert.equal(read.loader,'default');
    assert.equal(read.contents,contents.get(path));
  }
  assert.equal(await onLoad({namespace:'virtual',path:checkout+'/'+audited[2]}),undefined);
  return {inputs:visited};
},{});
assert.equal(visited.size,4);
const imports=[];
for(const [action,index] of [['edit',2],['edit',1],['edit',3],['delete',0],['restore',1],
    ['restore',3],['restore',0],['delete',1],['restore',1]]){
  const file=audited[index],path=checkout+'/'+file;
  if(action==='delete')contents.delete(path);
  else contents.set(path,fixture(file,action==='edit'));
  imports.push({action,file,changed:importedMemo.changedInputs().map(n=>posix.relative(checkout,n)).sort()});
}
assert.deepEqual(imports[0].changed,[]);
assert.deepEqual(imports[3].changed,[audited[1],audited[3],audited[0]]);
assert.deepEqual(imports.at(-1).changed,[]);
console.log(imports.length,'transitive input checks with the Chord source loader and worker memo');
// Run Roam's three original workerScripts tests. The adapter models a
// missing module in a private in-memory checkout. V performs real builds.
const testing=source('apps/roam/test/testing.test.ts');
// Exercise the real Chord mark decisions and Roam's builtIn-copy test.
// Synthetic discovery and build records stand in for a filesystem watcher.
// Each record compares the input bytes read at build time through BuildMemo.
const facetKey=load(block(src,'export function facetKey(','/**\n * The plugins of a discovery'),
  'facetKey',{});
const samePlugin=load(block(src,'export function samePlugin(','/** The facet files'),
  'samePlugin',{});
const decisions=block(source('packages/chord/src/node/plugins/watcher.ts'),
  '#compute(): PluginsState','/**\n\t * Skips the test folders');
const Marks=load('class Marks {\n'+
  '#latched=new Set(); #made=["server"]; #members=new Map(); #set=0;\n'+
  '#packages={asksInstall:()=>false}; #base={list:()=>[]}; #discovery; #records; #plugins;\n'+
  'constructor(plugins,records){this.#records=records;this.#discovery={plugins};'+
  'this.#plugins=new Set(plugins.map(p=>p.name))}\n'+
  'running(){return running} read(){return this.#compute().dirty}\n'+decisions+'\n}',
  'Marks',{facetKey,samePlugin,running:['auth','providers','runner']});
const copied=checkout+'/copy',contract=copied+'/auth/contract.server.ts';
const descriptor=name=>({name,layout:'directory',root:copied,dir:copied+'/'+name,
  facets:{server:copied+'/'+name+'/server.ts'}});
const members=['auth','providers','runner'].map(descriptor);
const reads=new Map(),initial=new Map();
const watched={
  get:key=>initial.get(key),
  differs:key=>!!reads.get(key)?.changedInputs().length,
};
assert.ok(source('apps/roam/plugins/providers/server.ts').includes('from "@earendil-works/pi-roam/v1/server/auth"'));
contents.set(contract,Buffer.from('contract'));
for(const plugin of members){
  const entry=plugin.facets.server,key=facetKey(plugin.name,'server');
  const read=new BuildMemo({under:[copied]});
  contents.set(entry,Buffer.from('server'));
  const paths=plugin.name==='runner'?[entry]:[entry,contract];
  await read.base({...surface,entry},async()=>records(paths.map(path=>posix.relative(checkout,path))),{});
  reads.set(key,read);
  initial.set(key,{plugin});
}
const marks=[];
function observe(action,now=members){
  const dirty=new Marks(now,watched).read();
  marks.push({action,dirty});
  return {dirty};
}
observe('start');
let runCopy,closedCopy=false,removedCopy=false;
load(block(testing,'it("builds a builtIn copy','it("signs a request in'),'undefined',{
  it:(_title,run)=>{runCopy=run;},mkdtemp:async()=>copied,join:posix.join,tmpdir:()=>'/tmp',
  sep:'/',cp:async(from,to)=>{assert.equal(from,'plugins');assert.equal(to,copied);},
  assert,context:{},within:()=>({}),until:async(view,ok)=>assert.ok(ok(view.value)),
  rm:async path=>{assert.equal(path,copied);removedCopy=true;},
  testServer:async({builtIn})=>{
    assert.equal(builtIn,copied);
    const plugins={value:{dirty:[]}};
    copyView=plugins;
    return {plugins,close:async()=>{closedCopy=true;}};
  },
  appendFile:async(path,text)=>{
    assert.equal(path,contract);
    contents.set(path,Buffer.concat([contents.get(path),Buffer.from(text)]));
    copyView.value=observe('contract');
  },
});
let copyView;
await runCopy();
assert.ok(closedCopy && removedCopy);
assert.deepEqual(marks.at(-1).dirty,['auth','providers']);
contents.set(contract,Buffer.from('contract'));
observe('restore');
contents.set(members[0].facets.server,Buffer.from('edited'));
observe('private');
contents.set(members[0].facets.server,Buffer.from('server'));
observe('add',[...members,descriptor('chrome')]);
observe('remove',members.slice(0,2));
observe('reset');
assert.deepEqual(marks.map(step=>step.dirty),[[],['auth','providers'],[],['auth'],['chrome'],['runner'],[]]);
console.log(marks.length,'copied built-in marks including the original Roam contract edit');

const declarations=load(block(testing,'const PLUGIN =','const root = await'),'PLUGIN',{});
const folders=new Set(),documents=new Map(),callbacks=[],cleanup=[],scriptResults=[];
const missing='import "./missing.ts";\n';
let attempts=0,closed=0,serial=0;
function pluginsFor(options){
  const base=options.roots[0].path,problems=[],found=[];
  if(!folders.has(base))problems.push({path:base,error:'absent'});
  for(const folder of [...folders].sort().filter(file=>posix.dirname(file)===base)){
    const manifest=documents.get(folder+'/plugin.json'),code=documents.get(folder+'/worker.ts');
    if(!manifest)problems.push({path:folder+' ',error:'missing plugin.json'});
    else if(code)found.push({plugin:{name:JSON.parse(manifest).name},
      built:{kind:code===missing?'failed':'script'}});
  }
  return {
    discovery:{problems},
    scripts:async kind=>{assert.equal(kind,'worker');attempts++;return found;},
    close:()=>{closed++;},
  };
}
const workerScripts=load(block(api('test-server'),'export async function workerScripts(','/** No switch'),
  'workerScripts',{realpath:async path=>path,PluginSelection:class{},SelectionHook:class{},
    NO_SWITCHES:{},createPlugins:pluginsFor,PLUGIN_API:{},KINDS:{},FACET_CACHE:undefined,HOST_EXPORTS:{}});
const suiteText=block(testing,'describe("workerScripts",');
const literal=String.raw`'import "./missing.ts";\n'`;
assert.ok(suiteText.includes(literal));
// Keep the literal test input out of the code loader's import guard.
load(suiteText.replace(literal,'missing'),'undefined',{
  assert,missing,context:{},PLUGIN:declarations,manifestOf:name=>JSON.stringify({name}),
  describe:(_label,run)=>run(),it:(title,run)=>callbacks.push({title,run}),after:fn=>cleanup.push(fn),
  join:posix.join,tmpdir:()=>'/tmp',mkdtemp:async prefix=>{
    const dir=prefix+(++serial);folders.add(dir);return dir;
  },
  mkdir:async path=>{folders.add(path);},
  writeFile:async (path,contents)=>{documents.set(path,contents);},
  rm:async name=>{
    for(const path of folders)if(path===name||path.startsWith(name+'/'))folders.delete(path);
    for(const path of documents.keys())if(path.startsWith(name+'/'))documents.delete(path);
  },
  workerScripts:async (root,context)=>{
    const rows=await workerScripts(root,context);
    scriptResults.push(rows.map(r=>[r.plugin.name,r.built.kind]));
    return rows;
  },
});
const workerCases=[];
for(const {title,run} of callbacks){
  const before=scriptResults.length;
  try{await run();}
  finally{while(cleanup.length)await cleanup.pop()();}
  workerCases.push({title,refused:scriptResults.length===before,rows:scriptResults[before]??[]});
}
assert.deepEqual([callbacks.length,attempts,closed,folders.size,documents.size],[3,3,3,0,0]);

// Use the original root selection and omission rules. Directory entries,
// plugin metadata and the official checkout are in-memory fixtures.
const rootCases=[];
const builtinNames={chrome:'pi.chrome',preferences:'pi.preferences',runner:'pi.runner'};
const hosts=api('test-server');
const selection=block(hosts,'export async function builtInRoot(','/**\n * The API a server');
for(const [present,leave] of [
  [true,[]],[true,['chrome']],[true,['preferences','runner']],[true,['runner','runner']],
  [true,['pi.chrome']],[true,['build-notes']],[true,['chrome','preferences','runner']],
  [false,['runner']],[false,['preferences']],[false,[]]
]){
  const copy=Object.keys(builtinNames).filter(name=>present||name!=='runner');
  const roots=load(selection,'{builtInRoot,omittedNames}',{
    PLUGINS:'/official',KINDS:{server:true,worker:true},resolve:x=>x,join:posix.join,
    readdir:async root=>(root==='/official'?Object.keys(builtinNames):[...copy,'build-notes'])
      .map(name=>({name,isDirectory:()=>true})),
    readFile:async path=>JSON.stringify({name:builtinNames[path.split('/')[2]]}),
    stat:async path=>({isDirectory:()=>copy.includes(posix.basename(path))}),
    discoverPlugins:async()=>({plugins:copy.map(name=>({name,layout:'directory'}))}),
  });
  let refused=false,folders=[],omitted=[];
  try{
    folders=(await roots.builtInRoot('/copy',leave,{})).only;
    omitted=[...await roots.omittedNames('/copy',leave)].sort();
  }catch(error){
    assert.match(String(error),/leaveOut names no built-in plugin/);
    refused=true;
  }
  rootCases.push({present,leave,refused,folders,omitted});
}
assert.equal(rootCases.filter(t=>t.refused).length,3);
console.log(rootCases.length,'built-in selections and omissions, including missing folders and unknown names');

const file=new URL('../hashish/testing/testdata/pi-facet-loading.json',import.meta.url);
const body=JSON.stringify({revision,listings,calls,changes,imports,marks,worker_cases:workerCases,root_cases:rootCases},null,2)+'\n';
if(mode==='--write')writeFileSync(file,body);
else assert.equal(readFileSync(file,'utf8'),body);
console.log(listings.length,'repository lists and',calls.length,'facet cases with',calls.flatMap(row=>row.builds).length,'builds and',changes.length,'input checks,',workerCases.length,'original worker cases');
