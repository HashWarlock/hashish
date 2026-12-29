// Execute the pinned LocalRunner. Synthetic child exits and a virtual
// monotonic clock make long timers and delayed callbacks deterministic.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';
import {join,posix} from 'node:path';

const [repo,mode]=process.argv.slice(2);
assert.ok(repo && process.argv.length===4 && ['--write','--check'].includes(mode));
const {revision}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.equal(revision,'24110871cb139a4a4cfb77fcec32cc6ceb147708');
const ts=execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',
  revision+':apps/roam/plugins/runner/local-runner.ts'],{encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}});
const js=stripTypeScriptTypes(ts.slice(ts.indexOf('const SESSION_ID =')).replace(/^export /gm,''));
assert.doesNotMatch(js,/\bimport\s*[('"]|^\s*import\s/m);
const data={revision,cases:[]};
async function scenario(name,drive){
  let now=0,pid=0,stopped=false,closed=false,worker;
  const steps=[],timers=new Set(),session='billing',address={params:{session}};
  class Process {
    constructor(){
      this.pid=++pid;this.status='running';this.alive=true;
      this.started=Promise.resolve();this.gone=new Promise(r=>{this.finish=r;});
      worker=this;
    }
    async end(kind){
      this.alive=false;this.finish({kind,reason:'synthetic'});
      await this.gone;
    }
    async stop(){await this.end('stop');}
    async reload(){}
  }
  const bindings={WorkerProcess:Process,join,Session:id=>id,reportError:()=>{},ChordError:Error,
    performance:{now:()=>now},clearTimeout:t=>timers.delete(t),
    setTimeout:(fire,ms)=>{const t={fire,ms,at:now+ms,unref(){}};timers.add(t);return t;}};
  const LocalRunner=Function(...Object.keys(bindings),'"use strict";\n'+js+'\nreturn LocalRunner;')(...Object.values(bindings));
  const runner=new LocalRunner(()=>({dataDir:'root',cacheDir:'cache',worker:{},workerScripts:async()=>[],
    excluded:()=>[],sessions:{suspend:()=>{stopped=true;},recover:()=>{},retry:()=>{stopped=false;}}}));
  async function step(action,ms=0){
    now+=ms;
    switch(action){
      case 'start':
        assert.ok(!stopped && !closed && !runner.state()[session]);
        await runner.start(address,{});break;
      case 'crash':case 'lost':
        await worker.end(action);break;
      case 'tick':
        for(const timer of [...timers].sort((a,b)=>a.at-b.at)){
          if(timer.at<=now && timers.delete(timer)) timer.fire();
        }
        break;
      case 'stop': await runner.stop(session);break;
      case 'retry': runner.retry(session);break;
      case 'rollout': await runner.reload({});break;
      case 'close': closed=true;await runner.close();break;
      default:assert.fail(action);
    }
    const status=runner.state()[session]?.status??'empty';
    const delay=closed?0:([...timers].find(x=>x.ms!==60000)?.ms??0);
    assert.equal(runner.pids().length,Number(status==='running'));
    if(!closed) assert.equal(status==='failed',delay>0);
    steps.push({action,now,status,delay,launch:!closed && !stopped && status==='empty',generation:pid});
    return delay;
  }
  await drive(step);
  if(!closed) await step('close');
  assert.equal(timers.size,0);
  data.cases.push({name,steps});
}
await scenario('crash series and cap',async step=>{
  for(let i=0;i<13;i++){
    await step('start');const delay=await step('crash',1);
    await step('tick',delay-1);await step('tick',1);
  }
  await step('start');await step('crash',3600000);
});
for(const gap of [59999,60000,60001]){
  await scenario('lost link '+gap,async step=>{
    await step('start');await step('lost');await step('start');
    // No periodic tick. The recovery timer itself can run late.
    await step('lost',gap);
  });
}
for(const op of ['tick','rollout','retry']){
  await scenario('stopped before '+op,async step=>{
    await step('start');await step('crash');await step('stop',100);await step(op,900);
    if(op!=='retry') await step('retry');
    await step('start');await step('crash',1);await step('tick',1000);
    await step('start');await step('lost',1);
  });
}
for(const gap of [3599999,3600000]){
  await scenario('failure interval '+gap,async step=>{
    await step('start');await step('crash');await step('tick',1000);
    await step('start');await step('crash',gap-1000);
  });
}
await scenario('rollout while failed',async step=>{
  await step('start');await step('crash');await step('rollout',200);await step('start');
  await step('crash',200);await step('tick',600);await step('tick',400);
});
await scenario('close cancels retry',async step=>{
  await step('start');await step('crash');await step('close',999);await step('tick',600001);
});
const file=new URL('../hashish/internal/chord/testdata/pi-runner.json',import.meta.url);
const output=JSON.stringify(data,null,2)+'\n';
if(mode==='--write') writeFileSync(file,output);
else assert.equal(readFileSync(file,'utf8'),output,'Runner replay differs');
console.log(data.cases.length,'runner cases',data.cases.flatMap(c=>c.steps).length,'transitions');

// Run worker.ts and both callbacks of worker.test.ts verbatim with a
// host adapter. Only the host's two watch streams, roots and clock are
// virtual. The original worker owns when to arm, clear or fire a timer.
const pinned=name=>execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',
  revision+':apps/roam/plugins/runner/'+name],{encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}});
