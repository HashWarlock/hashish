// Run the remaining pinned EnvWatch callbacks against a private folder.
// The source under test gets no shell, real profile or registry adapter.
// Only Darwin file events and failure injection use stand-in emitters.
import assert from 'node:assert/strict';
import {EventEmitter} from 'node:events';
import {mkdtemp,mkdir,writeFile,rename,rm,stat} from 'node:fs/promises';
import {statSync,watch as fsWatch,mkdirSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {basename,dirname,join,posix} from 'node:path';
import {source,evaluate,save} from './lib-pinned-roam.mjs';

const tick=()=>new Promise(resolve=>setTimeout(resolve,15));
async function eventually(probe,ok){
  for(let i=0;i<70;++i){
    const value=await probe();
    if(ok(value))return value;
    await tick();
  }
  assert.fail('No matching change');
}
const pi=name=>source('plugins/shell-env/'+name+'.ts');
const impl=pi('env-watch'), suite=pi('test/env-watch.test');
const span=(text,start,end)=>{
  const first=text.indexOf(start),last=text.indexOf(end,first+start.length);
  assert.ok(first>0 && last>first,start);
  return text.slice(first,last);
};
const callbacks=span(suite,'describe("a folder\'s watch on this machine"','it(\n\t\t"stamps a pipe')
  +span(suite,'it("tells its folder made again','it("hashes a file')
  +suite.slice(suite.indexOf('/** Stands in for `fs.watch`'));
const watchImpl=span(impl,'function watchFolder(','/** How much of a file a stamp');
const rows=[];
for(const platform of ['linux','darwin']){
  const probes=[],all=[],before=[],after=[];
  let owner,files,records;
  // Decouple fs mocks from all other tests and from Node's global imports.
  const fs={stat},fsSync={watch:fsWatch};
  function checked(path){
    assert.ok(owner && (path===owner||path.startsWith(owner+'/')));
    return path;
  }
  const code=evaluate(watchImpl,{
    process:{platform},basename,statSync:path=>statSync(checked(path)),stat:path=>fs.stat(checked(path)),
    watch(path,opts,fn){
      checked(path);
      if(platform==='darwin' && fsSync.watch===fsWatch){
        const emitter=Object.assign(new EventEmitter(),{close:()=>files.delete(path)});
        files.set(path,fn);
        return emitter;
      }
      return fsSync.watch(path,opts,fn);
    }
  },'{watchFolder,watchFile}');
  const notify=path=>files.get(path)?.();
  const systemWatchDeps=()=>({
    watchFolder(path,fn){
      const started=code.watchFolder(path,event=>{
        if(event.name!=='.probe')records.push(event.kind+(event.name?'/'+event.name:''));
        fn(event);
      });
      if(started.watch)all.push(started.watch);
      else records.push(started.kind);
      return started;
    },
    watchFile(path,fn){
      if(platform!=='darwin')return;
      const watch=code.watchFile(path,()=>{records.push('file');fn()});
      if(watch)all.push(watch);
      return watch;
    }
  });
  evaluate(callbacks,{
    assert,join,EventEmitter,process:{platform},fs,fsSync,systemWatchDeps,eventually,tmpdir,
    describe:(_,body)=>body(),it:(title,opt,body)=>probes.push({title,skip:!!opt.skip,body:body??opt}),
    beforeEach:fn=>before.push(fn),afterEach:fn=>after.push(fn),
    mkdtemp:async prefix=>owner=await mkdtemp(prefix),
    mkdir:path=>mkdir(checked(path)),mkdirSync:path=>mkdirSync(checked(path)),
    writeFile:async(path,text)=>{await writeFile(checked(path),text);notify(path)},
    rename:async(from,to)=>{await rename(checked(from),checked(to));notify(to)},
    rmSync:(path,opts)=>rmSync(checked(path),opts),rm:(path,opts)=>rm(checked(path),opts),
    syncBuiltinESMExports:()=>{}
  });
  assert.equal(probes.length,10);
  for(const [index,test] of probes.entries()){
    if(test.skip || (platform==='darwin' && ![1,2,3,7].includes(index)))continue;
    if(platform==='linux' && ![5,6].includes(index) && process.platform!=='linux')continue;
    records=[];files=new Map();
    const restore=[],end=[];
    const mock={
      method(obj,key,fn){const old=obj[key];restore.push(()=>obj[key]=old);obj[key]=fn},
      restoreAll(){while(restore.length)restore.pop()()}
    };
    let alarm;
    try{
      for(const fn of before)await fn();
      await Promise.race([test.body({mock,after:fn=>end.push(fn)}),new Promise((_,reject)=>{
        alarm=setTimeout(()=>reject(Error('Timed out at '+test.title)),4000);
      })]);
      // A platform may coalesce or duplicate changes. Store only the
      // observation required by the original test, never unrelated names.
      const outcome=index===3?'none':index===0?'change/.zshrc':
        [1,2,7].includes(index)?'file':index===5?'failed':index===8?'missing':'gone';
      if(outcome!=='none')assert.ok(records.includes(outcome),test.title);
      if(platform==='linux'||index!==3)rows.push({index,platform,outcome});
    }finally{
      clearTimeout(alarm);
      for(const w of all.splice(0))w.close();
      for(const fn of end)fn();
      for(const fn of after)await fn();
      owner=undefined;
    }
  }
}
assert.equal(process.platform,'linux','Regenerate the native Linux fixture on Linux');
rows.sort((a,b)=>a.index-b.index);
assert.deepEqual(rows.map(r=>r.index),Array.from({length:10},(_,i)=>i));
save('internal/roomenv/testdata/pi-settings-native.json',{rows});
console.log('10 pinned callbacks, Linux files and simulated macOS file events');

// Replay Pi's own Fish test with its stand-in shell and in-memory tree.
// Capture paths only. The shell command is never executed.
const login=pi('test/login-shell-env.test'),home='/fixture',entries=[];
const client=evaluate(pi('login-shell-env'),{
  ...posix,tmpdir:()=>'/fixture',mkdtemp:()=>'/fixture/records',mkdir:()=>{},rm:()=>{},
  stat:path=>assert.equal(path,'/fixture/records/interactive/done'),
  readFile:()=>{ throw Error('missing'); },
  readdir:dir=>entries.filter(p=>posix.dirname(p)===dir).map(p=>posix.basename(p)),
  runProgram:()=>assert.fail('No external program')
},'{readLoginShell}');
let runFish,fish;
evaluate(login.slice(0,login.indexOf('describe("a login shell'))+
  span(login,'it("watches each fish snippet','it(\n\t\t"watches a file zsh'),{
  assert,home,join:posix.join,it:(_,body)=>{runFish=body},mkdir:()=>{},
  writeFile:path=>entries.push(path),runCommand:()=>{},
  async readLoginShell(names,setup){
    const result=await client.readLoginShell(names,setup);
    const root=home+'/.config/fish/';
    fish=result.files.filter(p=>p.startsWith(root+'conf.d/')).map(p=>p.slice(root.length));
    return result;
  }
});
await runFish();
assert.deepEqual(fish,['conf.d/keys.fish']);
save('internal/roomenv/testdata/pi-settings-fish.json',{fish});
console.log('1 pinned Fish snippet selection');
