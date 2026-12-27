// Stop the actual V process while a callback holds the lease or after a
// checkpoint commit. Recovery must need no process-local objects.
import assert from 'node:assert/strict';
import {spawn,spawnSync} from 'node:child_process';
import {mkdtempSync,realpathSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join,resolve} from 'node:path';
import test from 'node:test';

const windows=process.platform==='win32';
const program=resolve(process.env.HASHISH_TURN_FIXTURE || (windows?'bin/turn-restart.exe':'bin/turn-restart'));
const env=windows?{SystemRoot:process.env.SystemRoot,Path:process.env.PATH}:{};
const events=['model','tool','decide','stored','finish','answer','idle'];
const lines=text=>text.trim().split(/\r?\n/);

async function stop(root,point) {
  const child=spawn(program,[root,'create',point],{cwd:root,env,timeout:30000,windowsHide:true});
  let output='',errors='',killed=false;
  child.stdout.setEncoding('utf8').on('data',chunk=>{
    output+=chunk;
    if(!killed && /held\r?\n$/.test(output))killed=child.kill('SIGKILL');
  });
  child.stderr.setEncoding('utf8').on('data',chunk=>{errors+=chunk});
  const [code,signal]=await new Promise((resolve,reject)=>{
    child.once('error',reject);
    child.once('close',(code,signal)=>resolve([code,signal]));
  });
  assert.equal(errors,'');
  assert.equal(killed,true);
  assert.notEqual(code,0);
  if(!windows)assert.equal(signal,'SIGKILL');
  assert.deepEqual(lines(output),['resume-3-model',...events.slice(0,events.indexOf(point)+1),'held']);
}

function resume(root) {
  const child=spawnSync(program,[root,'write','none'],{cwd:root,env,encoding:'utf8',timeout:30000,windowsHide:true});
  assert.ifError(child.error);
  assert.equal(child.stderr,'');
  assert.equal(child.status,0);
  return lines(child.stdout);
}

for(const [point,checkpoint,offset] of [
  ['model','3-model',0],['tool','4-tools',1],['decide','5-afterTools',2],
  ['stored','6-hook',4],['finish','6-hook',4],['answer','7-model',5],['idle','8-idle',6],
]) {
  test('Resume at '+checkpoint+' after process loss at '+point,async()=>{
    const root=realpathSync(mkdtempSync(join(tmpdir(),'vroom-turn-')));
    try {
      await stop(root,point);
      assert.deepEqual(resume(root),['resume-'+checkpoint,...events.slice(offset)]);
      assert.deepEqual(resume(root),['resume-8-idle','idle']);
    } finally {
      rmSync(root,{force:true,recursive:true,maxRetries:3});
    }
  });
}
