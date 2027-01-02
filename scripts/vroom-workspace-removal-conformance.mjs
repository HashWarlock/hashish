// Run Pi's six removal tests and both persisted job bodies. Tables,
// time, plugin activation and the access read use an in-memory fixture.
import assert from 'node:assert/strict';
import {evaluate,source,save} from './lib-pinned-roam.mjs';

const tick=()=>new Promise(resolve=>setImmediate(resolve));
const until=async(ref,ok)=>{
  for(let i=0;i<300;i++){if(ok(ref.value))return ref.value;await tick()}
  throw Error('Timed out waiting for a removal');
};
// Let the sweep publish its first child before testing for an empty
// notification queue. Otherwise an uninstall test can reinstall too early.
const eventually=async(read,ok)=>{await tick();return until({get value(){return read()}},ok)};
const obj=x=>x, blank=()=>({});
const plugin={document:(_,x)=>x,job:(name,x)=>({name:'pi.things.'+name,...x}),registry:blank,id:obj};
let trace;
const api=evaluate(['jobs','calls','removal'].map(n=>source('src/things/'+n+'.ts')).join('\n'),{
  obj,opt:obj,int:blank,str:blank,bool:blank,WorkspaceId:{},KindName:{},thingsPlugin:plugin,
  until,untilAborted:ctx=>new Promise(resolve=>ctx.abortSignal.addEventListener('abort',resolve)),
  sleep:async delay=>{trace.delays.push(delay);await tick()},reportError:()=>trace.errors++,
  awaitWithContext:obj,
},'{serveRemoval,RunningCalls,Remove,Gone}');
for(const entry of [api.Remove,api.Gone]){
  assert.equal(entry.version,1);
  assert.equal(entry.persist.resume,'rerun');
}
const extract=(file,first,last)=>{
  const start=file.indexOf(first),end=file.indexOf(last,start+1);
  assert.ok(start>=0 && end>start,first);
  return file.slice(start,end);
};
const tree=source('src/things/tree.ts'), store=source('src/things/store.ts');
const TreeWrites=evaluate(
  extract(tree,'export class TreeWrites','\n\t/**\n\t * Pi, the root')+
  ['cut','clear','removeThing'].map(method=>extract(tree,'\tasync '+method+'(','\n\t}')).join('\n\t}\n')+'\n\t}\n}',{
    NO_PARENT:'',NOT_ARCHIVED:0,invalid:(_,msg)=>Error(msg),query:()=>({where:expr=>expr({workspace:'workspace'})}),
    Places:{},eq:(_,v)=>v,partyKey:obj,sessionOf:obj,itemKey:obj,asWorkspace:obj,
  },'TreeWrites');
