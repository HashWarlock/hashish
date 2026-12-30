// Two real V releases, one long-lived V host, private product and staging
// directories. The operator changes the installation only at checkpoints.
import assert from 'node:assert/strict';
import {spawn} from 'node:child_process';
import {createHash} from 'node:crypto';
import {once} from 'node:events';
import {chmodSync,copyFileSync,existsSync,mkdirSync,mkdtempSync,readFileSync,readdirSync,realpathSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join,resolve} from 'node:path';
import {createInterface} from 'node:readline';
import test from 'node:test';

const windows=process.platform==='win32',suffix=windows?'.exe':'';
const file=n=>resolve(process.env.HASHISH_ROLLOUT_BIN||'bin','rollout-'+n+suffix);
const hash=f=>'sha256:'+createHash('sha256').update(readFileSync(f)).digest('hex');
const first=hash(file('v1')),second=hash(file('v2'));
assert.notEqual(first,second);
const {timeline}=JSON.parse(readFileSync(new URL('../../hashish/internal/pluginworker/testdata/rollout.json',import.meta.url)));
async function trial(mode){
  const sequence=mode==='deployment'?[timeline[0],timeline[1],timeline[4],timeline[5]]:timeline;
  const root=realpathSync(mkdtempSync(join(tmpdir(),'vroom-rollout-')));
  const install=join(root,'install'),scratch=join(root,'scratch');
  mkdirSync(install,{mode:0o700});
  mkdirSync(scratch,{mode:0o700});
  const name='ext.release'+suffix;
  const put=tag=>{
    const to=join(install,name);
    copyFileSync(file(tag),to);
    chmodSync(to,0o700);
  };
  put('v1');
  const child=spawn(file('host'),[mode,first,second],{
    cwd:root,windowsHide:true,timeout:windows?90000:45000,
    env:{...(windows?{SystemRoot:process.env.SystemRoot,PATH:process.env.PATH}:{}),
      LD_LIBRARY_PATH:process.env.LD_LIBRARY_PATH,HASHISH_EXTENSIONS_DIR:install},
  });
  const end=once(child,'close');
  let errors='',stage='',pids=[];
  const events=[];
  child.stderr.on('data',chunk=>{errors+=chunk});
  child.stdin.on('error',()=>{});
  const gone=ids=>{
    if(process.platform==='linux')for(const pid of ids)assert.ok(!existsSync('/proc/'+pid),'worker still alive');
  };
  try{
    for await(const line of createInterface({input:child.stdout,crlfDelay:Infinity})){
      const [event,...rest]=line.split(' ');
      const index=events.length;
      events.push(event);
      const entries=readdirSync(scratch);
      if(event==='closed'){
        assert.deepEqual(entries,[]);
        gone(pids);
      }else{
        assert.equal(entries.length,1);
        const path=join(scratch,entries[0]);
        assert.deepEqual(readdirSync(path),[name]);
        const running=event==='swap'&&index%2===1?'v2':event;
        assert.equal(hash(join(path,name)),running==='v2'?second:first);
        if(event==='install'){
          put('v2');
        }else if(event==='swap'){
          assert.equal(rest[0],index%2===0?'v2':'v1');
          put(rest[0]);
        }else if(event==='changed'){
          const ns=JSON.parse(rest[0]);
          const order=ns.toSorted((a,b)=>a-b);
          assert.equal(ns.length,10);
          assert.ok(ns.every(n=>Number.isSafeInteger(n)&&n>0));
          console.log('Vroom plugin replacement',JSON.stringify({rooms:2,samples:10,
            p50Ns:order[4],maxNs:order[9],ns}));
        }else if(event==='timing'){
          const ns=JSON.parse(rest[0]);
          const order=ns.toSorted((a,b)=>a-b);
          assert.equal(ns.length,100);
          assert.ok(ns.every(n=>Number.isSafeInteger(n)&&n>0));
          console.log('Vroom plugin reapply',JSON.stringify({rooms:2,samples:100,warmup:10,
            p50Ns:order[49],p95Ns:order[94],p99Ns:order[98],ns}));
        }else{
          const step=sequence[index];
          assert.equal(event,step.active);
          assert.equal(rest.length,2);
          assert.ok(rest.every(pid=>/^[1-9]\d*$/.test(pid)));
          assert.notEqual(rest[0],rest[1]);
          if(step.decision==='applied'){
            assert.notEqual(path,stage);
            gone(pids);
          }else{
            assert.equal(path,stage);
            assert.deepEqual(rest,pids);
          }
          pids=rest;
          stage=path;
          // A build failure leaves v1 installed. Other failures occur
          // with the approved v2 file in place but v1 still serving.
          const next=sequence[index+1];
          if(next&&next.status!=='build')put(next.version);
        }
      }
      child.stdin.write('resume\n');
    }
    assert.deepEqual(await end,[0,null],mode+' '+JSON.stringify(events)+' '+errors);
    assert.equal(errors,'');
    const expected=['apply','deployment'].includes(mode)?sequence.map(t=>t.active):mode==='timing'?['timing']:
      mode==='switches'?[...Array(10).fill('swap'),'changed']:['scope','loss'].includes(mode)?[]:['install'];
    assert.deepEqual(events,[...expected,'closed']);
  }finally{
    child.stdin.end();
    await end;
    rmSync(root,{recursive:true,force:true,maxRetries:8,retryDelay:80});
  }
}
test('Two rooms switch approved methods together and keep their processes through failed updates',()=>trial('apply'));
test('The owner panel keeps both V workers on failure, repairs both and restores the rollout record',()=>trial('deployment'));
test('Grant loss, competing ownership and a retired plugin require fresh checks',()=>trial('scope'));
test('An overlapping change cannot replace a running handler or block a peer',()=>trial('overlap'));
test('Close suppresses an in-flight answer and an unpublished update',async()=>{
  await trial('close-call');
  await trial('close-update');
});
test('A lost check stays retired until explicit recovery with the grant and address still intact',()=>trial('loss'));
test('Ten successive releases leave just the last pair of handlers',()=>trial('switches'));
test('Reapplying the active version checks two rooms without a restart',()=>trial('timing'));
