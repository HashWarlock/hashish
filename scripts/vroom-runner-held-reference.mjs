// Run the pinned held-session tests through Pi's real Route, Path,
// LocalRunner, WorkerProcess and TellingLink. Only the transport, client
// probe, host registry, store and clock are fixtures. No IPC leaves Node.
import assert from 'node:assert/strict';
import {EventEmitter} from 'node:events';
import {posix} from 'node:path';
import {compileRunner,runnerChannel,runnerClock,runnerSources} from './vroom-runner-process-reference.mjs';

const flush=()=>new Promise(done=>setImmediate(done));
const session='billing', context={}, WorkerRunners={}, ServerRuntime={}, Probe={};
const Session=params=>({params,key:params.session});
class ChordError extends Error {
  constructor({code,message}){super(message);this.code=code}
}
function definitions(source){
  const part=(input,anchor)=>{
    assert.ok(input.includes(anchor),anchor);
    return input.slice(input.indexOf(anchor));
  };
  const {Path}=compileRunner(part(source.path,'const RELEASED:'),{ChordError},'Path');
  const {Route}=compileRunner(part(source.route,'export class Route'),{
    Path,ChordError,kindParams:x=>x,checkAddress:(_kind,_data,params)=>Session(params),
    forbidden:message=>new ChordError({code:'forbidden',message}),
    asChordError:x=>x,keptError:x=>x,untraced:()=>true,
  },'Route');
  return {Route,workerClass:runnerSources(source).workerClass,local:part(source.local,'const SESSION_ID =')};
}

