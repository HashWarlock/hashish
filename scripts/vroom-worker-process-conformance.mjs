// Linux and Node 24. Run the actual worker fixture only in the isolated
// comparison job or with a trusted Pi repository. No npm install or bundler.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {mkdirSync,mkdtempSync,readFileSync,rmSync,symlinkSync,writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {dirname,join} from 'node:path';

const [repo,mode]=process.argv.slice(2);
if(!repo || !['--check','--write'].includes(mode) || process.argv.length!==4)
  throw Error('Usage: node scripts/vroom-worker-process-conformance.mjs <trusted-pi-repository> --check|--write');
assert.equal(process.platform,'linux','Run the reference processes on Linux. The V replay is portable.');
const revision='24110871cb139a4a4cfb77fcec32cc6ceb147708';
const trees={chord:'e43602b22e70d243ff5880b5433169ff46f03e60',
  schema:'daf6370a4bb37787f67baa57d7d3ff9f0305f4f3',telemetry:'661f5918799e0fdad7ef34d250b0b50996ec1cf5'};
const git=(args,input)=>execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  input,env:{...process.env,GIT_NO_LAZY_FETCH:'1'},maxBuffer:16*1024*1024,
});
const target=new URL('../hashish/internal/chord/testdata/worker-process.json',import.meta.url);
const home=mkdtempSync(join(tmpdir(),'vroom-chord-'));
try {
  const paths=['packages/chord/test/node/fixtures/workers'];
  const modules=join(home,'node_modules/@earendil-works');
  mkdirSync(modules,{recursive:true});
  for(const [pkg,tree] of Object.entries(trees)){
    assert.equal(git(['rev-parse','--verify',revision+':packages/'+pkg]).toString().trim(),tree);
    paths.push('packages/'+pkg+'/src','packages/'+pkg+'/package.json');
    symlinkSync(join(home,'packages',pkg),join(modules,pkg==='chord'?pkg:'pi-'+pkg));
  }
  // Read sealed blobs in one pass. No working-tree code, filters, hooks,
  // symlinks from the source tree or caller-provided scripts enter the run.
  const entries=git(['ls-tree','-rz',revision,'--',...paths]).toString().split('\0').filter(Boolean).map(row=>{
    const match=/^100(?:644|755) blob ([a-f0-9]{40})\t(packages\/[^\n]+)$/.exec(row);
    assert.ok(match && !match[2].split('/').includes('..'));
    return {hash:match[1],path:join(home,match[2])};
  });
  const batch=git(['cat-file','--batch'],entries.map(e=>e.hash+'\n').join(''));
  let offset=0;
  for(const entry of entries){
    const end=batch.indexOf(10,offset);
    assert.ok(end>offset);
    const [hash,kind,length]=batch.toString('utf8',offset,end).split(' ');
    assert.equal(hash,entry.hash);
    assert.equal(kind,'blob');
    offset=end+1+Number(length);
    assert.equal(batch[offset],10);
    mkdirSync(dirname(entry.path),{recursive:true});
    writeFileSync(entry.path,batch.subarray(end+1,offset),{flag:'wx'});
    offset++;
  }
  assert.equal(offset,batch.length);
  // workerMain is the same named export on both entry points. Import
  // workers/child directly to avoid the server-side build dependency.
  const root=join(home,'packages/chord');
  assert.ok(readFileSync(join(root,'src/node/workers/index.ts'),'utf8').includes('export * from "./child.ts";'));
  const file=join(root,'test/node/fixtures/workers/worker.ts');
  const data=readFileSync(file,'utf8');
  const original='import { workerMain } from "../../../../src/node/workers/index.ts";';
  assert.equal(data.split(original).length,2);
  writeFileSync(file,data.replace(original,original.replace('index.ts','child.ts')));
  writeFileSync(join(home,'capture.mjs'),readFileSync(new URL('./reference/worker/capture.mjs',import.meta.url)));
  const traces=JSON.parse(execFileSync(process.execPath,['--conditions=source','--no-warnings','capture.mjs'],{
    cwd:home,timeout:90000,env:{LANG:'C',HOME:home,TMPDIR:home,PATH:dirname(process.execPath)},encoding:'utf8',
  }));
  const snapshot=JSON.stringify({revision,trees,cases:traces},null,2)+'\n';
  if(mode==='--check') assert.equal(snapshot,readFileSync(target,'utf8'));
  else writeFileSync(target,snapshot);
  console.log('Chord worker processes',traces.length,'traces,',traces.flatMap(t=>t.events).length,'control messages');
} finally {
  rmSync(home,{recursive:true,force:true});
}
