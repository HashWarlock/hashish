import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import test from 'node:test';
import '../../hashish/internal/canvas/files.js';

const v = globalThis.VroomFiles;
const bools = [false,true];
const samples = [-1,0,1,16,4095,4096,4097,2**31,2**32+1,NaN,1.5];
const length = n => Number.isInteger(n) && n >= 1 && n <= 4096;

test('lifecycle files gate the complete batch and reject lossy Wasm conversions',() => {
  for (const writer of bools) for (const n of [...samples,15,17]) for (const count of [...samples,15,17]) {
    const allowed = writer && Number.isInteger(n) && Number.isInteger(count) && n>=0 && count>0 && n+count<=16;
    assert.equal(v.accept(writer,n,count),allowed);
  }
  for (const writer of bools) for (const valid of bools) for (const bytes of samples) {
    for (const files of [-1,0,1,63,64,65,2**32+1]) for (const found of bools) {
      for (const occupied of bools) for (const draft of bools) {
        const expected = !writer || files<0 || files>64 ? 0 : !valid ? 5 : !length(bytes) ? 6 :
          occupied ? 3 : draft ? 4 : found ? files===0 ? 7 : 2 : files===64 ? 7 : 1;
        assert.equal(v.choice(writer,valid,bytes,files,found,occupied,draft),expected);
      }
    }
  }
});

test('lifecycle files recheck decoded length, access, scope, revision and explicit replace',() => {
  for (const expected of samples) for (const actual of samples) for (const utf8 of bools) {
    for (const text of bools) for (const secret of bools) for (const json of bools) {
      const code = v.content(expected,actual,utf8,text,secret,json);
      assert.equal(code,!length(expected) || expected!==actual || !utf8 ? 1 : !text ? 2 : secret ? 3 : !json ? 4 : 0);
    }
  }
  const gates = [0,1,2,3,4,5,6,7,2**32+1];
  for (const shown of gates) for (const current of gates) for (const same of bools) for (const active of bools) {
    for (const idle of bools) for (const problem of [0,1,2,3,4,2**32]) {
      assert.equal(v.commit(shown,current,same,active,idle,problem),
        same && active && idle && problem===0 && (shown===1 || shown===2) && shown===current);
    }
  }
});

test('lifecycle files reconcile only matching history and manifest or retry on an unchanged snapshot',() => {
  for (const same of bools) for (const advanced of bools) for (const event of bools) {
    for (const version of bools) for (const bytes of bools) {
      assert.equal(v.receipt(same,advanced,event,version,bytes),
        !same && advanced && event && version && bytes ? 1 : same && !advanced && !event && !version ? 2 : 0);
    }
  }
});

test('pinned Files upload hook and Vroom agree on which paths can be sent and cancelled',() => {
  const read = name => JSON.parse(readFileSync(new URL(name,import.meta.url),'utf8'));
  const {revision,attempts} = read('../../hashish/internal/canvas/testdata/pi-file-panel.json');
  assert.equal(revision,read('../../docs/vroom/upstream.json').revision);
  const trace = Object.fromEntries(attempts.map(t=>[t.name,t]));
  assert.equal(Object.keys(trace).length,14);
  const choose = (exists,prior) => v.choice(true,true,2,4,exists,prior,false);
  const maySend = (shown,now,alive=true) => v.commit(shown,now,true,alive,true,0);
  const create = choose(false,false), occupied = choose(false,true), conflict = choose(true,false);
  assert.deepEqual(trace.duplicate.states.map(state=>state==='sending'),[maySend(1,create),maySend(1,occupied)]);
  assert.equal(trace.wait.sends.length-trace.duplicate.sends.length,Number(maySend(2,occupied)));
  assert.equal(trace['after failure'].sends.length-trace.wait.sends.length,Number(maySend(1,create)));
  assert.equal(trace['retry during replacement'].states[0]==='sending',maySend(1,occupied));
  assert.deepEqual(trace.cancel.states,[]);
  const paths = trace.independent.sends;
  assert.equal(paths.length,3);
  for (const [i,path] of paths.entries()) {
    const prior = paths.slice(0,i).includes(path);
    assert.equal(maySend(1,choose(false,prior)),trace.independent.states[i]==='sending');
    assert.equal(maySend(1,create,false),!trace.close.cancelled[i]);
  }
  assert.equal(trace.conflict.sends.length,Number(maySend(1,conflict)));
  assert.equal(trace.replace.sends.length,Number(maySend(2,conflict)));
  assert.equal(trace.done.states.length,0);
  assert.equal(trace.retry.sends.length-trace.failed.sends.length,Number(maySend(1,create)));
  assert.equal(maySend(1,create,false),!trace['cancel send'].cancelled.at(-1));
  assert.equal(trace['before send'].sends.length,Number(maySend(1,create,false)));
});