function execute(text,bindings,expression=false) {
  const js=stripTypeScriptTypes(text);
  assert.doesNotMatch(js,/\bimport\s*[('"]|^\s*import\s/m);
  return Function(...Object.keys(bindings),'"use strict";\n'+(expression?'return ':'')+js)(...Object.values(bindings));
}
const original=pinned('worker.ts');
assert.ok(original.includes('export default defineFacet('));
const defineFacet=fn=>fn;
const workerCases=[];
async function fixture(name,options) {
  let now=0,closes=0,live,watched=0,stopped=0;
  const timers=new Set(),steps=[];
  function schedule(fire,ms) {
    const timer={fire,at:now+ms};
    timers.add(timer);return timer;
  }
  const watch=value=>({
    value,
    async watch(){
      watched++;
      return {start:fn=>{this.notify=fn;},stop:async()=>{stopped++;this.notify=undefined;}};
    },
  });
  const activity=watch({references:0,calls:0,jobs:0,lingering:0});
  const busy=watch(0),ended=Promise.withResolvers();
  const runtime={value:{host:{activity},idleMs:options.idleMs,ending:false,close(){
    closes++;options.close();
  }}};
  const facet=execute(original.slice(original.indexOf('export default defineFacet('))
    .replace('export default ',''),{
    defineFacet,WorkerBusy:busy,WorkerRuntime:runtime,runnerPlugin:{id:x=>x},
    contribute:(_host,_key,fn)=>fn({registry:x=>x,onLive:fn=>{live=fn;}}),
    setTimeout:schedule,clearTimeout:t=>timers.delete(t),untilAborted:()=>ended.promise,
  },true);
  facet({});
  const running=live({});
  await new Promise(resolve=>setImmediate(resolve));
  assert.equal(watched,2);assert.equal(timers.size,1);
  const record=(op,delay=0)=>steps.push({op,now,delay,closes,...activity.value,busy:busy.value,ending:runtime.value.ending});
  function change(op,delta,delay=0) {
    Object.assign(activity.value,delta);
    activity.notify();record(op,delay);
  }
  function tick(ms) {
    now+=ms;
    for(const t of [...timers].sort((a,b)=>a.at-b.at)) {
      if(t.at<=now&&timers.delete(t))t.fire();
    }
    record('tick');
  }
  const stubs=new Map();
  for(const stub of options.stubs)stub.facet({serve:(key,make,opts)=>stubs.set(key,{make,opts})});
  return {
    errors:[],tick,change,record,
    busy(value){busy.value=value;busy.notify();record(value?'busy':'clear');},
    ending(){runtime.value.ending=true;record('end');},
    async root(fn){
      const ctx={get:async key=>{
        const {make,opts}=stubs.get(key);
        if(opts?.linger) {
          change('hold',{references:1});
          return {touch:async()=> {
            const value=await make().touch();
            change('release',{references:0,lingering:1},opts.linger);
            schedule(()=>{activity.value.lingering=0;activity.notify();},opts.linger);
            return value;
          }};
        }
        return {wait:async()=>{
          change('call',{calls:1});
          try{return await make().wait();}
          finally{change('return',{calls:0});}
        }};
      }};
      return fn(ctx);
    },
    async close(){
      ended.resolve();await running;
      assert.equal(stopped,2);assert.equal(timers.size,0);
      workerCases.push({name,idle:options.idleMs,steps});
    },
  };
}
let before,after,subject,caseName;
const callbacks=[];
const tests=pinned('test/worker.test.ts');
execute(tests.slice(tests.indexOf('const testNames =')).replace('import.meta.url','"file:///test/worker.test.ts"'),{
  assert,defineFacet,context:{},ids:{session:x=>x},plugin:()=>({local:x=>x}),method:()=>{},str:()=>{},
  fileURLToPath:()=>'/runner',beforeEach:fn=>{before=fn;},afterEach:fn=>{after=fn;},
  describe:(_name,fn)=>fn(),it:(name,run)=>callbacks.push({name,run}),
  mock:{timers:{enable(){},reset(){},tick:ms=>subject.tick(ms)}},
  testPlugin:async(_dir,opts)=>subject=await fixture(caseName,opts),
});
assert.equal(callbacks.length,2);
for(const {name,run} of callbacks) {
  caseName=name;await before();
  try{await run();}
  finally{await after();}
}
const opts={idleMs:1000,close(){},stubs:[]};
const activityTest=await fixture('job, busy and end latch',opts);
activityTest.tick(999);
activityTest.change('job',{jobs:1});
activityTest.tick(1);
activityTest.busy(1);
activityTest.change('finish',{jobs:0});
activityTest.tick(5000);
activityTest.busy(0);
activityTest.tick(999);
activityTest.tick(1);
activityTest.tick(1000);
activityTest.change('hold',{references:1});
activityTest.change('release',{references:0});
activityTest.ending();
activityTest.tick(1000);
await activityTest.close();
const cleanup=await fixture('unload with an armed timer',opts);
cleanup.tick(999);
await cleanup.close();
assert.deepEqual(workerCases.map(x=>x.steps.at(-1).closes),[2,2,1,0]);
const idleFile=new URL('../hashish/testing/testdata/pi-runner-idle.json',import.meta.url);
const idleOutput=JSON.stringify({revision,cases:workerCases},null,2)+'\n';
if(mode==='--write')writeFileSync(idleFile,idleOutput);
else assert.equal(readFileSync(idleFile,'utf8'),idleOutput,'Runner worker replay differs');
console.log(callbacks.length,'original runner worker tests,',workerCases.length,'cases,',
  workerCases.flatMap(c=>c.steps).length,'activity checks');

// The five original storage callbacks run in a virtual installation. A
// gate in readdir takes the place of the test's saturated libuv pool.
// LocalRunner, withCancel and awaitWithContext come from pinned Git blobs.
const contexts=execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',
  revision+':packages/chord/src/context/index.ts'],{encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}});
