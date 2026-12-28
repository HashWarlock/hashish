// Read a pinned object tree, without checking out or installing Pi.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo,mode]=process.argv.slice(2);
assert.ok(repo && ['--write','--check'].includes(mode) && process.argv.length===4);
const {revision,projects}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[a-f0-9]{40}$/);
const git=(...args)=>execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  maxBuffer:2*1024*1024,encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}
});
const root=revision+':apps/roam';
assert.equal(git('rev-parse','--verify',root).trim(),projects['apps/roam'].tree);
const source=path=>git('cat-file','blob',root+'/plugins/'+path);
async function load(text){
  const js=stripTypeScriptTypes(text,{mode:'strip'});
  assert.doesNotMatch(js,/\bimport\s*[(.'"]|^\s*import\s/m);
  return import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));
}
function fixture(path,value){
  const url=new URL('../hashish/internal/'+path,import.meta.url);
  const json=JSON.stringify({revision,...value})+'\n';
  if(mode==='--write')writeFileSync(url,json);
  else assert.ok(readFileSync(url,'utf8')===json,'Stale '+path);
}
export {source,load,fixture};
