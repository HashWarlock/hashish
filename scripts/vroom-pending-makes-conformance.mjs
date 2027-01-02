// Run the pinned test callbacks and PendingMakesRun over deterministic
// local jobs, virtual clocks and snapshots. No Pi package installation,
// external plugins, real accounts or live policy directories.
import assert from 'node:assert/strict';
import {readFileSync,writeFileSync} from 'node:fs';
import {source,compile,part,revision,mode} from './vroom-people-conformance.mjs';
import {fixtureBindings} from './vroom-make-adapter.mjs';

const file='test/things/pending-makes.test.ts';
const original=source(file);
const suite=part(original,'const testNames =');
const pending=source('src/things/pending-makes.ts');
const jobs=source('src/things/jobs.ts');
const kinds=source('test/things/kinds.ts');
const tick=()=>new Promise(resolve=>setImmediate(resolve));
const json=JSON.stringify;
const selected=original.split('\n').flatMap((s,i)=>s.trimStart().startsWith('it("')?[i+1]:[]);
assert.equal(selected.length,28);
const thingsPlugin={id:x=>'pi.things.'+x};
const context={telemetry:{}};
const {RunningCalls,untilQuiet}=compile(part(source('src/things/calls.ts'),'export class RunningCalls'),{
  thingsPlugin:{...thingsPlugin,registry:()=>({})},awaitWithContext:(wait,ctx)=>ctx.abortSignal?Promise.race([wait,untilAborted(ctx)]):wait,
},'{RunningCalls,untilQuiet}');
const TestRoom={name:'test.room'},TestCrew={name:'test.crew'},Fixture={name:'test.fixture'},Badge={name:'test.badge'};
const TestArea={name:'test.area'},TestStudio={name:'test.studio'};
const {str,obj,opt}=fixtureBindings;
const Seeded={name:'test.seeded',input:obj({text:opt(str())})};
const ThingKinds={},WorkspaceKinds={},ThingsStore={};
const untilAborted=ctx=>new Promise((_,reject)=>{
  const signal=ctx.abortSignal;
  if(signal.aborted)reject(signal.reason);
  else signal.addEventListener('abort',()=>reject(signal.reason),{once:true});
});
const testNames={id:s=>'test.'+s};
for(const type of ['workspace','thing'])testNames[type]=(name,schema)=>({...schema,name:testNames.id(name)});
const code=[
  part(jobs,'export const FIRST_DELAY','/** The kinds'),
  part(pending,'export class PendingMakesRun'),
].join('\n');
const hooks=[
  part(kinds,'export const MADE =','\n};')+'\n};',
  part(kinds,'export const FIXED =','/** A fixed thing'),
  'function spacesFacet(host){',
  part(kinds,'thingServer(host, Seeded, {','thingServer(host, Login,'),
  '}',
  'const FIXED_FACET={name:"fixed",facet(host){',
  part(kinds,'workspaceServer(host, TestRoom, {','\n});\n\n/** The fixed things'),
  '}};',
].join('\n');
const SPACES_PLUGIN='roam-test-spaces';
const thingServer=(host,kind,handler)=>host.things.set(kind.name,{value:kind,handler,owner:host.owner});
const workspaceServer=(host,kind,handler)=>host.spaces.set(kind.name,{value:kind,handler,owner:host.owner});
async function run(line){
  const steps=[],snapshots=new Map(),worlds=[],before=[],after=[],tests=[],patches=[],errors=[];
  let observing=true;
  const record=(op,data={})=>{if(observing)steps.push({op,value:json(data)});};
  const title=original.split('\n')[line-1].trim().slice(4).split('", async')[0];
  assert.ok(title&&original.split('\n')[line-1].includes('it("'+title+'"'));
  async function eventually(read,ok){
    for(let i=0;i<10000;i++){
      if(errors.length)throw errors[0];
      const value=await read();
      if(ok(value))return value;
      await tick();
    }
    throw Error('Unsettled '+line+' '+json(steps.slice(-3)));
  }
  const until=(observable,ok)=>eventually(()=>observable.value,ok);
  let held=false,seq=0,clock=0;
  const timers=[];
  function sleep(ms,ctx){
    if(ctx.abortSignal.aborted)throw ctx.abortSignal.reason;
    record('delay',ms);
    const gate=Promise.withResolvers();
    const due=clock+ms;
    timers.push({due,gate});
    if(!held && line===359)setImmediate(()=>setImmediate(()=>gate.resolve()));
    return Promise.race([gate.promise,untilAborted(ctx)]);
  }
  const t={after:fn=>after.push(fn),mock:{
    method(target,key,change){
      const fn=target[key];
      const calls=[];
      const spy=function(...args){
        calls.push({arguments:args});
        return (change??fn).apply(this,args);
      };
      spy.mock={calls,restore:()=>target[key]=fn};
      patches.push(spy.mock);
      target[key]=spy;
      return spy;
    },
    restoreAll(){while(patches.length)patches.pop().restore();},
    timers:{
      enable(){held=true;},
      tick(ms){clock+=ms;for(const x of timers)if(x.due<=clock)x.gate.resolve();},
      reset(){held=false;},
    },
  }};
  // Isolate the upstream Map deletion spy from the host's own maps.
  class LocalMap extends Map {}
  class TreeWrites {async clear(){}}
  const reporter={error(){}};
  const {PendingMakesRun,FIRST_DELAY}=compile(code,{
    Map:LocalMap,untilAborted,sleep,reportError:(what,e)=>{
      if(what.includes('aborting the made') && e?.message==='pi.things.store: ended')record('report');
      reporter.error(what+' '+String(e));
    },MakingJob:'making',MadeJob:'made',
    MAKING_ABANDONED:thingsPlugin.id('making-abandoned'),
    MADE_TRIES:thingsPlugin.id('made-tries'),MADE_WAITS:thingsPlugin.id('made-waits'),
  },'{PendingMakesRun,FIRST_DELAY}');
  const fixture=compile(hooks,{untilAborted,TestRoom,TestCrew,Fixture,Badge,Seeded,TestStudio,thingServer,workspaceServer},
    '{MADE,FIXED,resetFixed,spacesFacet,FIXED_FACET}');
  const {MADE}=fixture;
  class DatabaseSync {
    constructor(name){this.name=name;}
    exec(text){
      const [,dest]=/^VACUUM INTO '([^']+)'$/.exec(text);
      snapshots.set(dest,snapshots.get(this.name)());
    }
    prepare(sql){
      assert.ok(sql.includes('pi.things.made'));
      return {all:()=>snapshots.get(this.name)().jobs.filter(j=>j.type==='made').map(job=>({content:json(job)}))};
    }
    close(){}
  }
  async function world(_,more=[],options={}){
    const path='world'+worlds.length;
    const existing=snapshots.get(options.at);
    const old=typeof existing==='function'?existing():existing;
    const calls=new RunningCalls();
    const data=old?.data??{dead:[],things:[],workspaces:[{workspace:'pi',kind:'root'}]};
    const registry={things:new Map(),spaces:new Map()};
    const metrics=new Map(),active=new Map(),jobsByType=new Map(),pendingRetires=new Set();
    const messages=[];
    let stopped=false,changes=Promise.withResolvers(),epoch=0;
    const own=worlds.length;
    function attach(name,facet){
      registry.owner=name;
      for(const items of [registry.things,registry.spaces])
        for(const [key,entry] of items)if(entry.owner===name)items.delete(key);
      facet(registry);
      const prior=changes;changes=Promise.withResolvers();prior.resolve();
    }
    attach(SPACES_PLUGIN,fixture.spacesFacet);
    for(const x of more)attach(x.name,x.facet);
    function count(name){metrics.set(name,(metrics.get(name)??0)+1);}
    function snapshot(){
      return structuredClone({data,jobs:[...active.values()].map(r=>({
        type:r.type,args:r.args,state:r.state,crashes:r.crashes,
      }))});
    }
    snapshots.set(path,snapshot);
    const tx={start:(job,args,options)=>job.start(args,context,options)};
    const self={
      tx:fn=>fn(tx),
      derive:([source],f)=>({get value(){return f([source.value]);}}),
      job(type,handler){
        const handle={
          handler,
          running:{get value(){return [...active.values()].filter(r=>r.type===type);}},
          start(args,ctx,{key}){
            ctx.abortSignal?.throwIfAborted();
            launch(type,args,{attempts:0},0,key);
          },
          async abort(id){
            const entry=active.get(id);
            if(entry){
              entry.controller.abort();
              await entry.done.promise;
              if(stopped)throw Error('pi.things.store: ended');
            }
          },
        };
        jobsByType.set(type,handle);
        return handle;
      },
    };
    function launch(type,args,state,crashes,key=args.thing){
      const id=type+'/'+key;
      const controller=new AbortController();
      const done=Promise.withResolvers();
      const job={type,key,id,args,state,crashes,controller,phase:'running',done};
      assert.ok(!active.has(id),id);
      active.set(id,job);
      const ctx={
        incarnation:path,abortSignal:controller.signal,
        telemetry:{metrics:{counter:name=>({add:()=>count(name)})}},
        state:{value:state,change:async update=>{
          update(state);
          if(state.error)record('failure',{attempts:state.attempts,error:state.error});
        }},
      };
      setImmediate(async()=>{
        try {
          const {handler}=jobsByType.get(type);
          if(!stopped&&!controller.signal.aborted)await handler.run(args,ctx);
        } catch(e){
          if(!controller.signal.aborted)errors.push(e);
        } finally {
          if(!stopped && active.get(id)===job)active.delete(id);
          done.resolve();
        }
      });
    }
    const exists=id=>data.things.some(x=>x.thing===id)||data.workspaces.some(x=>x.workspace===id);
    function retire(row){
      const hook=(registry.things.get(row.kind)??registry.spaces.get(row.kind))?.handler.deleted;
      if(!hook)return;
      pendingRetires.add(row.thing);
      untilQuiet(calls,row.thing,()=>{
        record('deleted',row.thing);
        return hook(row.thing);
      },context).finally(()=>pendingRetires.delete(row.thing));
    }
    const impl=new PendingMakesRun(self,{
      count,incarnation:()=>path,exists:async(_,id)=>exists(id),live:id=>exists(id)&&!data.dead.includes(id),
      calls:()=>({run:async(_,__,made,args,ctx)=>{
        if(own===worlds.length-1)record('deliver',args);
        await calls.run(args.thing,args.workspace,made,args,ctx);
      }}),
      changed:(_,ctx)=>Promise.race([changes.promise,untilAborted(ctx)]),
      retireIn:(_,row)=>retire(row),retire,
      madeNow:args=>{
        const item=args.made.of==='thing';
        const entry=(item?registry.things:registry.spaces).get(args.kind);
        if(!entry)return {kind:'gone'};
        if(item&&entry.value.input?.(args.made.input))return {kind:'unfit',reason:'incompatible input'};
        return {kind:'ready',made:entry.handler.made};
      },
    });
    async function restore(list){
      for(const row of list){
        const handler=jobsByType.get(row.type).handler;
        if(row.type==='making')await handler.finish({kind:'abandoned',args:row.args},tx);
        else if(row.crashes>=4){
          messages.push({kind:'job_interrupted'});
          handler.finish({kind:'failed',error:{kind:'restart_limit'},args:row.args},tx);
        }else launch(row.type,row.args,row.state,row.crashes+1);
      }
    }
    if(old){
      record('restart');
      await restore(old.jobs);
    }

    async function create(a,workspace){
      const thing='id'+(++seq);
      const {kind,input,by}=a;
      const make={thing,kind,workspace:a.workspace};
      record(workspace?'workspace':'make',{thing,...a});
      if(data.workspaces.some(p=>p.workspace===a.workspace && p.kind==='test.leaf')){
        record('refused');
        throw Error('holds no workspaces');
      }
      const hook=(workspace?registry.spaces:registry.things).get(kind)?.handler;
      const start=epoch;
      if(hook?.making&&!workspace){
        try{await impl.begin({...make,makes:'thing'},context);}
        catch(e){record('refused');throw e;}
        await hook.making({thing,input});
        if(start!==epoch||stopped){record('refused');throw Error('stopped');}
      }
      if(workspace && hook?.making && kind===TestRoom.name){
        await impl.begin({...make,makes:'workspace'},context);
        const parts=await hook.making({workspace:thing,input});
        for(const part of parts.things){
          const child='id'+(++seq);
          const args={thing:child,workspace:thing,kind:part.kind.name};
          record('part',{...args,name:part.name,input:part.input,fixed:part.fixed});
          await impl.begin({...args,makes:'thing'},context);
          await registry.things.get(args.kind).handler.making({thing:child,input:part.input});
          data.things.push(args);
          impl.settled(child);
        }
        impl.settled(thing);
      }
      if(workspace)data.workspaces.push({workspace:thing,kind,parent:a.workspace});
      else data.things.push(make);
      if(hook?.made)impl.commit(tx,make,workspace?{of:'workspace'}:{of:'thing',input},by);
      if(hook?.making&&!workspace)impl.settled(thing);
      return thing;
    }
    const store={
      workspaces:{children:{page:()=>({items:[{workspace:'pi'}]})}},
      madePending:impl.madePending(self),
      make:a=>create(a,false),makeWorkspace:a=>create(a,true),
      remove:async a=>{
        record('remove',a);
        const prior=data.things.find(t=>t.thing===a.thing);
        data.things=data.things.filter(t=>t.thing!==a.thing);
        if(prior?.kind==='test.slow')retire(prior);
        impl.removed(new Set([a.thing]),context);
      },
      async move(a){
        record('move',a);
        data.things.find(t=>t.thing===a.thing).workspace=a.workspace;
      },
      async removeWorkspace(a){
        record('removeWorkspace',a);
        const cut=new Set([a.workspace]);
        for(const entry of data.workspaces)if(cut.has(entry.parent))cut.add(entry.workspace);
        const items=new Set(data.things.filter(x=>cut.has(x.workspace)).map(x=>x.thing));
        data.dead.push(...cut);
        await impl.cut(id=>cut.has(id),context);
        try{await new TreeWrites().clear();}
        catch{record('deferred');return;}
        data.workspaces=data.workspaces.filter(x=>!cut.has(x.workspace));
        data.things=data.things.filter(x=>!items.has(x.thing));
        impl.removed(new Set([...items,...cut]),context);
        for(const {handler} of registry.things.values())if(handler.workspaceGone){
          record('gone',a.workspace);
          await handler.workspaceGone(a.workspace);
        }
      },
      async setArchived(a){
        record('archive',a);
        const cut=new Set([a.workspace]);
        for(const entry of data.workspaces)if(cut.has(entry.parent))cut.add(entry.workspace);
        if(impl.makingIn(cut,new Set()))throw Error('still being made');
      },
    };
    async function stop(){
      if(stopped)return;
      stopped=true;
      for(const entry of active.values())entry.controller.abort();
    }
    const w={
      path,stop,close:stop,errors:messages,
      count:name=>metrics.get(name)??0,
      rows:key=>data[key],runs:name=>name==='pi.things.retire'?pendingRetires.size:
        [...active.values()].filter(entry=>'pi.things.'+entry.type===name).length,
      host:{get:async()=>store,registry:async kind=>({get value(){
        return kind===ThingKinds?registry.things:registry.spaces;
      }})},
      async reload(name,_,facet){
        record('reload',{name});
        if(name==='pi.things'){
          epoch++;
          const prior=snapshot();
          for(const entry of active.values())entry.controller.abort();
          active.clear();
          await restore(prior.jobs);
        }else attach(name,facet??fixture.spacesFacet);
      },
    };
    worlds.push(w);
    return w;
  }
  compile(suite,{
    ...fixture,Fixture,TestRoom,PendingMakesRun,FIRST_DELAY,Map:LocalMap,DatabaseSync,TreeWrites,console:reporter,
    thingServer,workspaceServer,Seeded,TestArea,TestStudio,ThingKinds,WorkspaceKinds,ThingsStore,SPACES_PLUGIN,
    obj,str,assert,context,thingsPlugin,untilAborted,until,eventually,world,NO_PARENT:'',
    plugin:()=>testNames,defineFacet:x=>x,ids:{kind:x=>x,plugin:x=>x},within:()=>context,
    dirname:x=>x,tmpdir:()=>'',join:(...args)=>args.join('/'),mkdtemp:()=>String(snapshots.size),rm:()=>{},
    describe:(_,fn)=>fn(),beforeEach:fn=>before.push(fn),afterEach:fn=>after.push(fn),
    it:(name,fn)=>tests.push({name,fn}),
  },'null');
  assert.equal(tests.length,28);
  const selectedTest=tests.find(t=>t.name===title);
  assert.ok(selectedTest,title);
  try{
    for(const f of before)await f();
    await selectedTest.fn(t);
    // Wait for resumed deliveries even if a pre-crash copy finished too.
    if(line===208)await eventually(()=>worlds.at(-1).runs('pi.things.made'),n=>n===0);
    if(errors.length)throw errors[0];
  }catch(e){
    console.error('Pending callback',line,steps.slice(-3));
    throw e;
  }finally{
    observing=false;
    for(const f of after)await f();
    for(const w of worlds)await w.stop();
    t.mock.restoreAll();
    await tick();
  }
  return {file,title,line,steps};
}

const cases=[];
for(const line of selected){
  const trace=await run(line);
  assert.ok(trace.steps.length);
  cases.push(trace);
}
const target=new URL('../hashish/testing/testdata/pending_makes.json',import.meta.url);
const output=JSON.stringify({revision,cases},null,2)+'\n';
if(mode==='--write')writeFileSync(target,output);
else assert.ok(readFileSync(target,'utf8')===output,'Pending make trace changed');
const steps=cases.flatMap(c=>c.steps);
console.log('Pending makes',cases.length,'callbacks',steps.length,'observations',
  steps.filter(s=>s.op==='restart').length,'restarts',steps.filter(s=>s.op==='deliver').length,'deliveries');
