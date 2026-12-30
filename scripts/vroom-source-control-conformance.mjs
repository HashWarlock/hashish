// Run the unmodified pi.control.sources cases twice with their scripted
// base. Only the adapters (world, clock, disk, transport) are local.
import assert from 'node:assert/strict';
import {mock} from 'node:test';
import {mkdtemp,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join,resolve} from 'node:path';
import {execFileSync} from 'node:child_process';
import {evaluate,save} from './lib-pinned-roam.mjs';
import {suite,ids} from './lib-pinned-failures.mjs';
import {file,fixtures,FollowedValue,withCancel,context,ServerRuntime,ServerCommands,ControlPlugins,
  SourcesObject,chip,sourceCommands,piSources} from './lib-pinned-source-control.mjs';
import {vSources} from './lib-v-source-control.mjs';

const scratch=await mkdtemp(join(tmpdir(),'vroom-source-host-'));
const driver=process.env.HASHISH_SOURCE_DRIVER??join(scratch,'sources');
const clean=value=>JSON.parse(JSON.stringify(value));
const methods=['lookUp','install','add','cancel','removeSource','update','retrySource',
  'list','checkUpdates','setAutomatic'];

async function replay(target){
  const runs=suite(), active=new Set(),results=[];
  let sample,base;
  class SourcesBase extends fixtures.SourcesBase {
    constructor(){super();base=this}
  }
  async function eventually(read,ok){
    for(let i=0;i<300;i++){
      const value=await read();
      if(ok(value))return value;
      for(const client of active)await client.pulse();
      await new Promise(r=>setTimeout(r,2));
    }
    throw Error('Timed out in '+sample.title);
  }
  const until=(v,f)=>eventually(()=>v.value,f);
  const world=async(_ctx,facets,{at})=>{
    let runtime;
    facets[0].facet({serve:(key,handler)=>{if(key===ServerRuntime)runtime=handler.compose()}});
    const core=target==='pi'?await piSources(runtime,at):await vSources(runtime,at,driver,scratch);
    active.add(core);
    let closed=false;
    const {service}=core;
    const observed={...service};
    for(const name of methods)observed[name]=async(args,ctx)=>{
      try{
        const value=await service[name](args,ctx);
        const seen=clean(value??{});
        if(seen.ticket)seen.ticket='preview';
        sample.calls.push({name,result:seen});
        return value;
      }catch(error){
        sample.calls.push({name,rejected:ctx.abortSignal?.aborted?'cancelled':'invalid'});
        throw error;
      }
    };
    const commands=sourceCommands(runtime,observed);
    const root={...context,get:object=>{
      if(object===SourcesObject)return observed;
      assert.equal(object,ControlPlugins);
      return {status:{get value(){return chip(service.available.value)}}};
    }};
    return {host:{root:f=>f(root),registry:name=>{
      assert.equal(name,ServerCommands);return {value:commands};
    }},async close(){
      if(closed)return;
      closed=true;active.delete(core);await core.close();
    }};
  };
  const test=file('test/sources-object.test');
  evaluate(test,{...runs.scope,context,ids:{...ids,plugin:x=>x},...fixtures,SourcesBase,
    FollowedValue,ServerCommands,ServerRuntime,ControlPlugins,SourcesObject,
    mock,mkdtemp,tmpdir,join,rm,withCancel,until,world,eventually,standInConfig:()=>({}),
    controlServer:{},defineFacet:f=>f,machineOwner:async()=>({owner:true}),within:(_,ctx)=>ctx,
    isChordError:e=>e.code==='invalid'});
  try{
    await runs.execute(meta=>{
      sample={...meta,calls:[]};
    },()=>{
      const asked=base.asked;
      // Keep the public identities, targets and handoffs. Test assertions
      // check the entire stage, including object identity on disposal.
      const id=copy=>copy?.copy??null;
      sample.stages=asked.stages;
      sample.submits=asked.submits.map(batch=>batch.map(({staged,...op})=>({...op,copy:id(staged)})));
      sample.discards=asked.discards.map(id);
      sample.checks=asked.checks;
      sample.switches=asked.changes;
      results.push(clean(sample));
    });
  }catch(error){console.error(target,sample?.title);throw error}
  finally{for(const client of active)await client.close()}
  assert.equal(results.length,30);
  console.log(target,results.length,'source callbacks passed');
  return results;
}
try{
  const pi=await replay('pi');
  if(!process.env.HASHISH_SOURCE_DRIVER){
    execFileSync(resolve('.tools/v',process.platform==='win32'?'v.exe':'v'),
      ['-cc','gcc','-cflags','-pipe','-o',driver,'hashish/internal/roomplugins/source_object_test.v'],{stdio:'inherit'});
  }
  const v=await replay('v');
  assert.deepEqual(v,pi);
  save('internal/roomplugins/testdata/pi-source-control.json',{cases:pi});
  console.log('Matched',...['calls','stages','submits','discards','checks','switches'].map(k=>
    pi.flatMap(c=>c[k]).length+' '+k));
}finally{
  await rm(scratch,{recursive:true,force:true});
}
