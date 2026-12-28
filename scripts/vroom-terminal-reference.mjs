// Read only Git objects from the pinned terminal sources.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo,mode]=process.argv.slice(2);
if (!repo || !['--write','--check'].includes(mode) || process.argv.length!==4)
  throw Error('Usage: node <terminal comparison> <pi-repository> --check|--write');
const {revision,projects}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[a-f0-9]{40}$/);
const git=(...args)=>execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  maxBuffer:2*1024*1024,env:{...process.env,GIT_NO_LAZY_FETCH:'1'}
});
const root=revision+':apps/roam';
assert.equal(git('rev-parse','--verify',root).toString().trim(),projects['apps/roam'].tree);
const chordRoot=revision+':packages/chord';
assert.equal(git('rev-parse','--verify',chordRoot).toString().trim(),projects['packages/chord'].tree);
const tui=file=>git('cat-file','blob',chordRoot+'/src/node/tui/'+file+'.ts').toString().replace(/^import .*;$/gm,'');
const blob=file=>git('cat-file','blob',root+'/plugins/terminals/'+file);
const source=file=>blob(file+'.ts').toString('utf8');
async function load(text){
  const js=stripTypeScriptTypes(text,{mode:'strip'});
  assert.doesNotMatch(js,/\bimport\s*[(.'"]|^\s*import\s/m);
  return import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));
}
const hex=bytes=>Buffer.from(bytes??[]).toString('hex');

export {mode,revision,blob,source,load,hex,tui};