const code=contexts.slice(contexts.indexOf('export function withCancel(')).replace(/^export /gm,'');
const {withCancel,awaitWithContext}=Function('withAbortSignal','"use strict";\n'+stripTypeScriptTypes(code)+
  '\nreturn {withCancel,awaitWithContext};')((abortSignal,parent)=>({...parent,abortSignal}));
const serverTests=pinned('test/runner.test.ts');
const from=serverTests.indexOf('it("removes one session');
const to=serverTests.indexOf('it("an exit counts once',from);
assert.ok(from>0&&to>from);
const settledSoon=serverTests.slice(serverTests.indexOf('async function settledSoon('),
  serverTests.indexOf('describe("what the local runner'));
function storeRig() {
  const tree=new Set(),record={route:[],reported:[]},removed=[];
  const names=()=>[...tree].sort();
  let paused,atDelete;
  const listing=async (file,options)=>{
    assert.equal(file,'/data/workers');
    if(paused)await paused.promise;
    return options?.withFileTypes?names().map(name=>({name,isDirectory:()=>true})):names();
  };
  const runtime={dataDir:'/data',cacheDir:'/tmp',worker:{},workerScripts:async()=>[],excluded:()=>[],
    sessions:{suspend:id=>record.route.push('suspend '+id+': none'),recover:()=>{}}};
  class Process {
    constructor(_rt,{session}) {
      this.id=session;this.status='running';this.started=Promise.resolve();
      this.gone=new Promise(r=>{this.finish=r;});
    }
    stop() {
      return this.stopping??=(async()=>{
        await record.settled?.();
        record.reported.push('exited '+this.id);
        this.finish({kind:'stop'});
      })();
    }
  }
  const environment={...posix,Session:({session})=>session,WorkerProcess:Process,awaitWithContext,
    invalid:(_code,message)=>new Error(message),readdir:listing,rm:async path=>{
      assert.equal(posix.dirname(path),'/data/workers');
      if(atDelete)await atDelete();
      const name=posix.basename(path);removed.push(name);tree.delete(name);
    }};
  const Runner=Function(...Object.keys(environment),'"use strict";\n'+js+'\nreturn LocalRunner;')(...Object.values(environment));
  const runner=new Runner(()=>runtime);
  const rows=[];
  const adapters={
    t:Object.assign(record,{runtime,runner}),A:'a',context:{},ids:{session:x=>x},assert,withCancel,
    join:posix.join,it:(name,run)=>rows.push({name,run}),
    mkdir:async file=>{if(file!=='/data/workers')tree.add(posix.basename(file));},readdir:listing,
    process:{env:{UV_THREADPOOL_SIZE:'1'}},constants:{O_RDONLY:0,O_RDWR:2},
    execFileSync:cmd=>assert.equal(cmd,'mkfifo'),open:async()=>{
      paused=Promise.withResolvers();await paused.promise;return {close:async()=>{}};
    },openSync:()=>{paused.resolve();return 1;},closeSync:()=>{},
    ready:(_t,id)=>runner.start({params:{session:id}},{}),
    eventually:async (read,accept)=>{
      for(let i=0;i<30;i++){if(accept(read()))return;await new Promise(r=>setImmediate(r));}
      assert.fail('missing worker exit');
    },
  };
  execute(settledSoon+serverTests.slice(from,to),adapters);
  assert.equal(rows.length,5);
  return {runner,rows,names,removed,tree,pause:fn=>{atDelete=fn;}};
}
const stores=[];
for(let i=0;i<5;i++) {
  const rig=storeRig();
  const {name,run}=rig.rows[i];
  await run();await rig.runner.close();
  stores.push({name,kept:rig.names(),removed:rig.removed});
}
// Once rm has begun, an abort must wait for its real result.
for(const fail of [false,true]) {
  const rig=storeRig(),started=Promise.withResolvers(),finish=Promise.withResolvers();
  rig.tree.add('billing');
  rig.pause(async()=>{started.resolve();await finish.promise;if(fail)throw new Error('storage failure');});
  const {context:ctx,cancel}=withCancel({});
  let settled=false;
  const answer=rig.runner.remove('billing',ctx).then(()=>'ok',e=>e.message).finally(()=>{settled=true;});
  await started.promise;
  cancel(new Error('caller left'));await new Promise(r=>setImmediate(r));
  assert.equal(settled,false);finish.resolve();
  assert.equal(await answer,fail?'storage failure':'ok');
  await rig.runner.close();
  stores.push({name:'cancel after deletion started, failure='+fail,kept:rig.names(),removed:rig.removed});
}
const storeFile=new URL('../hashish/testing/testdata/pi-runner-files.json',import.meta.url);
const storeOutput=JSON.stringify({revision,cases:stores},null,2)+'\n';
if(mode==='--write')writeFileSync(storeFile,storeOutput);
else assert.equal(readFileSync(storeFile,'utf8'),storeOutput,'Runner files replay differs');
console.log('5 original worker storage tests, 2 cancellations after deletion started');

