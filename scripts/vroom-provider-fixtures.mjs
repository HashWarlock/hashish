// Read only pinned local sources and compare or regenerate trusted fixtures.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo,mode]=process.argv.slice(2);
assert.ok(repo&&process.argv.length===4&&['--write','--check'].includes(mode));
const {revision}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.equal(revision,'24110871cb139a4a4cfb77fcec32cc6ceb147708');
const source=(path,extension='.ts')=>execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',
  revision+':'+path+extension],{encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}});
const chord=name=>source('packages/chord/'+name);
const provider=name=>source('apps/roam/plugins/providers/'+name);
function part(text,from,to){
  const lo=text.indexOf(from),hi=to?text.indexOf(to,lo+1):text.length;
  assert.ok(lo>=0&&hi>lo,from);
  return text.slice(lo,hi);
}
function load(text,result,env={}){
  const code=stripTypeScriptTypes(text.replace(/^export /gm,''));
  assert.doesNotMatch(code,/\bimport\s*[('"]|^\s*import\s/m);
  return Function(...Object.keys(env),'"use strict";\n'+code+'\nreturn '+result+';')(...Object.values(env));
}
function fixture(name,data){
  const file=new URL('../hashish/'+name,import.meta.url);
  const actual=JSON.stringify({revision,...data})+'\n';
  if(mode==='--write')writeFileSync(file,actual);
  else assert.equal(readFileSync(file,'utf8'),actual,'Mismatch in '+name);
}

export {source,chord,provider,part,load,fixture};
