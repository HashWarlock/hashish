// Execute only the pinned acceptance and grouping decisions on an in-memory folder.
import {dirname,join,relative,sep} from "node:path/posix";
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

const roam=source('apps/roam/src/accepted-installs.ts');
const suite=source('apps/roam/test/plugin-sources/accepted-installs.test.ts');
assert.equal((suite.match(/^\s*it\("/gm)??[]).length,11);
const chord=path=>source('packages/chord/src/node/plugins/'+path+'.ts');
const holders=block(chord('discover'),'export function nameHolders','\n}');
const group=block(chord('plugins'),'function sharersOf','\n}');
const sharersOf=load(holders+'\n}\n'+group+'\n}','sharersOf',{});
const {manifest,lib}=load(block(suite,'function lib(','/** A server facet'),'({manifest,lib})',{});

const base='/plugins/repo';
const json=JSON.stringify;
const cases=[];
async function judge(label,before,after,dirs=[''],disabled=[]) {
  let files=before;
  async function readFile(path) {
    const key=relative(base,path);
    if (!Object.hasOwn(files,key)) throw Object.assign(new Error('missing'),{code:'ENOENT'});
    return files[key];
  }
  const {AcceptedInstalls,installedVersion}=load(block(roam,'export class AcceptedInstalls'),
    '({AcceptedInstalls,installedVersion})',{readFile,dirname,join,relative,sep});
  const accepted=new AcceptedInstalls();
  const members=()=>dirs.map(dir=>({
    name:'test.'+(dir||'one'),
    package:{dir:join(base,dir),top:base,external:JSON.parse(files[join(dir,'package.json')]).chord?.external??[]}
  }));
  accepted.seen(members());
  await new Promise(resolve=>setImmediate(resolve));
  files=after;
  const current=members();
  const plugins=current.filter(row=>!disabled.includes(row.name));
  const excluded=current.filter(row=>disabled.includes(row.name)).map(plugin=>({plugin}));
  const groups=sharersOf({plugins,excluded});
  assert.equal(groups.size,1);
  const answers=[];
  const restart=await accepted.accept({
    async acceptInstall(judge) {
      for (const [top,all] of groups) answers.push(await judge(top,all,{}));
    }
  },{});
  assert.equal(answers.length,1);
  assert.ok(!restart.size || restart.size===dirs.length);
  const next=answers[0]?'':restart.size?'restart':'apply';
  const versions={};
  for (const {name,package:pkg} of current) {
    const value=await installedVersion(pkg.dir,'lib');
    if (value!==undefined) versions[name]=value;
  }
  cases.push({label,before,after,dirs,disabled,next,versions});
}
function single(range,external,version,lock) {
  const files={'package.json':manifest(range,external)};
  if(version!==null)files['node_modules/lib/package.json']=lib(version,false)['node_modules/lib/package.json'];
  if(lock!==undefined)files['package-lock.json']=lock;
  return files;
}
const initial=single('1',false,'1');
for(const from of [false,true])for(const to of [false,true])
  for(const before of ['1',null])for(const after of ['1','2',null]){
    await judge('external '+[from,to,before,after].join('/'),single('1',from,before),single('2',to,after));
  }
for(const [label,lock] of Object.entries({
  absent:undefined,legacy:'{"lockfileVersion":1}',partial:'{"packages":',malformed:'!',
  nullTable:'{"packages":null}',badType:'{"packages":3}',missingEntry:'{"packages":{}}',
  wrongRange:lib('1',true)['package-lock.json'],matched:lib('2',true)['package-lock.json']
})) await judge(label,initial,single('2',false,'2',lock));
for(const field of ['dependencies','devDependencies','optionalDependencies','peerDependencies']){
  for(const variant of ['equal','wrong','missing','extra']){
    const required={'@scope/tool':'~2','lib':'^1'};
    const locked={lib:variant==='wrong'?'1':'^1','@scope/tool':'~2'};
    if(variant==='extra')locked.more='*';
    if(variant==='missing')delete locked.lib;
    await judge(field+' '+variant,initial,{
      'package.json':json({[field]:required,version:'2'}),
      'package-lock.json':json({packages:{'':{[field]:locked}}})
    });
  }
}
const dirs=['native','plain'];
function workspace(version,topRange,memberRange,hoisted,local){
  const files={
    'package.json':json({version,workspaces:dirs,chord:{plugins:dirs},devDependencies:{tool:'1'}}),
    'native/package.json':manifest('1',true),
    'plain/package.json':'{}',
    'package-lock.json':json({packages:{'':{devDependencies:{tool:topRange}},
      native:{dependencies:{lib:memberRange}},plain:{}}}),
    'node_modules/lib/package.json':json({version:hoisted})
  };
  if(local!==undefined)files['native/node_modules/lib/package.json']=local;
  return files;
}
for(const [label,top,member,hoist,local] of [
  ['unchanged','1','1','1'],['hoisted','1','1','2'],['root mismatch','2','1','2'],
  ['excluded mismatch','1','2','2'],['nearest','1','1','2','{"version":"1"}'],
  ['local edit','1','1','1','{"version":"2"}'],['malformed nearest','1','1','1','{'],
  ['wrong version type','1','1','1','{"version":1}']
])await judge(label,workspace('1','1','1','1'),workspace('2',top,member,hoist,local),dirs,['test.native']);

assert.equal(cases.length,57);
const file=new URL('../hashish/internal/roomplugins/testdata/pi-folder-installs.json',import.meta.url);
const text=json({revision,cases})+'\n';
if(mode==='--write')writeFileSync(file,text);
else assert.equal(readFileSync(file,'utf8'),text,'Stale folder install fixtures');
console.log('Vroom folder installs:',cases.length,'judgments,',cases.filter(c=>c.next==='restart').length,'restarts');
