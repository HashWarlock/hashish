// Compare local checkout naming and facet caching using pinned Chord and Roam.
import {posix} from 'node:path';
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
const {pluginFacet,builtInPlugin}=load(block(api('plugin-facet'),'export function builtInPlugin('),
  '({pluginFacet,builtInPlugin})',{
    ...posix,realpath:async dir=>posix.normalize(dir),MODULES:{server:{},worker:{}},
    PLUGINS:builtins,PLUGIN_API:{},HOST_EXPORTS:{},FACET_CACHE:undefined,KINDS:{worker:{},server:{}},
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
]){
  fail=!!failure;
  const path=scope==='plugins'?root+'/'+folder:scope==='builtins'?builtInPlugin(folder):'/'+folder;
  const call=()=>pluginFacet(path,kind,{},scope==='plugins'?{root}:{});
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
const file=new URL('../hashish/testing/testdata/pi-facet-loading.json',import.meta.url);
const body=JSON.stringify({revision,listings,calls},null,2)+'\n';
if(mode==='--write')writeFileSync(file,body);
else assert.equal(readFileSync(file,'utf8'),body);
console.log(listings.length,'repository lists and',calls.length,'facet cases with',calls.flatMap(row=>row.builds).length,'builds');
