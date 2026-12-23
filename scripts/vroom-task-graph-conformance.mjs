// Node 24. Pinned TaskGraphView, scheduler decisions, guarded observation,
// immutable updates and watches on a synthetic serialized session.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { registerHooks, stripTypeScriptTypes } from 'node:module';

const [repo,mode]=process.argv.slice(2);
if(!repo || !['--check','--write'].includes(mode)||process.argv.length!==4)
  throw Error('Usage: node scripts/vroom-task-graph-conformance.mjs <pi-repository> --check|--write');
const {revision,projects}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[0-9a-f]{40}$/);
const git=(...args)=>execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'},
});
for(const path of ['packages/chord','packages/durable'])
  assert.equal(git('rev-parse','--verify',revision+':'+path).trim(),projects[path].tree);
const blob=file=>git('cat-file','blob',revision+':packages/'+file+'.ts');
function part(source,from,end='\n}'){
  const a=source.indexOf(from),b=source.indexOf(end,a);
  assert.ok(a>=0 && b>a,from);
  return source.slice(a,b+end.length);
}
const session=blob('durable/src/session/session');
const scheduler=blob('durable/src/harness/scheduler');
const util=blob('durable/src/harness/util');
const sources=new Map();
for(const file of ['durable/src/harness/task-graph','chord/src/watch','chord/src/json',
  ...['index','pending','tracker','diff','apply-immutable-trusted'].map(f=>'chord/src/delta/'+f)])
  sources.set('pin:/'+file+'.ts',blob(file));
sources.set('pin:/chord/src/context/index.ts',
  'export const BACKGROUND_CONTEXT={}, withoutAbortSignal=()=>BACKGROUND_CONTEXT;');
sources.set('pin:/durable/src/session/session.ts',[
  'import { Watch } from "@earendil-works/chord/watch";',
  part(session,'export function contained('),part(session,'export function guardObserver<'),
  part(session,'function toError('),part(session,'export const ENDED:', ';'),
  part(session,'export function closeEnds(', '\n}\n'),part(session,'export function closeEndOf('),
  part(session,'export function observation<'),
].join('\n'));
sources.set('pin:/durable/src/harness/util.ts',part(util,'export async function scanAll<')+
  '\nexport function closedError(){return Error("closed")}');
const method=marker=>part(scheduler,'\n\t'+marker,'\n\t}');
sources.set('pin:/durable/src/harness/scheduler.ts',[
  part(scheduler,'export function blockedSubject('),
  'const ownedKey=id=>id, REGISTRY={}; export class Decisions {',
  '#failedMigrations=new Map(); #snapshotReported=false; #registry={snapshot:()=>this.snapshot()}; #report(){}',
  '#below=new Map(); #live=new Map(); #settled=new Map(); #record(){} #links(){return new Map()}',
  '#liveRecord(id){return this.#live.get(id)}',
  method('blockedReason(record:'),method('#fit(record:'),method('*#walkDown('),
  method('#ownedLive('),method('#waitCycle('),
  `bind(registry) {
    const tasks=new Map(); this.#failedMigrations.clear();
    for(const [kind,d] of Object.entries(registry.definitions||{})){
      const task={definition:{version:d.version,migrate:d.migrate?()=>{}:undefined}};
      tasks.set(kind,task);
      for(const id of d.failed||[])this.#failedMigrations.set(id,{task});
    }
    this.snapshot=()=>{if(registry.unavailable)throw Error("snapshot");return {task:k=>tasks.get(k)}};
  }
  tree(nodes){
    const link=(parent,child)=>{
      if(!this.#below.has(parent))this.#below.set(parent,new Set());
      this.#below.get(parent).add(child);
    };
    for(const node of nodes){
      this.#live.set(node.id,node);
      link(node.owner??String(node.conversationId),node.id);
      for(const c of node.conversations)link(node.id,String(c));
    }
  }
  walk(id,all) {
    if(!all)return this.#ownedLive(id);
    return [...this.#walkDown(id,{crossBackground:true})].map(c=>c.id);
  }
  cycle(id,on){return this.#waitCycle(id,on,{tasks:new Map()})??[]}
}`,
].join('\n'));
const hooks=registerHooks({
  resolve(specifier,{parentURL}) {
    const url=specifier.startsWith('@earendil-works/chord/')?
      'pin:/chord/src/'+specifier.split('/').at(-1)+(specifier.endsWith('watch')?'.ts':'/index.ts'):
      new URL(specifier,parentURL).href;
    assert.ok(sources.has(url),url);
    return {url,shortCircuit:true};
  },
  load(url){return {format:'module',source:stripTypeScriptTypes(sources.get(url)),shortCircuit:true}},
});
const {Decisions}=await import('pin:/durable/src/harness/scheduler.ts');
const {TaskGraphView}=await import('pin:/durable/src/harness/task-graph.ts').finally(()=>hooks.deregister());