const below=extract(store,'below: async (workspace, ctx)','\n\t\t\t// The cleanup of a removal');
const changes=()=>({cut:[],cleared:[],archivedUnder:new Set(),archivedRemoved:new Set(),retired:[],retiring:{things:new Set()}});
const ctx=(incarnation='host')=>{
  const value={attempts:0},control=new AbortController();
  return {incarnation,state:{value,change:async fn=>fn(value)},abortSignal:control.signal,control,
    telemetry:{metrics:{counter:()=>({add:n=>trace.reruns+=n})}}};
};
const jobs=(body,hooks)=>{
  const definitions=new Map(),calls=new api.RunningCalls();
  const handles=api.serveRemoval({job:(definition,handlers)=>{
    definitions.set(definition,handlers);return definition;
  }},{
    ...body,hooks,incarnation:()=>'host',calls:()=>calls,
    workspaceGoneNames:()=>[...hooks.value.keys()].filter(name=>hooks.value.get(name).value.workspaceGone),
    workspaceGoneOf:name=>hooks.value.get(name)?.value.workspaceGone,
    sweptArchived:()=>trace.swept++,
  });
  return {definitions,calls,handles};
};
const LEAF={gone:[],goneFails:0},THINGS={name:'pi.things'},Gives={};
const makeTrace=name=>({name,created:[],cleared:[],gone:[],hooks:[],delays:[],errors:0,swept:0,reruns:0,refused:false});
const world=async(_,plugins=[])=>{
  const spaces=new Map([['pi',{workspace:'pi',parent:'',kind:'pi.things.pi',archivedAt:0}]]);
  const things=new Map(),places=new Map(),hooks={value:new Map()};
  const root={workspaces:spaces,things,places};
  const writes=new TreeWrites(root,{},{},{},{retireWorkspace:blank,deleteEverythingFrom:blank});
  const pending=new Set(),counts=new Map();
  const q={workspaces:{children:{page:async({parent})=>({items:[...spaces.values()].filter(s=>s.parent===parent)})},
    one:{page:async({workspace})=>({items:spaces.has(workspace)?[spaces.get(workspace)]:[]})}}};
  const tx={
    get:async(table,key)=>table.get(key.workspace??key.thing),
    delete:(table,key)=>table.delete(key.workspace??key.thing),
    deleteWhere:()=>{},rows:(table,key)=>[...table.values()].filter(row=>row.workspace===key),
    start:(def,args,{key})=>{
      assert.equal(key,args.workspace);
      counts.set(def.name,(counts.get(def.name)??0)+1);
      const task=tick().then(()=>definitions.get(def).run(args,ctx())).then(()=>{
        counts.set(def.name,counts.get(def.name)-1);
        pending.delete(task);
      });
      pending.add(task);
    },
  };
  const bind=()=>jobs({
    ...evaluate('const part={'+below+'}',{q},'part'),
    clear:async(id,kind)=>{
      const change=changes();
      const archived=await writes.clear(tx,change,id,kind);
      const retired=change.retired.find(r=>r.thing===id);
      assert.ok(retired);
      trace.cleared.push([id,retired.kind]);
      for(const at of change.cleared)handles.goneIn(tx,at);
      return archived;
    },
  },hooks);
  let {definitions,handles}=bind();
  const register=(name,facet)=>{
    const entries=new Map([...hooks.value].filter(([,x])=>x.plugin!==name));
    facet({contribute:(kind,value)=>entries.set(kind.name,{plugin:name,value:{
      workspaceGone:async id=>{trace.hooks.push([name,id]);await value.workspaceGone(id)},
    }})});
    hooks.value=entries;
  };
  hooks.value.set('test.leaf',{value:{workspaceGone:async id=>{
    trace.gone.push(id);
    if(LEAF.goneFails>0){LEAF.goneFails--;throw Error('retry')}
    LEAF.gone.push(id);
  }}});
  for(const p of plugins)register(p.name,p.facet);
  const view={
    workspaces:q.workspaces,createPerson:async()=>'person',setRole:blank,
    makeWorkspace:async({name,workspace:parent,kind})=>{
      const id=name.toLowerCase();
      trace.created.push([id,parent,kind]);
      spaces.set(id,{workspace:id,parent,kind,archivedAt:0,name});return id;
    },
    make:async({workspace,kind})=>{
      things.set('board',{thing:'board',kind});places.set('board',{thing:'board',workspace});return 'board';
    },
    removeWorkspace:async({workspace})=>{
      const change=changes();
      const err=await writes.cut(tx,change,workspace,undefined);
      if(err){trace.refused=true;throw err}
      for(const {workspace:id,kind} of change.cut)handles.removeIn(tx,{workspace:id,kind});
    },
  };
  return {
    host:{get:async(type,{workspace})=>type!==Gives?view:{release:blank,answers:{get value(){
      for(let at=workspace;at!=='pi';at=spaces.get(at).parent)if(!spaces.has(at))return {};
      return Object.fromEntries(things);
    }}},registry:async()=>hooks},
    reload:async(name,_,facet)=>{
      if(name===THINGS.name)({definitions,handles}=bind());
      else register(name,facet);
    },
    rows:name=>[...root[name].values()],runs:name=>counts.get(name)??0,
    close:async()=>{while(pending.size)await Promise.all(pending)},
  };
};
const cases=[],results=[];
let setup,cleanup;
evaluate(source('test/things/removal.test.ts'),{
  assert,world,eventually,until,LEAF,THINGS,TreeWrites,context:{},ids:{plugin:obj,kind:obj},ThingsStore:{},NO_PARENT:'',
  Gives,callerKeyOf:obj,KindHooks:{},Board:{name:'test.board'},TestArea:{name:'test.area'},TestLeaf:{name:'test.leaf'},
  defineFacet:obj,thingServer:(host,kind,value)=>host.contribute(kind,value),
  plugin:ns=>({thing:key=>({name:ns+'.'+key})}),console:{},
  describe:(_,run)=>run(),it:(name,run)=>cases.push({name,run}),beforeEach:fn=>setup=fn,afterEach:fn=>cleanup=fn,
});
assert.equal(cases.length,6);
for(const {name,run} of cases){
  trace=makeTrace(name);
  const original=TreeWrites.prototype.clear;
  await setup();
  await run({mock:{method:(target,key,value)=>{target[key]=value}}});
  await cleanup();
  TreeWrites.prototype.clear=original;
  results.push(trace);
}
assert.deepEqual(results[2].hooks,[['test-later','early']]);
assert.deepEqual(results[3].hooks,[['test-first','team'],['test-second','team']]);

