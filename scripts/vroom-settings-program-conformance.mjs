// Replay the pinned program tests with in-memory files, pipes and children.
// The simulated machine cannot execute any command or inspect real settings.
import assert from 'node:assert/strict';
import {EventEmitter} from 'node:events';
import {posix} from 'node:path';
import {source,evaluate,save} from './lib-pinned-roam.mjs';

const files=new Map(), active=new Set(), cases=[], runs=[];
const dir='/fixture', pid=41, writer=42;
let before,after;
const host={
  platform:'linux',env:{PATH:'/bin'},
  kill(id,signal){
    if(signal===0){if(!active.has(id))throw Error('gone');return}
    assert.equal(signal,'SIGKILL');
    assert.equal(id,-pid);
    active.delete(pid);
  }
};
class Pipe extends EventEmitter{
  destroy(){this.closed=true}
}
let last;
function spawn(file,args,options){
  assert.deepEqual(options.stdio,['ignore','pipe','pipe']);
  assert.ok(options.detached && options.windowsHide);
  if(args.some(value=>value.includes('\0')))throw Error('unusable argument');
  const child=Object.assign(new EventEmitter(),{stdout:new Pipe(),stderr:new Pipe(),pid});
  active.add(pid);
  last=child;
  queueMicrotask(()=>{
    if(!files.has(file)){child.emit('error',Error('missing'));return}
    assert.equal(options.cwd,dir);
    const send=(pipe,data)=>child[pipe].emit('data',Buffer.from(data));
    switch(posix.basename(file)){
      case 'run.sh':
        send('stdout',options.cwd+'\n');
        send('stderr','no input\n');
        active.delete(pid);
        child.emit('close',3);
        break;
      case 'muchout.sh':send('stdout',Buffer.alloc(4096));break;
      case 'mucherr.sh':send('stderr',Buffer.alloc(4096));break;
      case 'slow.sh':send('stdout','private text');break;
      case 'held.sh':
        active.add(writer);
        files.set(dir+'/pid',String(writer));
        send('stdout','x');
        child.stdout.destroy=()=>{child.stdout.closed=true;active.delete(writer)};
        break;
      case 'wait.sh':files.set(dir+'/pid',String(pid));break;
      default:assert.fail('unrecognized fixture');
    }
  });
  return child;
}
const impl=evaluate(source('plugins/shell-env/run-program.ts'),{spawn,process:host},
  '{runProgram,ProgramFailed}');
const runProgram=async(file,args,options)=>{
  last=undefined;
  const row={file:posix.basename(file),limit:options.maxBytes,timeout:options.timeoutMs};
  try{
    const output=await impl.runProgram(file,args,options);
    runs.push({...row,code:output.code,reason:'',message:''});
    return output;
  }catch(error){
    assert.ok(error instanceof impl.ProgramFailed);
    if(last)assert.ok(last.stdout.closed && last.stderr.closed);
    if(!last)assert.ok(options.signal?.aborted || args.some(arg=>arg.includes('\0')));
    assert.equal(active.size,0);
    runs.push({...row,code:-1,reason:error.reason,message:error.message});
    throw error;
  }
};
evaluate(source('plugins/shell-env/test/run-program.test.ts'),{
  assert,process:host,runProgram,ProgramFailed:impl.ProgramFailed,
  describe:(_,options,fn)=>{assert.ok(!options.skip);before=after=undefined;fn()},
  it:(_,fn)=>cases.push({before,fn,after}),
  beforeEach:fn=>{before=fn},afterEach:fn=>{after=fn},
  async eventually(probe,ok){
    for(let n=0;n<20;n++){
      const answer=await probe();
      if(ok(answer))return answer;
      await new Promise(resolve=>setImmediate(resolve));
    }
    assert.fail('expected child transition');
  },
  tmpdir:()=>'/tmp',join:posix.join,mkdtemp:async()=>dir,realpath:async path=>path,
  readFile:async path=>{if(!files.has(path))throw Error('missing');return files.get(path)},
  writeFile:async(path,body)=>files.set(path,body),
  chmod:async path=>assert.ok(files.has(path)),rm:async path=>{assert.equal(path,dir);files.clear()}
});
for(const test of cases){
  await test.before?.();
  try{await test.fn();assert.equal(active.size,0)}finally{await test.after?.()}
}
assert.equal(cases.length,7);
assert.equal(runs.length,11);
save('internal/roomenv/testdata/pi-settings-program.json',{runs});
console.log('7 Pi program tests, 11 decisions, simulated OS and processes');
