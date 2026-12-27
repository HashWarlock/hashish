// Each transition runs in a fresh V process. No live model service or
// real account is needed. Use a dedicated OS vault for private handles.
import assert from 'node:assert/strict';
import {spawnSync} from 'node:child_process';
import {mkdirSync,mkdtempSync,readdirSync,readFileSync,realpathSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join,resolve} from 'node:path';
import test from 'node:test';
import {isolatedKeyring} from './keyring.mjs';

const windows=process.platform==='win32';
const program=resolve(process.env.HASHISH_SUMMARY_FIXTURE || (windows?'bin/summary-restart.exe':'bin/summary-restart'));
const base=windows?{SystemRoot:process.env.SystemRoot,Path:process.env.PATH}:{PATH:process.env.PATH};
const request='298eb23a-e15a-4be1-acff-8b00b04d53e9';
const secret=/private-review-|private-metadata/;
function scan(root) {
  for(const item of readdirSync(root,{withFileTypes:true})) {
    const file=join(root,item.name);
    if(item.isDirectory())scan(file);
    else if(item.isFile())assert.ok(!secret.test(readFileSync(file,'latin1')),'Private data in product storage');
  }
}

for(const mode of ['plain','cancel','job']) {
  test('Resume one summary via '+mode,{skip:mode==='job' && process.env.HASHISH_TEST_KEYSTORE!=='1'},async t=>{
    const home=realpathSync(mkdtempSync(join(tmpdir(),'summary-')));
    t.after(()=>rmSync(home,{recursive:true,force:true,maxRetries:3}));
    const root=join(home,'product');
    mkdirSync(root,{mode:0o700});
    const isolated=mode==='job' && process.platform==='linux';
    const env=isolated?await isolatedKeyring(t,home):base;
    function run(action,vault=env,refused=false) {
      const child=spawnSync(program,[root,mode,action],{cwd:root,encoding:'utf8',timeout:30000,windowsHide:true,
        env:{...vault,LD_LIBRARY_PATH:process.env.LD_LIBRARY_PATH}});
      assert.ifError(child.error);
      assert.ok(!secret.test(child.stdout+child.stderr),'Leaked provider handle');
      scan(root);
      if(refused){
        assert.equal(child.status,1);
        assert.equal(child.stdout,'');
        assert.equal(child.stderr.trim(),'Summary unavailable');
        return;
      }
      assert.equal(child.status,0,action+' '+child.stderr);
      assert.equal(child.stderr,'');
      const lines=child.stdout.trim().split(/\r?\n/);
      const result=JSON.parse(lines.pop());
      assert.doesNotMatch(JSON.stringify(result),/providerTicket|handle|transcript|prompt/);
      assert.deepEqual(lines,action==='start'?['started']:action==='finish'?['polled']:[]);
      assert.equal(result.summary.requestId,request);
      return result;
    }
    const pending=run('start');
    assert.equal(pending.summary.phase,'poll');
    assert.equal(pending.summary.polls,0);
    assert.deepEqual(pending.summaryUsage,{records:0,inputTokens:0,outputTokens:0});
    assert.deepEqual(run('check'),pending);
    if(isolated) {
      const other=join(home,'other');
      mkdirSync(other,{mode:0o700});
      run('finish',await isolatedKeyring(t,other),true);
      assert.deepEqual(run('check'),pending);
    }
    const completed=run('finish');
    assert.equal(completed.summary.phase,'placed');
    assert.equal(completed.summary.polls,1);
    assert.equal(completed.summary.taskId,pending.summary.taskId);
    assert.equal(completed.sequence,pending.sequence+1);
    assert.deepEqual(completed.summaryUsage,{records:1,inputTokens:12,outputTokens:2});
    assert.deepEqual(run('again'),completed);
    assert.deepEqual(run('check'),completed);
  });
}