// A partial sweep and an overlapping call. The first hook fails once,
// the second still runs. Successful hooks are repeated with the first.
trace=makeTrace('retry and quiet');
const hooks={value:new Map()},left=['leaf','inner'];
let first=true,overlap=true;
const probe=jobs({
  below:async()=>left[0],
  clear:async(id,kind)=>{
    trace.cleared.push([id,kind??'']);
    if(id==='inner' && first){first=false;throw Error('retry')}
    left.shift();return id==='leaf';
  },
},hooks);
const remove=probe.definitions.get(api.Remove),gone=probe.definitions.get(api.Gone);
const root={workspace:'team',kind:'test.area'};
await remove.run(root,ctx());
let attempt=0;
hooks.value.set('a',{value:{workspaceGone:async id=>{
  trace.hooks.push(['a',id]);
  if(++attempt===1)throw Error('retry');
  if(overlap){overlap=false;await probe.calls.run('thing',id,async()=>{})}
}}});
hooks.value.set('b',{value:{workspaceGone:async id=>trace.hooks.push(['b',id])}});
await gone.run({workspace:'team'},ctx());
assert.equal(probe.calls.size,0);
assert.equal(trace.swept,1);
assert.equal(trace.reruns,1);
const retry=trace;

// Start the original chained jobs. Changing a table wrapper does not
// count as a new hook. A sweep can only pass in a new process.
trace=makeTrace('gates');
const chain=(def,args)=>{
  let next;
  probe.definitions.get(def).finish({kind:'failed',error:{kind:'restart_limit'},args},{
    start:(job,value,{key})=>{assert.equal(def,job);assert.equal(key,args.workspace);next=value},
  });
  assert.equal(next.crashedIn,'host');
  return next;
};
const chained=chain(api.Remove,root),stop=ctx();
const blocked=remove.run(chained,stop);
await tick();
const sweepGate=[trace.cleared.length];
stop.control.abort();
await assert.rejects(blocked);
await remove.run(chained,ctx('next'));
sweepGate.push(trace.cleared.length);
const notification=chain(api.Gone,{workspace:'team'}),run=ctx();
const waiting=gone.run(notification,run);
await tick();
const goneGate=[trace.hooks.length];
hooks.value=new Map([...hooks.value].map(([k,item])=>[k,{...item}]));
await tick();goneGate.push(trace.hooks.length);
hooks.value=new Map([['a',hooks.value.get('a')]]);
await waiting;
goneGate.push(trace.hooks.length);
await gone.run(notification,run);
goneGate.push(trace.hooks.length);
assert.deepEqual(sweepGate,[0,1]);
assert.deepEqual(goneGate,[0,0,1,2]);
save('testing/testdata/pi-workspace-removal.json',{cases:results,retry,sweep_gate:sweepGate,gone_gate:goneGate});
console.log(results.length,'pinned workspace removal callbacks, partial sweep, retry, overlap, gates',sweepGate,goneGate);
