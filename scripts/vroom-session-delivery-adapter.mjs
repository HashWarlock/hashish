// Pinned delivery runner with a single-attempt scheduler. Keep the actual
// resolution, key, acknowledgment and error filtering at the Pi revision.
// The V side checks restart and redelivery against a real Chord store.
import assert from 'node:assert/strict';
import {compile,part} from './vroom-people-conformance.mjs';
import {file,forbidden} from './vroom-workspace-rules.mjs';
import {reference} from './vroom-request-adapter.mjs';

export const SessionDeliveries={};
const source=file('request-delivery');
export const serve=compile(part(source,'function deliveryKey'),{
  SessionDeliveries,RequestDeliveryJob:{},passCrashGate:async()=>{},chainOnRestartLimit:()=>{},
  retrying:async(_,action)=>action({}),until:async(handle,ok)=>{
    if(!ok(handle.value))await handle.ready.promise;
    return handle.value;
  },
},'serveRequestDeliveries');
const permission=part(file('store'),'const caller = { kind: "agent", session } as const;\n\t\t\t\tconst permission: Permission',
  'return writeRequest((tx) => requests.raiseSession');
export const allowed=compile('function allowed(asks,session,ask){'+permission+'return permission.allowed(asks);}',{
  participant:'participant',AskElevation:{name:'pi.things.elevation'},forbidden,messages:{message:key=>({key})},
  reaches:compile(part(file('rungs'),'export function reaches(rung:'),{RUNGS:['viewer','participant','editor','admin']},'reaches'),
},'allowed');
export const admit=compile(part(file('request-objects'),'function admitSessionWorker','async function projectPage'),
  {constant:x=>x,NO_WORKSPACE:'',DENIED:false,allow:()=>true},'admitSessionWorker');
export const project=compile(part(file('request-objects'),'async function projectRequest','async function mayReadTranscript'),{},'projectRequest');

export function harness(f,clock){
  const queue=new Map(),link={ready:Promise.withResolvers()},errors=[];
  let job;
  const self={
    registry:()=>link,
    job:(_,spec)=>{job=spec;return {};},
  };
  const scheduler=serve(self,{
    incarnation:()=>'',available:args=>api.requests.deliveryPending(api.tx,args.delivery),
    resolve:async args=>{
      const payload=await api.requests.resolveDelivery(api.tx,args.delivery);
      if(payload)queue.get(args).payload=payload;
      return payload;
    },
    acknowledge:async(args,result)=>{
      const {key,payload}=queue.get(args);
      await api.requests.acknowledgeDelivery(api.tx,args.delivery,result);
      f.record('route',{key,session:args.session,result},payload);
    },
  });
  const api=reference(f,clock,undefined,scheduler),db=api.tx;
  db.start=(_,args,{key})=>queue.set(args,{key,running:false});
  const snapshot=()=>[...queue.values()].map(({key,failure})=>({key,failure:failure??''})).sort((a,b)=>a.key.localeCompare(b.key));
  function dispatch(){
    for(const [args,run] of queue){
      if(run.running)continue;
      run.running=true;
      job.run(args,{}).then(()=>queue.delete(args),error=>{
        if(!['Question reply placement failed','request wake placement failed'].includes(error.message)){
          errors.push(error);return;
        }
        run.failure=error.message;
        f.record('route',{key:run.key,session:args.session,failure:run.failure},run.payload);
        delete run.payload;
      });
    }
  }
  async function bridge(facet){
    await facet({}, {contribute:(ref,value)=>{
      assert.equal(ref,SessionDeliveries);link.value=value;link.ready.resolve();
    }});
    dispatch();
  }
  function check(){
    if(errors.length)throw errors[0];
    // Pi can retain an orphan reference until its sleeping job wakes.
    // Compare the deliverable subset. The original callback separately
    // checks the full queue for private text and the final job count.
    const all=snapshot();
    const kept=all.filter(({key})=>db.get('requests',{request:key.split(':')[1]}));
    f.record('queue',{},kept);
    return all;
  }
  return {api,db,bridge,dispatch,check};
}
