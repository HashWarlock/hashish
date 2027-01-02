// The declaration, role rules, server transactions and test bodies are
// pinned. The remote contract, identity service and serial table are local.
import assert from 'node:assert/strict';
import {readFileSync,writeFileSync} from 'node:fs';

export function pinnedToolKind({source,part,run,Kind,roles}){
  const kind=source('src/things/kind.ts'), face=source('src/things/interface.ts');
  const noop=()=>{};
  const defineThing=run(part(kind,'export function defineThing<','/** A first version')+
    part(kind,'function forOf(','/** Each tick of')+part(kind,'export function makeOf(','/**')+
    part(face,'export function hereOf(','/**\n * What an interface')+
    part(source('src/things/declaration.ts'),'export function chordTicks(','/**')+
    part(source('src/things/rungs.ts'),'export function reachOf('),{
      RUNGS:roles,admin:'admin',NO_CHANGES:new Set(),str:noop,THING_PARAMS:{},ThingAdmission:{},
      checkImplements:(_name,data)=>assert.deepEqual(data.ticks,{}),
      kindOf:(contract,info)=>({contract,info})
    },'defineThing');
  const declaration={...Kind,implements:{data:{state:{},ticks:{},roles:[]}}};
  const model=defineThing(Kind.name,declaration,(_name,record)=>record);
  const memberNames=contract=>Object.fromEntries(['state','methods','events'].map(
    k=>[k,Object.keys(contract[k]??{})]));
  const ticksOf=contract=>Object.entries(contract.ticks).map(([name,row])=>({name,...row}));
  return {model,memberNames,ticksOf};
}

export async function compareModelContract({revision,mode,source,part,run,Kind,roles,store,facet,self,ctx,row}){
  const {model,memberNames,ticksOf}=pinnedToolKind({source,part,run,Kind,roles});
  const id=x=>x,noop=()=>{};
  const tests=[];
  const globals={assert,describe:(_,run)=>run(),it:(title,body)=>tests.push({title,body}),
    memberNames,ticksOf,ModelToolsKind:model};
  run(part(source('plugins/model-tools/test/contract.test.ts'),'describe('),globals,'null');
  assert.equal(tests.length,3);
  for(const t of tests)await t.body();
  const {info,contract}=model;
  const spec={name:Kind.name,version:contract.version,override:info.override,...memberNames(contract),
    seed:info.seed.name,off:info.seed.input.disabled,create:info.make.atLeast,
    ticks:ticksOf(contract).map(({name,gives})=>({
      name,gives,audience:info.for[name],people:info.atLeast[name].people.rung,
      agents:info.atLeast[name].agents.rung
    })).sort((a,b)=>a.name.localeCompare(b.name))};

  let before,after,trace;
  const cases=[];
  const transact=self.tx;
  let tail=Promise.resolve();
  self.tx=(...args)=>{
    const commit=tail.then(()=>transact(...args));
    tail=commit.catch(noop);
    return commit;
  };
  const state=()=>row()===undefined?undefined:store.disabled(row());
  const capture=(action,args={})=>trace.push({action,...args,present:!!row(),disabled:state()??[]});
  const server={disabled:{ofModelTools:{page:async()=>{
    capture('read');return {items:row()?[state()]:[]};
  }}},remove:async({modelTools})=>{
    await store.remove({modelTools},ctx);capture('remove');
  }};
  const actors=new Map();
  const world=()=>({
    host:{get:async()=>server},pi:'pi',workspace:id,close:async()=>{},
    person:async name=>{
      const entry={person:name,role:'editor'};actors.set(name,entry);return entry;
    },
    role:async(_a,_b,subject,role)=>{actors.get(subject.person).role=role;},
    thingIn:async(_s,_n,input)=>{
      await facet.making({thing:'here',input},ctx);
      capture('make',{input:input.disabled});return 'here';
    },
    holding:async(person,_s,_t,fn)=>fn({role:person.role},ctx)
  });
  const withTicks=(ref,tick)=>{
    const allowed=roles.indexOf(ref.role)>=roles.indexOf(info.atLeast[tick].people.rung);
    if(!allowed){capture('hidden',{role:ref.role,tick});return;}
    if(tick==='read'){
      capture('view',{role:ref.role,tick});
      return {disabled:{value:state()}};
    }
    return {switchTool:async({tool,on})=>{
      if(!Kind.state.disabled.includes(tool)){
        capture('invalid',{tool,on,role:ref.role});throw Error('invalid');
      }
      const result=await store.switchTool({modelTools:'here',tool,on},ctx);
      capture('switch',{tool,on,role:ref.role});return result;
    }};
  };
  run(part(source('plugins/model-tools/test/server.test.ts'),'async function stored('),{
    ...globals,world,withTicks,ModelToolsStore:{},context:ctx,ids:{session:id},
    refused:async(p,reason)=>assert.rejects(p,e=>e.message===reason),
    beforeEach:fn=>{before=fn;},afterEach:fn=>{after=fn;}
  },'null');
  assert.equal(tests.length,7);
  for(const t of tests.slice(3)){
    await store.remove({modelTools:'here'},ctx);
    trace=[];actors.clear();
    await before();try{await t.body();}finally{await after();}
    cases.push({title:t.title,steps:trace});
  }
  const target=new URL('../hashish/internal/roomplugins/testdata/pi-model-contract.json',import.meta.url);
  const data=JSON.stringify({revision,tests:tests.slice(0,3).map(t=>t.title),spec,cases},null,2)+'\n';
  if(mode==='--write')writeFileSync(target,data);
  else assert.equal(readFileSync(target,'utf8'),data,'Pi model tools declaration or server changed');
  console.log('Pi model tools',tests.length,'contract and server tests,',cases.flatMap(t=>t.steps).length,'steps');
}