function task(id,status='pending',opts={},extra={}) {
  return {id,kind:'work',version:1,conversation_id:1,...opts,state:{status,phase:'run',...extra}};
}
function source(r) {
  const {status,phase,outcome,...rest}=r.state;
  const state=outcome?{status,outcome:{status:outcome,result:'private'}}:
    {status,...rest,checkpoint:{phase,data:'private'}};
  if(state.signals)state.signals=state.signals.map(s=>({...s,value:'private'}));
  return {id:r.id,conversationId:r.conversation_id,kind:r.kind,version:r.version,state,input:'private',
    abortRequested:r.abort_requested??false,background:r.background??false,
    ...(r.owner?{owner:r.owner}:{}),...(r.restart?{abortReason:'restart'}:{})};
}
const conv=(id,owner)=>({id,owner});
const edge=c=>({id:c.id,...(c.owner?{owner:{taskId:c.owner}}:{})});
const nodes=graph=>Object.values(graph.tasks).map(n=>({
  id:n.id,kind:n.kind,conversation_id:n.conversationId,owner:n.owner??0,
  background:n.background,abort_requested:n.abortRequested,state:n.state,
  conversations:n.conversations,blocked:n.blocked??'',
}));
function frame(call) {
  assert.ok(!JSON.stringify(call).includes('private'));
  return {nodes:nodes(call.value),ops:call.ops.map(([op,path,value])=>{
    const [,id,field]=path;
    const action=field==='conversations'?'conversations':field==='blocked'?
      (op==='s'?'block':'unblock'):(op==='s'?'set':'remove');
    const data=action==='set'?{node:nodes({tasks:{[id]:value}})[0]}:
      action==='conversations'?{conversations:value}:action==='block'?{blocked:value}:{};
    return {kind:action,id:Number(id),...data};
  })};
}
function setup(seed,registry){
  const scheduler=new Decisions();
  scheduler.bind(registry);
  const counters={scans:0,reports:0};
  let update,refresh,close;
  const scan=(items,limit,start=0)=>{
    assert.equal(limit,256);
    counters.scans++;
    return {items:items.slice(start,start+limit),next:start+limit<items.length?start+limit:undefined};
  };
  const storage={
    scanTasks:({status},n,at)=>scan(seed.tasks.filter(r=>r.state.status===status).map(source),n,at),
    scanConversations:({ownerTaskId},n,at)=>scan(seed.conversations.filter(c=>c.owner===ownerTaskId).map(edge),n,at),
  };
  const session={readOnLine:async fn=>fn(storage),report(){counters.reports++},
    followCommits(fn){update=fn},subscribeClose(fn){close=fn}};
  const view=new TaskGraphView(session,{blocked:r=>scheduler.blockedReason(r),subscribeBlocked(fn){refresh=fn}});
  return {view,counters,close(failed=false){if(failed)session.failure={error:Error('closed')};close()},
    apply(step){
      if(step.registry){scheduler.bind(step.registry);refresh();return}
      const {memory,tasks=[],conversations=[]}=step.commit;
      update({kind:memory?'memory':'durable',changes:[
        ...conversations.map(c=>({type:'conversation',value:edge(c)})),
        ...tasks.map(r=>({type:'task',value:source(r)})),
      ]},{});
    }};
}
const defined={definitions:{work:{version:1}}};
const child={owner:2};
const wait=(owner,on,policy='allSettled',opts={})=>task(owner,'waiting',opts,{on,policy,phase:'join'});
const finish=(id,outcome='completed')=>task(id,'terminal',{}, {outcome});
const cases=[],walks=[];
async function run(seed,registry,steps,tree=false){
  const f=setup(seed,registry);
  let frames=[];
  const observer=await f.view.observe({advance:call=>frames.push(frame(call)),end(){}},{});
  const initial=nodes(observer.value);
  if(tree){
    const traversal=new Decisions();
    traversal.tree(Object.values(observer.value.tasks));
    for(const id of [2,3,4,5,6,7,8,9]){
      for(const all of [true,false])walks.push({id,all,expected:traversal.walk(id,all)});
      for(const on of [[2],[3],[4],[5],[7],[8],[9],[80],[4,5],[7,8]]){
        walks.push({id,on,expected:traversal.cycle(id,on)});
      }
    }
  }
  const updates=[];
  for(const step of steps){
    f.apply(step);
    await Promise.resolve();
    updates.push({...step,frames});
    frames=[];
  }
  observer.detach();
  assert.equal(f.counters.reports,0);
  cases.push({seed,registry,initial,updates});
}
await run({tasks:[task(9,'pending',{owner:8}),task(4,'pending',{conversation_id:21}),
  task(3,'pending',child),task(2),wait(5,[8]),wait(6,[7],'any',{abort_requested:true}),
  task(7,'running',{owner:3}),task(8,'pending',{conversation_id:21,background:true})],
  conversations:[conv(21,2),conv(20,2)]},defined,[],true);
