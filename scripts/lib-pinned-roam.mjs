// Comparison generator support. Restrict evaluation to reviewed paths in
// the immutable tree. No dependencies from the checkout are imported.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo,mode]=process.argv.slice(2);
assert.ok(repo && process.argv.length===4 && ['--write','--check'].includes(mode));
export const revision='24110871cb139a4a4cfb77fcec32cc6ceb147708';
assert.equal(JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url))).revision,revision);

export function source(name){
  assert.match(name,/^[a-zA-Z0-9./_-]+\.tsx?$/);
  return execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',
    revision+':apps/roam/'+name],{encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}});
}

// Supply explicit stand-ins for imports. Unresolved imports are errors.
export function evaluate(ts,scope={},out='undefined'){
  const js=stripTypeScriptTypes(ts.replace(/^import [^;]+;/gm,'').replace(/^export default /gm,'')
    .replace(/^export \{[^}]*\}(?: from [^;]*)?;/gm,'').replace(/^export /gm,''));
  assert.doesNotMatch(js,/\bimport\s*[('"]|^\s*import\s/m);
  return Function(...Object.keys(scope),'"use strict";\n'+js+'\nreturn '+out+';')(...Object.values(scope));
}

export function save(path,values){
  const data=JSON.stringify({revision,...values},null,2)+'\n';
  const dest=new URL('../hashish/'+path,import.meta.url);
  if(mode==='--write')writeFileSync(dest,data);
  else assert.equal(readFileSync(dest,'utf8'),data,'Pinned fixture differs at '+path);
}