// Run the original process controller on fake pipes and a delayed
// commit barrier. A close attempt after child exit must never arm a kill.
const chordSource=path=>execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',
  revision+':packages/chord/src/'+path],{encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}});
const runnerInput={local:ts,worker:pinned('worker-process.ts'),link:chordSource('link/telling.ts'),
  runs:chordSource('node/workers/runs.ts')};
const {processScenarios}=await import('./vroom-runner-process-reference.mjs');
const processCases=await processScenarios(runnerInput);
const exitFile=new URL('../hashish/internal/chord/testdata/pi-runner-exits.json',import.meta.url);
const exitText=JSON.stringify({revision,cases:processCases},null,2)+'\n';
if(mode==='--write')writeFileSync(exitFile,exitText);
else assert.equal(readFileSync(exitFile,'utf8'),exitText,'Worker exit replay differs');
console.log(processCases.length,'pinned worker lifecycle combinations');

const {heldScenarios}=await import('./vroom-runner-held-reference.mjs');
const heldCases=await heldScenarios({...runnerInput,route:chordSource('host/route.ts'),
  path:chordSource('remote/path.ts'),tests:pinned('test/runner-e2e.test.ts')});
const heldFile=new URL('../hashish/internal/chord/testdata/pi-runner-held.json',import.meta.url);
const heldText=JSON.stringify({revision,cases:heldCases},null,2)+'\n';
if(mode==='--write')writeFileSync(heldFile,heldText);
else assert.equal(readFileSync(heldFile,'utf8'),heldText,'Held session replay differs');
console.log(heldCases.length,'original held session tests,',heldCases.flatMap(c=>c.steps).length,'steps');