const commit=(tasks=[],conversations=[])=>({commit:{tasks,conversations}});
await run({tasks:[],conversations:[]},defined,[
  commit([task(2)],[conv(30,2),conv(20,2)]),
  {commit:{memory:true,tasks:[task(99)]}},commit([],[conv(1,0),conv(88,77)]),
  commit([task(2),task(2)]),commit([task(2,'running')]),
  commit([task(3,'pending',child),wait(2,[3])],[conv(45,3),conv(31,2),conv(25,2)]),
  commit([wait(2,[3],'failFast')]),commit([wait(2,[3],'any')]),
  commit([finish(3),task(2,'running',{}, {phase:'resume'})]),
  commit([task(2,'sleeping',{}, {until:0})]),
  commit([task(2,'sleeping',{}, {signals:[{signal:'test',key:'x'}]})]),
  commit([task(2,'sleeping',{}, {until:100.5,signals:[{signal:'test',key:'x'}]})]),
  commit([task(2,'running'),task(2,'running'),task(2,'running',{}, {phase:'finish'})]),
  ...['completed','aborted','faulted','failed','orphaned'].map(outcome=>commit([task(2,'completing',{},{outcome})])),
  commit([finish(2),finish(2)]),commit([task(11),finish(11)]),commit([finish(22)]),
]);
const bind=def=>({registry:{definitions:{work:def}}});
await run({tasks:[task(4,'pending',{abort_requested:true,restart:true}),
  task(3,'pending',{abort_requested:true}),task(2),task(5,'running'),finish(9)],conversations:[]},{},[
  bind({version:1}),bind({version:1}),commit([task(2,'pending',{version:2})]),
  bind({version:3}),bind({version:3,migrate:true}),bind({version:3,migrate:true,failed:[2]}),
  {registry:{unavailable:true}}, {registry:{}},commit([finish(2)]),bind({version:1}),
]);
// Changing a hidden version can leave a visible node unchanged. A later
// registry refresh must still see the latest version.
await run({tasks:[task(2)],conversations:[]},{},[
  commit([task(2,'pending',{version:2})]),bind({version:1}),bind({version:2}),commit([finish(2)]),
]);

const lifecycle=[];
for(const failed of [false,true]){
  const seed={tasks:[task(2)],conversations:[]};
  const f=setup(seed,defined);
  const bad=[],good=[];
  let calls=0;
  const observer=await f.view.observe({
    advance(){throw Error('listener')},
    end(e){bad.push(e.kind);throw Error('end')},
  },{});
  const scans=f.counters.scans;
  const follower=await f.view.observe({advance(){calls++},end(e){good.push(e.kind)}},{});
  const watch=await f.view.watch({});
  const stopped=await f.view.watch({});
  const controller=new AbortController();
  const aborted=await f.view.watch({abortSignal:controller.signal});
  assert.equal(f.counters.scans,scans);
  controller.abort();
  const a=await aborted.closed,s=await stopped.stop();
  f.apply(commit([task(2,'running')]));
  f.apply(commit([finish(2)]));
  f.close(failed);
  const end=await watch.closed;
  observer.detach();follower.detach();
  lifecycle.push({failed,bad,good,calls,aborted:a.kind,stopped:s.kind,watch:end.kind,reports:f.counters.reports});
}
// Build through multiple pages and force a fresh scan after last detach.
const large={tasks:Array.from({length:513},(_,i)=>task(514-i)),
  conversations:Array.from({length:257},(_,i)=>conv(1257-i,2))};
const f=setup(large,defined);
const inert={advance(){},end(){}};
const one=await f.view.observe(inert,{});
const scans=f.counters.scans;
const shape={tasks:Object.keys(one.value.tasks).length,owned:one.value.tasks['2'].conversations};
const two=await f.view.observe(inert,{});
one.detach();two.detach();
assert.equal(f.counters.scans,scans);
const reopened=await f.view.observe(inert,{});
assert.equal(f.counters.scans,2*scans);
reopened.detach();
const cancelled=new AbortController();
cancelled.abort();
await assert.rejects(f.view.observe(inert,{abortSignal:cancelled.signal}));
f.close();
const rows=table=>'[\n    '+table.map(row=>JSON.stringify(row)).join(',\n    ')+'\n  ]';
const content='{\n  "revision": "'+revision+'",\n  "cases": '+rows(cases)+
  ',\n  "walks": '+rows(walks)+',\n  "lifecycle": '+rows(lifecycle)+',\n  "shape": '+JSON.stringify(shape)+'\n}\n';
assert.ok(!content.includes('private'));
const path=new URL('../hashish/internal/durable/testdata/pi-task-graph.json',import.meta.url);
if(mode==='--write')writeFileSync(path,content);
else assert.ok(readFileSync(path,'utf8')===content,'Pinned task graph outputs changed');
const updates=cases.flatMap(item=>item.updates),frames=updates.flatMap(u=>u.frames);
console.log('Durable task graph:',cases.length,'mounts,',updates.length,'updates,',frames.length,
  'frames,',frames.flatMap(v=>v.ops).length,'ops,',walks.length,'traversals,',lifecycle.length,
  'lifecycles,',shape.tasks,'paged tasks,',shape.owned.length,'conversations',mode);
