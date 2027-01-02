// Shared test reader. Only load files from the reviewed Roam tree.
// Chord implements message ownership and keeps the active formatter per language.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';
import {translationReference} from './vroom-translations-reference.mjs';

const [repo,mode]=process.argv.slice(2);
if(!repo || !['--check','--write'].includes(mode) || process.argv.length!==4)
  throw Error('Usage: node <catalog comparison> <pi-repository> --check|--write');
const {revision,projects}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[0-9a-f]{40}$/);
const git=(args,input)=>execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  env:{...process.env,GIT_NO_LAZY_FETCH:'1'},input,maxBuffer:16*1024*1024,
});
const root=revision+':apps/roam';
assert.equal(git(['cat-file','-t',revision]).toString().trim(),'commit');
assert.equal(git(['rev-parse','--verify',root]).toString().trim(),projects['apps/roam'].tree);
const plugin='plugins/translations/';
const paths=git(['ls-tree','-r','--name-only',root]).toString().trim().split('\n')
  .filter(path=>/^(?:plugins\/[a-z-]+|src\/things)\/(?:plugin\.json|plugin\.ts|(?:page-)?messages\.ts)$/.test(path)
    || (path.startsWith(plugin)&&path.endsWith('.ts')&&!path.includes('/test/')));
const blobs=git(['cat-file','--batch'],paths.map(path=>root+'/'+path+'\n').join(''));
const files=new Map();
let offset=0;
for(const path of paths) {
  const next=blobs.indexOf(10,offset);
  const [,size]=/^([a-f0-9]{40}) blob (\d+)$/.exec(blobs.toString('ascii',offset,next)).slice(1);
  offset=next+1;
  files.set(path,blobs.toString('utf8',offset,offset+Number(size)));
  offset+=Number(size)+1;
}
assert.equal(blobs.length,offset);
function blob(path){const code=files.get(path);assert.ok(code,path);return code}
function script(path){
  const js=stripTypeScriptTypes(blob(path).replace('export default defineFacet(','const install=defineFacet('),{mode:'strip'})
    .replace(/^import\s+[\s\S]*?from\s*"[^"\n]+";/gm,'').replace(/^export\s+/gm,'');
  assert.doesNotMatch(js,/\bimport\s*[(.'"]|^\s*import\s/m);
  return js;
}
function declarations(path,expression,inputs={}){
  return runInNewContext(script(path)+'\n;('+expression+')',{...inputs},
    {filename:path,codeGeneration:{strings:false,wasm:false}});
}
// The source plugin helper receives an English map and an optional
// subnamespace. Preserve the source list and its original key order.
const chord=await translationReference((...args)=>git(args).toString(),revision,projects);
const api=git(['cat-file','blob',revision+':packages/chord/src/surfaces/format.ts']).toString();
function imported(ts,scope,out) {
  const code=stripTypeScriptTypes(ts).replace(/^import [^;]+;/gm,'').replace(/^export /gm,'');
  assert.doesNotMatch(code,/\bimport\s*[(.'"]|^\s*import\s/m);
  return runInNewContext(code+'\n;('+out+')',scope,{codeGeneration:{strings:false,wasm:false}});
}
const format=imported(api,{currentLanguage:chord.currentLanguage},'{formatNumber,formatTime}');
format.formatBytes=imported(git(['cat-file','blob',root+'/src/api/v1/shared/format-bytes.ts']).toString(),{...format},'formatBytes');
const origin=plugin+'sources.ts';
const aliases={};
for(const [,path,alias] of blob(origin).matchAll(/\{ file: "([^"]+)", catalog: "[^"]+", messages: (\w+) \}/g)){
  const [,name,owner]=/export const (\w+) = (\w+)\.messages\(/.exec(blob(path));
  const [,namespace]=/ = plugin\("([^"]+)"\)/.exec(blob(path.replace(/[^/]+$/,'plugin.ts')));
  aliases[alias]=declarations(path,name,{...format,[owner]:{
    messages:(rows,suffix)=>chord.defineMessages(namespace+(suffix?'.'+suffix:''),rows),
  }});
}
const {sources,untranslated}=declarations(origin,'{sources,untranslated}',aliases);
const sourceFiles=paths.filter(p=>p.endsWith('messages.ts')&&!p.startsWith(plugin));
assert.deepEqual([...sources].map(s=>s.file).sort(),sourceFiles.sort());
const plugins=paths.filter(p=>p.startsWith('plugins/')&&p.endsWith('/plugin.json'))
  .map(path=>JSON.parse(blob(path)).name).sort();
const languagesByName={},edges={};
for(const [,name,id] of blob(plugin+'languages.ts').matchAll(/import \{ (\w+) \} from "\.\/catalogs\/([\w-]+)\.ts"/g)){
  const path=plugin+'catalogs/'+id+'.ts';
  const values={};
  const spacing=id.startsWith('zh-')?declarations(plugin+'catalogs/'+id+'/spacing.ts','{afterHan,beforeHan,spaced}'):{};
  edges[id]=[];
  if(spacing.spaced){
    for(let i=0;i<65536;i++){
      const letter=String.fromCharCode(i);
      if(spacing.spaced(letter)===letter) continue;
      const runs=edges[id];
      if(runs.at(-1)===i-1)runs[runs.length-1]=i;
      else runs.push(i,i);
    }
  }
  for(const [,source,alias,file] of blob(path).matchAll(/import \{ (\w+)(?: as (\w+))? \} from "\.\/([^"]+)"/g)){
    values[alias||source]=declarations(plugin+'catalogs/'+file,source,{...format,...spacing});
  }
  languagesByName[name]=declarations(path,name,values);
}
const languages=declarations(plugin+'languages.ts','languages',languagesByName);
assert.equal(languages.length,7);
assert.equal(sources.length,41);

export {aliases,blob,chord,declarations,edges,languages,mode,paths,plugin,plugins,revision,script,sources,untranslated};
