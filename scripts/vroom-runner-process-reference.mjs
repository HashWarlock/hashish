// The reference process, timers, IPC and store live in this module.
// No operation can signal a real process. WorkerProcess and TellingLink
// run from the pinned checkout with controlled inputs and timestamps.
import assert from 'node:assert/strict';
import {EventEmitter} from 'node:events';
import {stripTypeScriptTypes} from 'node:module';
import {posix} from 'node:path';

export function compileRunner(input,bindings,expose) {
  const source=stripTypeScriptTypes(input.replace(/^export /gm,''));
  assert.doesNotMatch(source,/\bimport\s*[('"]|^\s*import\s/m);
  return Function(...Object.keys(bindings),'"use strict";\n'+source+'\nreturn {'+expose+'}')( ...Object.values(bindings));
}

export function runnerSources({worker,link,runs,local}) {
  const part=(s,p)=>{assert.ok(s.includes(p),p);return s.slice(s.indexOf(p))};
  const {TellingLink}=compileRunner(part(link,'export class TellingLink'),{},'TellingLink');
  const scripts=compileRunner(part(runs,'export function startSetOf('),{},'startSetOf,runsAll,sameStart');
  const {stateOf}=compileRunner(part(local,'function stateOf('),{},'stateOf');
  const source=part(worker,'export const GRACE_MS');
  const identity=x=>x;
  return {
    stateOf,
    workerClass(environment) {
      return compileRunner(source,{TellingLink,...scripts,join:posix.join,workerControl:identity,workerMessage:identity,
        uncrossedReport:identity,uncrossed:identity,ipcLink:p=>p.inner,reportError:()=>{},...environment},'WorkerProcess').WorkerProcess;
    },
  };
}

export function runnerClock() {
  let now=0;
  const timers=new Set();
  return {
    performance:{now:()=>now},timers,
    setTimeout(fire,delay){
      const t={fire,at:now+delay,unref(){return this}};
      timers.add(t);return t;
    },
    clearTimeout(t){timers.delete(t)},
    advance(by){
      const until=now+by;
      for(;;){
        const first=[...timers].sort((a,b)=>a.at-b.at)[0];
        if(!first||first.at>until)break;
        now=first.at;timers.delete(first);first.fire();
      }
      now=until;
    },
  };
}

export function runnerChannel(child,onClose=()=>{}) {
  let notify;
  const inner={
    onClose(fn){notify=fn},
    close(){
      if(!child.connected)return;
      child.connected=false;
      notify();
      onClose();
    },
  };
  child.inner=inner;child.connected=true;
  return inner;
}

export async function processScenarios(input) {
  const {stateOf,workerClass}=runnerSources(input);
  const cases=[];
  for(const phase of ['waiting','locked','ready']) {
    for(const loss of ['none','server','peer','cancelled']) {
      for(const stop of [false,true]){
        for(const exit of ['zero','nonzero','signal','deadline','late-stop']) {
          if(exit==='late-stop'&&(!stop||!['server','peer'].includes(loss)))continue;
          if(exit==='deadline'&&phase==='ready'&&loss==='none'&&!stop)continue;
          const clock=runnerClock(),child=new EventEmitter(),store=Promise.withResolvers();
          const signal=new AbortController(),events=[],pids=[];
          let gone,settling=false,requested=0;
          child.pid=703;
          const channel=runnerChannel(child);
          child.send=message=>{
            assert.ok(child.connected);
            if(message.kind==='shutdown')requested++;
            else assert.equal(message.kind,'start');
          };
          const WorkerProcess=workerClass({...clock,fork:()=>child,
            process:{env:{},kill:(pid,sig)=>{assert.equal(pid,-child.pid);assert.equal(sig,'SIGKILL');pids.push(pid)}}});
          const runtime={worker:{entry:'synthetic',execArgv:[]},cacheDir:'cache',
            store:{settled(){
              assert.equal(child.connected,false);
              assert.equal(events.at(-1),'exited');
              settling=true;
              return store.promise;
            }},
            workerReported:(name,event)=>{assert.equal(name,'room');events.push(event.kind)},
          };
          const worker=new WorkerProcess(runtime,{kind:'start',session:'room',scripts:[],excluded:[]},
            60000,{abortSignal:signal.signal});
          worker.gone.then(result=>{gone=result});
          if(phase!=='waiting')child.emit('message',{kind:'locked'});
          if(phase==='ready')child.emit('message',{kind:'ready',runs:new Map(),report:{failed:[]}});
          const waiting=stateOf(worker,child.pid).waiting==='lock';
          clock.advance(100);
          if(loss==='cancelled')signal.abort();
          if(loss==='server'||loss==='cancelled')worker.link.close();
          if(loss==='peer')channel.close();
          clock.advance(250);
          if(stop&&exit!=='late-stop')void worker.stop();
          let deadline=0;
          if(exit==='deadline'||exit==='late-stop'){
            assert.ok(clock.timers.size>0);
            deadline=Math.min(...[...clock.timers].map(t=>t.at));
            clock.advance(deadline-351);
            assert.deepEqual(pids,[]);
            clock.advance(1);
            assert.equal(pids.length,1);
          }
          if(exit==='late-stop')void worker.stop();
          const status=worker.status;
          const signalled=exit==='signal'||deadline>0;
          child.emit('exit',signalled?null:exit==='zero'?0:1,signalled?'SIGKILL':null);
          assert.equal(worker.alive,false);
          assert.ok(settling);
          assert.equal(clock.timers.size,0);
          const count=pids.length;
          void worker.stop();
          worker.link.close();
          clock.advance(70000);
          await Promise.resolve();
          assert.equal(gone,undefined);
          assert.equal(pids.length,count,'no signal after the observed exit');
          store.resolve();
          await worker.gone;
          assert.ok(gone);
          assert.deepEqual(events,phase==='ready'?['ready','exited']:['exited']);
          if(exit==='deadline'&&loss==='none'&&!stop){
            assert.equal(gone.reason.includes('previous worker'),waiting);
          }
          cases.push({phase,loss,stop,exit,waiting,status,deadline,requested,result:gone.kind});
        }
      }
    }
  }
  assert.equal(cases.length,101);
  return cases;
}