function rig({Route,workerClass,local}){
  const clock=runnerClock(),steps=[],children=new Map();
  let child,generation=0,runner,route,path,finishing=false;
  const record=action=>{if(!finishing)steps.push({action,at:clock.performance.now()})};
  function exit(p,code){
    assert.equal(children.delete(p.pid),true);
    record(code===0?'exit':'crash');
    p.emit('exit',code,null);
  }
  function fork(){
    assert.equal(children.size,0);
    const p=new EventEmitter();
    p.pid=++generation;
    children.set(p.pid,p);child=p;
    runnerChannel(p);
    p.send=message=>{
      if(message.kind==='shutdown'){
        // The queued stop may run after retry has lifted suspension.
        p.stopping=true;
        queueMicrotask(()=>exit(p,0));
        return;
      }
      assert.equal(message.kind,'start');
      assert.equal(message.session,session);
      queueMicrotask(()=>{
        if(p.stopping)return;
        p.emit('message',{kind:'locked'});
        p.emit('message',{kind:'ready',report:{failed:[]},runs:new Map()});
        record('ready');
      });
    };
    return p;
  }
  const WorkerProcess=workerClass({...clock,ChordError,fork,
    process:{env:{},kill:(pid,sig)=>{assert.equal(sig,'SIGKILL');assert.equal(pid,-generation)}}});
  const {LocalRunner}=compileRunner(local,{...clock,Session,WorkerProcess,ChordError,join:posix.join,
    reportError:()=>{}},'LocalRunner');
  const runtime={dataDir:'/data',cacheDir:'/cache',worker:{entry:'synthetic',execArgv:[]},
    workerIdleMs:60000,store:{settled:async()=>{}},excluded:()=>[],workerReported:()=>{},
    workerScripts:async ctx=>{if(!ctx.apply)record('start');return []},
    sessions:{
      suspend:a=>route.suspend(a.key),retry:a=>route.retry(a.key),recover:a=>route.recover(a.key),
    },
  };
  runner=new LocalRunner(()=>runtime);
  const host={closing:false,report:()=>{},routeLink(link){
    const entry={open:true,greeted:true,pid:child.pid};
    link.onClose(()=>{entry.open=false;route.closed(entry)});
    return entry;
  }};
  route=new Route({kind:'session'},{
    authorize:principal=>principal==='viewer',resolve:(a,ctx)=>runner.start(a,ctx),
  },host,context);
  assert.throws(()=>route.path({session},'revoked',context),{code:'forbidden'});
  assert.equal(generation,0);

  const pid={value:0},state={value:{kind:'loading'}};
  const held={
    pid,state,
    attach(link){pid.value=link.pid;state.value={kind:'live'}},
    dropped(){state.value={kind:'loading'}},
    unreachable(error){state.value={kind:'failed',cause:{kind:'waiting',error}}},
    async busy(ms){
      assert.equal(ms,0);
      assert.equal(state.value.kind,'live');
      assert.deepEqual(runner.pids(),[pid.value]);
      assert.equal(path.link.pid,pid.value);
      assert.equal(child.connected,true);
      checkpoint('call');
    },
    async crash(){exit(child,1);await flush();checkpoint('check')},
    async unlink(){
      record('unlink');child.inner.close();exit(child,0);await flush();checkpoint('check');
    },
  };
  function checkpoint(action){
    const status=runner.state()[session]?.status??'empty';
    const value=state.value;
    const binding=value.kind==='failed'&&/suspended/.test(value.cause.error.message)?'suspended':value.kind;
    steps.push({action,at:clock.performance.now(),status,binding,generation,attached:path.link?.pid??0});
  }
  async function waitFor(read,accept){
    for(let i=0;i<12;i++){
      await flush();
      const result=await read();
      if(accept(result))return result;
      if(i===2&&runner.state()[session]?.status==='failed'){
        const next=Math.min(...[...clock.timers].map(t=>t.at));
        const delay=next-clock.performance.now();
        assert.ok(delay>0&&delay<60000);
        clock.advance(delay-1);record('tick');checkpoint('check');
        clock.advance(1);record('tick');
      }
    }
    assert.fail('held session did not settle: '+JSON.stringify(steps));
  }
  const client={
    hold(probe,params){
      assert.equal(probe,Probe);
      assert.equal(path,undefined);
      record('hold');
      path=route.path(params,'viewer',context);
      path.attach(held);
      return held;
    },
    async get(probe,params){
      this.hold(probe,params);
      await waitFor(()=>state.value,s=>s.kind==='live');
      checkpoint('check');return held;
    },
  };
  const controls={
    state:()=>runner.state(),
    async stop(id){record('stop');await runner.stop(id);await flush();checkpoint('check')},
    retry(id){record('retry');runner.retry(id)},
  };
  const t={
    host:{async registry(key){assert.ok(key===WorkerRunners||key===ServerRuntime);return {value:key===WorkerRunners?controls:runtime}}},
    workers:async()=>runner.state(),
    async apply(){record('apply');const result=await runner.reload({apply:true});await flush();checkpoint('check');return result},
  };
  const rows=[];
  return {
    rows,steps,
    bindings:{context,WorkerRunners,ServerRuntime,Probe,assert,alive:n=>children.has(n),
      it:(name,run)=>rows.push({name,run}),within:()=>context,runnerServer:async()=>t,
      oneSession:async()=>({client,session}),eventually:waitFor,until:(cell,accept)=>waitFor(()=>cell.value,accept)},
    async finish(){
      await flush();
      checkpoint('check');
      assert.equal(route.holders().length,1);
      path.detach(held);record('release');
      finishing=true;host.closing=true;
      await runner.close();await flush();
      assert.equal(clock.timers.size,0);
      assert.equal(children.size,0);
      assert.equal(route.holders().length,0);
    },
  };
}

export async function heldScenarios(source){
  const defs=definitions(source),cases=[];
  const lines=source.tests.split('\n');
  for(const line of [371,392,411,454,470,497]){
    const end=lines.indexOf('\t});',line);
    assert.ok(lines[line-1].startsWith('\tit("')&&end>line&&end-line<50);
    const test=rig(defs);
    compileRunner(lines.slice(line-1,end+1).join('\n'),test.bindings,'');
    assert.equal(test.rows.length,1);
    const [{name,run}]=test.rows;
    await run();await test.finish();
    cases.push({line,name,steps:test.steps});
  }
  return cases;
}
