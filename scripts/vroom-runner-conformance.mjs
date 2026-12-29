// Execute the pinned LocalRunner. Synthetic child exits and a virtual
// monotonic clock make long timers and delayed callbacks deterministic.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';
import {join} from 'node:path';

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
