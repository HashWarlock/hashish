// Compile selected Pi components in a blank network-isolated page.
// Require the same pinned React and build packages across all suites.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {createRequire,stripTypeScriptTypes} from 'node:module';
import {readFileSync} from 'node:fs';
import {fileURLToPath} from 'node:url';

const root=new URL('../test/integration/',import.meta.url);
const local=createRequire(new URL('package.json',root));
const {build}=local('esbuild'),{chromium}=local('playwright');
const [repo,mode]=process.argv.slice(2);
assert.ok(repo && process.argv.length===4 && ['--write','--check'].includes(mode));
const {revision}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.equal(revision,'24110871cb139a4a4cfb77fcec32cc6ceb147708');
function blob(path) {
  return execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',revision+':'+path],
    {encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}});
}
export {blob as pinnedBlob,local as integration};
const lock=JSON.parse(blob('package-lock.json'));
const installed=JSON.parse(readFileSync(new URL('package-lock.json',root)));
for(const name of ['react','react-dom','esbuild','scheduler']){
  const key='node_modules/'+name;
  assert.equal(installed.packages[key].integrity,lock.packages[key].integrity);
  assert.equal(local(name+'/package.json').version,lock.packages[key].version);
}
export const source=(name,start,end)=>{
  const text=blob('apps/roam/'+name);
  const i=text.indexOf(start),j=end?text.indexOf(end,i+1):text.length;
  assert.ok(i>=0 && j>i,name);
  const part=text.slice(i,j).replace(/^export /gm,'');
  assert.doesNotMatch(part,/\bimport\s*(?:[('"{}*]|type\s)/);
  return name.endsWith('.ts') ? stripTypeScriptTypes(part) : part;
};
export async function renderCases(frame,fragment){
  const runtime=readFileSync(new URL(frame,root),'utf8');
  const compiled=await build({stdin:{contents:runtime+'\n'+fragment,loader:'tsx',
    resolveDir:fileURLToPath(root)},bundle:true,platform:'browser',jsx:'automatic',write:false,
    define:{'process.env.NODE_ENV':'"production"'}});
  const browser=await chromium.launch({executablePath:process.env.CHROMIUM_PATH,headless:true});
  try {
    const page=await browser.newPage({serviceWorkers:'block'});
    const errors=[];
    page.on('pageerror',error=>errors.push(error.message));
    await page.route('**/*',route=>route.abort());
    await page.setContent('<main id="root"></main>');
    await page.addScriptTag({content:compiled.outputFiles[0].text});
    assert.deepEqual(errors,[]);
    const cases=await page.evaluate(()=>window.replay());
    assert.deepEqual(errors,[]);
    return cases;
  } finally { await browser.close(); }
}
