// Compare the prebuilt artifact boundary. Load the pinned input reader and
// file handle, without loading esbuild or running an installed application.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {createHash} from 'node:crypto';
import {existsSync,mkdtempSync,readFileSync,rmSync,statSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';
import {tmpdir} from 'node:os';
import {dirname,join} from 'node:path';

const [repo,mode]=process.argv.slice(2);
if(!repo||!['--write','--check'].includes(mode)||process.argv.length!==4)
  throw Error('Usage: node scripts/vroom-worker-base-conformance.mjs <trusted-pi-repository> --check|--write');
assert.equal(process.platform,'linux');
const revision='24110871cb139a4a4cfb77fcec32cc6ceb147708';
const chord=revision+':packages/chord';
const git=(...args)=>execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'},
});
assert.equal(git('rev-parse','--verify',chord).trim(),'e43602b22e70d243ff5880b5433169ff46f03e60');
const source=file=>git('cat-file','blob',chord+'/src/node/'+file+'.ts');
const files=source('workers/base');
const inputs=source('plugins/base-inputs');
const ts=inputs+'\n'+files.replace(/^import .* from "\.\.\/(?:esbuild|plugins\/base-inputs)\.ts";$/gm,'');
const js=stripTypeScriptTypes(ts,{mode:'strip'});
for(const line of js.match(/^import .*$/gm))assert.match(line,/from "node:[a-z/]+";/);
const {workerBaseOf,readRecorded}=await import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));

const root=mkdtempSync(join(tmpdir(),'vroom-base-source-'));
const path=join(root,'built.mjs');
const handles=[];
const build=async()=>{
  const inputs=new Map();
  const contents=await readRecorded(path,inputs);
  assert.equal(inputs.size,1);
  assert.equal(inputs.get(path),createHash('sha256').update(contents).digest('hex'));
  return {inputs,files:[{name:'worker.mjs',contents}]};
};
const open=(bundle,dir)=>{
  const handle=workerBaseOf(bundle,dir);
  handles.push(handle);
  return handle;
};
const run=handle=>{
  const file=handle.file();
  assert.equal(statSync(dirname(file)).mode&0o777,0o700);
  assert.equal(statSync(file).mode&0o777,0o600);
  return execFileSync(process.execPath,[file],{encoding:'utf8',env:{LC_ALL:'C'}}).trim();
};
try{
  writeFileSync(path,'console.log("v1")');
  const bundle=await build();
  const dir=join(root,'unused');
  open(bundle,dir).remove();
  assert.ok(!existsSync(dir));
  const handle=open(bundle),peer=open(bundle);
  const initial=run(handle);
  const file=handle.file();
  writeFileSync(path,'console.log("v2")');
  const installed=run(handle);
  assert.equal(file,handle.file());
  rmSync(file);
  const restored=run(handle);
  const after=handle.file();
  assert.notEqual(after,file);
  assert.ok(!existsSync(dirname(file)));
  assert.equal(peer.inputs.get(path),handle.inputs.get(path));
  const other=peer.file();
  assert.notEqual(other,after);
  handle.remove();
  assert.ok(!existsSync(dirname(after)));
  const held=run(peer);
  peer.remove();
  assert.ok(!existsSync(dirname(other)));
  const next=open(await build());
  assert.notEqual(next.inputs.get(path),handle.inputs.get(path));
  const restart=run(next);
  const values={initial,installed,restored,held,restart};
  assert.deepEqual(values,{initial:'v1',installed:'v1',restored:'v1',held:'v1',restart:'v2'});
  const output=JSON.stringify({revision,values},null,2)+'\n';
  const target=new URL('../hashish/internal/chord/testdata/worker-base.json',import.meta.url);
  if(mode==='--write')writeFileSync(target,output);
  else assert.equal(readFileSync(target,'utf8'),output);
  console.log('Chord worker base: five launches, installation change, cache loss, peer handle, restart',mode);
}finally{
  for(const handle of handles)handle.remove();
  rmSync(root,{recursive:true,force:true});
}
