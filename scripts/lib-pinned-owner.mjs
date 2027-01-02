// Pi's plugins-object fixture supplies all base values and the actual
// assertions. Only the surrounding world, credentials and transport are local.
import assert from 'node:assert/strict';
import {mkdir,mkdtemp,realpath,rm,writeFile} from 'node:fs/promises';
import {join,relative,sep} from 'node:path';
import {evaluate} from './lib-pinned-roam.mjs';
import {isChordError,ids} from './lib-pinned-failures.mjs';
import {file,fixtures,ControlPlugins,ServerRuntime,context,FollowedValue} from './lib-pinned-source-control.mjs';
import {account,cases,connect,pause,until} from './lib-pinned-panel.mjs';

const TOPICS_PAGE=Number(file('contract').match(/export const TOPICS_PAGE = (\d+)/)[1]);
assert.equal(TOPICS_PAGE,500);

async function liveBase(runtime,dir){
  const input=runtime.plugins;
  const keys=['discovery','marks','failures','projection','owed','applied','pageErrors','lastApply','policy'];
  const held=new Map(),values={};
  let prior,revision=0,changed=true;
  // Discovery also feeds the independently active source controller.
  const feed=await input.discovery({advance:()=>{},end:()=>{}},context);
  async function interests(counts){
    for(const key of keys){
      const handles=held.get(key)??[];
      const n=counts[key]??0;
      while(handles.length>n)handles.pop().detach();
      while(handles.length<n){
        const observed=await input[key]({advance(call){
          assert.equal(call.kind,'value');
          values[key]=call.value;changed=true;
        },end:()=>{}},context);
        values[key]=observed.value;
        handles.push(observed);changed=true;
      }
      held.set(key,handles);
    }
  }
  async function snapshot(){
    const data={supervised:runtime.supervised};
    for(const key of keys){
      if(held.get(key)?.length)data[key]=values[key];
      else{
        const current=await input[key]({advance:()=>{},end:()=>{}},context);
        data[key]=current.value;
        current.detach();
      }
    }
    const rows=input.rows();
    data.discovery={...data.discovery,plugins:data.discovery.plugins.map(row=>{
      const location=rows.location(row.plugin,row.root);
      const path=relative(dir,location.dir).split(sep).join('/');
      assert.ok(path && !path.startsWith('..'));
      return {...row,dir:path,location:path,neededBy:row.manifest?rows.neededBy(row.manifest.name):[]};
    })};
    const now=JSON.stringify(data);
    if(now!==prior){revision++;prior=now}
    changed=false;
    return {revision,...data};
  }
  return {interests,async detach(){
    await interests({});
    feed.detach();
  },async request(op,args){
    switch(op){
      case 'snapshot':return snapshot();
      case 'recordBases':input.recordBases();return {};
      case 'apply':{
        assert.equal(changed,false);
        assert.equal(args.revision,revision);
        return {seq:(await runtime.apply(context)).record.seq};
      }
      case 'startCheck':return runtime.startCheck(context);
      case 'restart':runtime.restart();return {};
      default:throw Error(op);
    }
  }};
}

export async function ownerCases(exe,root){
  const tests=cases(),results=[];
  let step;
  function trace(kind,item){step[kind].push(item)}
  async function world(_,facets){
    let runtime;
    facets.find(f=>f.name==='pi.server').facet({serve(key,service){
      assert.equal(key,ServerRuntime);
      runtime=service.compose();
    }});
    const base=await liveBase(runtime,root);
    const panel=await connect(exe,root,base,trace);
    const host={async root(run,ctx,{principal}){
      const refs=[];
      try{
        return await run({async get(key){
          const ref=await panel.get(key,principal,ctx);
          refs.push(ref);
          return ref;
        }});
      }finally{
        if(base.deferred)await base.deferred;
        for(const ref of refs)await ref.release();
      }
    }};
    return {host,close:panel.close};
  }
  evaluate(file('test/plugins-object.test'),{...tests.scope,assert,context,ControlPlugins,ServerRuntime,
    ids:{...ids,plugin:x=>x},FollowedValue,defineFacet:f=>f,controlServer:{},standInConfig:()=>({}),
    SourcesBase:fixtures.SourcesBase,TOPICS_PAGE,isChordError,until,within:x=>x,world,
    async eventually(read,check){
      for(let i=0;i<30;i++){if(check(read()))return;await pause()}
      assert.ok(check(read()));
    },machineOwner:async()=>account,person:async()=>({kind:'person',person:'other'}),
    mkdir,mkdtemp,realpath,rm,writeFile,tmpdir:()=>root,join});
  await tests.execute(10,meta=>{step={...meta,operations:[],effects:[],windows:[],statuses:[],denials:[]}},()=>results.push(step));
  assert.deepEqual(results[0].denials,['forbidden','forbidden','forbidden']);
  assert.deepEqual(results[2].windows,[200,201,201]);
  assert.equal(results.flatMap(x=>x.effects).filter(x=>x==='restart').length,1);
  console.log('Passed 10 owner callbacks with',TOPICS_PAGE+1,'real topics');
  return results;
}
