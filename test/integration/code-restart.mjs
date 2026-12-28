// Exercise the native executable against private stores. Kill after a
// durable receipt and from inside the callback, before its result is saved.
import assert from 'node:assert/strict';
import {spawn} from 'node:child_process';
import {mkdtempSync,readFileSync,realpathSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join,resolve} from 'node:path';
import test from 'node:test';

const pin=JSON.parse(readFileSync(new URL('../../hashish/internal/durable/testdata/pi-codemode.json',import.meta.url)));
const windows=process.platform==='win32';
const program=resolve(process.env.HASHISH_CODE_FIXTURE || (windows?'bin/code-restart.exe':'bin/code-restart'));
const env=windows?{SystemRoot:process.env.SystemRoot,Path:process.env.PATH}:{};

async function launch(root,mode,script,point) {
  const kill=point!=='none' && point!=='measure';
  const child=spawn(program,[root,mode,script,point],{cwd:root,env,timeout:60000,windowsHide:true});
  let text='',err='',sent=false;
  child.stdout.setEncoding('utf8').on('data',chunk=>{
    text+=chunk;
    if(kill && !sent && /held\r?\n$/.test(text))sent=child.kill('SIGKILL');
  });
  child.stderr.setEncoding('utf8').on('data',chunk=>{err+=chunk});
  const [code,signal]=await new Promise((resolve,reject)=>{
    child.once('error',reject);
    child.once('close',(code,signal)=>resolve([code,signal]));
  });
  assert.equal(err,'',err);
  const lines=text.trim().split(/\r?\n/);
  if(kill) {
    assert.ok(sent,point+' '+text);
    assert.notEqual(code,0);
    if(!windows)assert.equal(signal,'SIGKILL');
    assert.equal(lines.pop(),'held');
    assert.equal(lines.at(-1),point);
  } else {
    assert.equal(code,0);
    if(point==='measure') {
      const ns=JSON.parse(lines.pop()), sorted=ns.toSorted((a,b)=>a-b);
      assert.equal(ns.length,100);
      assert.ok(ns.every(n=>Number.isSafeInteger(n)&&n>0));
      console.log('Vroom code recovery',JSON.stringify({warmup:10,samples:100,p50Ns:sorted[49],
        p95Ns:sorted[94],p99Ns:sorted[98],ns}));
    }
  }
  return lines;
}

async function verify(points,script='script',measure=false) {
  const root=realpathSync(mkdtempSync(join(tmpdir(),'vroom-code-')));
  try {
    let seq=2,status='empty',terminal;
    const ids=new Map(),dispatches=[];
    for(const point of [...points,measure?'measure':'none','none']) {
      const lines=await launch(root,seq===2?'create':'write',script,point);
      assert.equal(lines.shift(),'open '+seq+' '+status);
      if(point==='none'||point==='measure') {
        const result=JSON.parse(lines.pop());
        if(terminal) {
          assert.deepEqual(lines,[]);
          assert.deepEqual(result,terminal);
        }
        terminal=result;
      }
      for(const line of lines) {
        if(line.startsWith('commit-')) {
          assert.equal(line,'commit-'+(++seq));
        } else if(line.startsWith('dispatch ')) {
          const [,label,id]=line.split(' ');
          assert.match(id,/^sha256:[a-f0-9]{64}$/);
          if(ids.has(label))assert.equal(ids.get(label),id);
          ids.set(label,id);
          dispatches.push(label);
        } else {
          assert.equal(line,'effect-'+dispatches.at(-1));
        }
      }
      const waiting=(script==='script'?[6,10]:[4]).includes(seq);
      status=terminal?.status??(seq===13?'completed':waiting?'waiting':'running');
      if(point.startsWith('effect-'))assert.equal(seq,({p:4,a:8,b:12,c:6})[point.at(-1)]);
    }
    assert.equal(new Set(ids.values()).size,ids.size);
    assert.equal(terminal.sequence,seq);
    assert.equal(terminal.request,'billing');
    if(script==='unsafe') {
      assert.deepEqual(dispatches,['c']);
      assert.deepEqual(terminal,{request:'billing',status:'completed',sequence:7,journaled:0,
        result:'rejected: Tool charge '+pin.interrupted});
    } else if(points.includes('commit-4')||points.includes('effect-p')) {
      assert.deepEqual(dispatches,points.includes('effect-p')?['p']:[]);
      assert.deepEqual(terminal,{request:'billing',status:'failed',sequence:5,journaled:0,
        error:'Tool fast '+pin.interrupted});
    } else {
      const effects=['p','a','b'].flatMap(label=>Array(1+points.filter(p=>p==='effect-'+label).length).fill(label));
      assert.deepEqual(dispatches,effects);
      assert.deepEqual(terminal,{request:'billing',status:'completed',sequence:13,journaled:3,result:pin.expected});
    }
  } finally {
    rmSync(root,{recursive:true,force:true,maxRetries:3});
  }
}

for(let seq=3;seq<=13;seq++) {
  test('Restore a script after commit '+seq,()=>verify(['commit-'+seq]));
}
for(const label of ['p','a','b','c']) {
  test('Lose the result of '+label+' before publication',()=>verify(['effect-'+label],label==='c'?'unsafe':'script'));
}
test('Park twice and resume through successive writer losses',()=>verify(['commit-6','commit-7','commit-8','commit-10','commit-11'], 'script',true));
test('Reuse the same key for every replayable retry',()=>verify(['effect-a','effect-a','effect-b']));
