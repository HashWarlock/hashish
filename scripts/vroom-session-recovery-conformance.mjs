// Execute the pinned store's report, apply, insert and remove functions,
// sweepGone and serveStartPass. The table, registry and host below are
// in-memory stand-ins. Replay only the work columns in V. Conversation
// bodies and user choices are outside this comparison.
import assert from 'node:assert/strict';
import {mock} from 'node:test';
import {readFileSync,writeFileSync} from 'node:fs';
import {revision,source,evaluate,save} from './lib-pinned-roam.mjs';

const read=name=>source('plugins/sessions/'+name+'.ts');
function part(text,begin,end){
  const i=text.indexOf(begin),j=text.indexOf(end,i+begin.length);
  assert.ok(i>=0 && j>i,begin);
  return text.slice(i,j);
}
const id=x=>x,ids={epochMs:id,session:id,conversation:id,thing:id},context={},ROOT_CONVERSATION='root';
const testRunner=evaluate(part(source('test/sessions-server.ts'),'export function testRunner(','\n/**'),{},'testRunner');
const code=read('store'), tests=read('test/store.test');
const fence=evaluate(part(code,'export function fence(','\n/**'),{},'fence');
const methods=[
  part(code,'insert: ({ agentThing, session','remember: ({'),
  part(code,'remove: async ({ agentThing','setModel: ({'),
  part(code,'report: ({ session, incarnation','agentChoices: self.queries'),
].join('\n');
const api=part(code,'async function apply(','\n\t\t/**')+part(code,'function later(','\n/**')+
  part(code,'const APPLIED =','class StaleReport extends Error {}')+'class StaleReport extends Error {}\n';
const bySession=(rows,session)=>[...rows.values()].filter(r=>r.session===session);
const events=[], cases=[], retired=[], windows=[], sweeps=[], matrix=[], handoffs=[];
const fields=r=>r ? [r.incarnation,r.seq,r.run.kind,r.busy,r.active,r.wakeAt,r.lastMessageAt,r.answeredAt,r.pending]:[];
const reportFields=r=>({whole:r.kind==='whole',seq:r.seq,run:r.run?.kind??'',busy:r.busy??-1,
  active:r.active===undefined?-1:Number(r.active),wake:r.wakeAt===undefined?-1:r.wakeAt??0,
  message:r.lastMessageAt??0,answer:r.answeredAt??0});
// Pi's sweep tests spy on console.error during the failed and mixed
// listings. Outside those blocks the two successful deletions are expected.
const reportError=(line,...args)=>{
  // The route callback throws this exact sentinel after recording the attempt.
  if(composing && args[0]?.message==='test: recorded')return;
  if(!console.error.mock && line.includes("deleted the workers' data"))return;
  console.error(line,...args);
};
const sweepGone=evaluate(read('sweep'),{reportError},'sweepGone');
const AgentStore={}, Things={}, ServerRuntime={}, WorkerRunners={}, WorkerRunnerWraps={}, SessionStart={};
const serve=evaluate(read('start-pass'),{contribute:(host,key,fn)=>fn(host),sessionsPlugin:{id},AgentStore,Things,
  ServerRuntime,WorkerRunners,WorkerRunnerWraps,SessionStart,sweepGone,sessionOf:id,reportError,
  withCancel:ctx=>{
    const stop=new AbortController();
    return {context:{...ctx,abortSignal:stop.signal},cancel:reason=>stop.abort(reason)};
  },pages:async function*(query){yield query();}},'serveStartPass');

// The real resolver composes registry entries and retries a refused start
// only after withdrawal. Stub the test host's object holds and registry reads.
const base=source('src/server.ts');
const {startWorker,usedRunner}=evaluate(part(base,'export async function startWorker(','/** Runs every closer'),
  {WorkerRunners,WorkerRunnerWraps,withoutAbortSignal:id,awaitWithContext:id},'{startWorker,usedRunner}');
const compositions=[];
let s, title, composing=false;
function server(){
  let rows=new Map(),checks=[],reads=[],runner=testRunner(),retry,pass;
  const steps=[],observed=[];
  const inspect=async ctx=>{
    const selected=await resolved.now(ctx);
    if(!selected)return;
    return {...selected,stored:async ctx=>{
      const list=await selected.stored(ctx);
      observed.push('list:'+list.join(','));
      return list;
    },remove:async(id,ctx)=>{
      await selected.remove(id,ctx);
      observed.push('remove:'+id);
    }};
  };
  const archived=new Set(), current=new Map(), starts=[], changes=[], active=new Set();
  const agents={get:async({agentThing})=>rows.get(agentThing)}, conversations={}, settings={};
  let turn=Promise.resolve();
  const self={tx:write=>{
    const answer=turn.then(()=>transaction(write));
    turn=answer.catch(()=>{});
    return answer;
  }};
  async function transaction(write){
    const next=new Map(rows);
    checks=[];
    const answer=await write({
      get:(table,key)=>table.get(key),page:(table,session)=>({items:bySession(next,session)}),
      put:(table,r)=>{if(table===agents)next.set(r.agentThing,r);},
      update:(table,{agentThing},delta)=>{if(table===agents)next.set(agentThing,{...next.get(agentThing),...delta});},
      delete:(table,{agentThing})=>{if(table===agents)next.delete(agentThing);},
      check:check=>checks.push(check),deleteWhere(){},rows:()=>[],
    });
    for(const check of checks)check();
    rows=next;
    return answer;
  }
  const runtime={value:{runner:composing?inspect:async()=>runner,currentWorker:key=>{
    const value=current.get(key)??'';
    reads.push(value);
    return value;
  },host:{root:async fn=>fn({get:async(type,{session})=>{
    assert.equal(type,SessionStart);
    if(composing)observed.push('start:'+session);
    starts.push(session);
    active.add(session);
    max=Math.max(max,active.size);
    if(held)await held;
    active.delete(session);
  }})}}};
  const raw=evaluate(api+'\nconst methods={'+methods+'};',{fence,agents,settings,conversations,runtime,
    self,sessionRemoved:{value:steps},epochNow:()=>1,machineOf:id,providerOf:id,
    ROOT_MAIN:ROOT_CONVERSATION,NO_TIME:0,ofSession:id,Conversations:{},query:()=>({where:id}),eq:id},'methods');
  let held,max=0;
  const pending=()=>[...rows.values()].filter(r=>r.pending);
  const store={...raw,agents:{pending:Object.assign(pending,{page:()=>({items:pending()})}),
    one:{page:({agentThing})=>({items:[rows.get(agentThing)].filter(Boolean)})},
    ofSession:{page:({session})=>({items:bySession(rows,session)})}},
    report:async(args,ctx)=>{
      reads=[];
      const reply=await raw.report(args,ctx);
      const after=bySession(rows,args.session)[0];
      const step={...reportFields(args.report),worker:args.incarnation,current:reads,
        reply:reply.kind,behind:reply.seq??0,state:fields(after)};
      events.push(step);
      changes.push({session:args.session,...reportFields(args.report)});
      return reply;
    }};
  const things={archivedOf:({workspaces})=>workspaces.map(workspace=>({workspace,archived:archived.has(workspace)})),
    setArchived:({workspace})=>archived.add(workspace),removeWorkspace:async({workspace})=>{
      const remove=async()=>{
        const found=bySession(rows,workspace)[0];
        if(!found)return;
        try{await raw.remove({agentThing:found.agentThing},context);retry=undefined;}
        catch{retry=remove;}
        if(!composing)retired.push({title,kept:runner.kept.has(workspace),row:rows.has(found.agentThing),attempts:runner.attempts.length});
      };
      await remove();
    }};
  const reg={value:runner},wraps={value:[]},operations=[];
  const registry=key=>key===ServerRuntime?runtime:key===WorkerRunners?reg:wraps;
  const host={incarnation:'w1',registry,root:(fn,ctx,{principal})=>{
    assert.equal(principal.kind,'worker');
    return fn({get:async(key,{session})=>{
      assert.equal(key,bind.OwnAgent);
      assert.equal(principal.session,session);
      return {report:report=>store.report({session,incarnation:host.incarnation,report},ctx)};
    }});
  }};
  const resolved=usedRunner(host,context);
  const install=facet=>{
    const list=[];
    facet({contribute(key,wrap){assert.equal(key,WorkerRunnerWraps);list.push(wrap);}});
    wraps.value=list;
  };
  let changed;
  serve({get:key=>key===Things?things:store,registry:key=>key===ServerRuntime?runtime:key===WorkerRunners?reg:wraps,
    writable:value=>({value,set(n){this.value=n;}}),
    on:(signal,fn)=>{if(signal===reg)changed=fn;else if(signal!==wraps)pass=fn;}});
  // Use Pi's baseWith and runner change handler. Supply the registry
  // and an explicit retry turn in place of the reactive scheduler.
  const reload=async(_plugin,_ctx,facet)=>{
    if(!facet){rows=structuredClone(rows);events.push({reload:true});return;}
    if(_plugin==='test.wrap'){
      install(facet);
      changed();
      s.pass=pass({value:1},context);
      return;
    }
    facet({serve(key,entry){
      const registry=key===ServerRuntime?runtime:key===WorkerRunners?reg:wraps;
      registry.value=entry.compose();
    }});
    if(composing && reg.value){
      const selected=reg.value;
      const stage=observed.length===0?'old':'next';
      reg.value={...selected,stored:ctx=>{
        observed.push(stage+':sweep');
        return selected.stored(ctx);
      },start:(address,ctx)=>{
        observed.push(stage+':route');
        return selected.start(address,ctx);
      }};
    }
    const resolve=runtime.value.runner,hold=runtime.value.host.root;
    runtime.value.runner=async ctx=>{
      const selected=await resolve(ctx);
      if(!selected){operations.push('absent');return;}
      return {...selected,stored:ctx=>{
        operations.push('sweep');
        return selected.stored(ctx);
      }};
    };
    runtime.value.host={root:(fn,ctx)=>{operations.push('start');return hold(fn,ctx);}};
    changed();
    const attempt=()=>{
      retry=undefined;
      s.pass=pass({value:1},context).catch(error=>{
        if(error.message!=='test: the runner is unavailable')throw error;
        operations.push('retry');
        retry=attempt;
      });
    };
    attempt();
  };
  return {store,current,steps,starts,operations,changes,observed,install,
    n:{things,pi:'pi',host,world:{reload}},
    runners:[runner],close(){},removed:()=>runner.removed,agentOf:id,
    session:async name=>{
      const session=name.toLowerCase();
      await raw.insert({agentThing:session,session,model:null,location:null,standIn:''},context);
      return session;
    },
    newRunner:async()=>{
      const listed=[...runner.kept];
      runner=testRunner(listed);
      reg.value=runner;
      s.pass=pass({value:1},context).then(()=>{
      if(!composing)windows.push({title,reports:changes,archived:[...archived],listed,
        started:[...starts].sort(),removed:[...runner.removed],peak:max});
      });
    },
    holdStarts:()=>{const pair=Promise.withResolvers();held=pair.promise;return pair.resolve;},
    mostAtOnce:()=>max,retry:async()=>retry?.(),
  };
}

const entries=[];
const eventually=async(read,accept)=>{
  for(let i=0;i<16;i++){
    if(accept(await read()))return;
    await s.retry();
    await new Promise(resolve=>setImmediate(resolve));
  }
  assert.fail('pinned condition did not settle: '+title);
};
const noop=()=>{};
const bind={context,ids,assert,mock,ROOT_CONVERSATION,AgentKind:{},eventually,testRunner,sweepGone,
  s:new Proxy({},{get:(_,key)=>s[key]}),describe:(_,run)=>run(),it:(name,run)=>entries.push({name,run}),
  beforeEach:noop,afterEach:noop,settled:()=>s.pass,Date:{now:()=>100000},OwnAgent:{},
  asWorker:async(host,session,fn)=>fn({get:async()=>({report:report=>
    host.store.report({session,incarnation:'w1',report},context)})}),
  sessionsServer:async(ctx,plugins)=>{
    for(const p of plugins??[]){
      if(composing)s.install(p.facet);
      else p.facet(null,{contribute:(key,run)=>s.steps.push(run)});
    }
    return s;
  },SessionRemoved:{},defineFacet:id,
  fence:(row,worker,report,current)=>{
    const result=fence(row,worker,report,current);
    matrix.push({same:row.incarnation===worker,previous:row.seq,seq:report.seq,whole:report.kind==='whole',current,result});
    return result;
  }};
const section=(text,start,end)=>part(text,start,end);
const callback=(text,name)=>section(text,'it("'+name,'\n\t});')+'\n});';
const selected=new Map();
const suiteNames={store:'store',removal:'session-removed',sweep:'sweep',start:'start-pass',handoff:'start-pass',composition:'start-pass'};
const runAll=async(kind)=>{
  assert.equal(entries.length,({store:11,removal:1,sweep:2,start:5,handoff:1,composition:1})[kind]);
  for(const entry of entries.splice(0)){
    s=server();
    title=entry.name;
    events.length=0;
    try{
      await entry.run({mock});
      await s.pass;
      const key=suiteNames[kind]+'\0'+title;
      assert.ok(!selected.has(key),'duplicate callback '+key);
      selected.set(key,kind);
      if(composing)compositions.push({title,reports:s.changes,operations:s.observed});
      if(kind==='handoff')handoffs.push({title,reports:s.changes,operations:s.operations});
      if(kind==='store' && events.length>0)cases.push({title,events:events.slice()});
    }finally{mock.restoreAll();}
  }
};
evaluate([
  section(tests,'const IDLE:',"describe(\"A's row"),
  section(tests,'describe("removing A"','\tit("removes the worker\'s data first')+'});',
  section(tests,'describe("the fence"','describe("applying a report"'),
  callback(tests,"keeps the worker's count"),
  callback(tests,'keeps the next wake'),callback(tests,'is pending while Durable'),
].join('\n'),bind);
await runAll('store');
evaluate(read('test/session-removed.test'),bind);
await runAll('removal');

const sweep=read('test/sweep.test');
const recorded=async(r,store,ctx)=>{
  const listed=await r.stored().catch(()=>null);
  const before=r.removed.length;
  await sweepGone(r,store,ctx);
  sweeps.push({listed:listed??[],failed:listed===null,failing:[...r.failing],removed:r.removed.slice(before),kept:[...r.kept].sort()});
};
evaluate(section(sweep,'describe("the sweep"','\n});')+'\n});',{...bind,sweepGone:recorded});
await runAll('sweep');
const start=read('test/start-pass.test');
evaluate([
  section(start,'const whole =','\n}\n')+'\n}',
  callback(start,'sweeps, then starts every'),
  callback(start,'starts a session whose only'),
  callback(start,'starts a session at work and with a wake'),
  callback(start,'starts at most four'),
  callback(start,'a report starts nothing'),
].join('\n'),bind);
await runAll('start');
for(const name of ['runs again after its backoff','a pass never waits on a replaced runner','nothing starts; the next runner']){
  evaluate([
    section(start,'const whole =','\n}\n')+'\n}',
    section(start,'async function baseWith(','\ndescribe("a runner appearing"'),
    callback(start,name),
  ].join('\n'),{...bind,ServerRuntime,WorkerRunners,WorkerRunnerWraps});
  await runAll('handoff');
}
assert.equal(handoffs.length,3);

// Exercise the four remaining start-pass callbacks. The test registry
// resolves the worker principal locally. This does not build the Pi bundle
// or route a network connection. startWorker and usedRunner are unmodified.
composing=true;
const createHost=()=>{
  let route;
  return {route(_address,options){route=options;},load:noop,close:noop,
    root:fn=>fn({get:(_type,params)=>route.resolve({params},context)})};
};
for(const name of ['starts a session at work on the shared','sweeps and removes the data a wrap',
    "a wrap's change is a pass","a start the route retries"]){
  evaluate([
    section(start,'const whole =','\n}\n')+'\n}',
    section(start,'const wrapsPlugin =','\ndescribe("a runner appearing"'),
    callback(start,name),
  ].join('\n'),{...bind,ServerRuntime,WorkerRunners,WorkerRunnerWraps,sharedServer:async()=>s,
    createHost,Server:noop,callerKey:noop,Session:{},admitRoute:noop,usedRunner,startWorker,
    contribute:(host,_key,apply)=>apply(host)});
  await runAll('composition');
}
assert.equal(compositions.length,4);

assert.deepEqual([cases.length,matrix.length,retired.length,sweeps.length,windows.length],[8,8,5,3,5]);
for(const same of [false,true])for(const current of [false,true])for(const whole of [false,true])
  for(const previous of [0,5,9007199254740990])for(const seq of [1,4,5,6,7,9007199254740991]){
    const result=fence({incarnation:'w1',seq:previous},same?'w1':'w2',{kind:whole?'whole':'changes',seq},current);
    matrix.push({same,current,whole,previous,seq,result});
  }
const stateOrder=['incarnation','seq','run','busy','active','wake','message','answer','pending'];
for(const item of cases)for(const e of item.events){
  if(e.reload)continue;
  assert.equal(e.state.length,stateOrder.length);
  e.state=Object.fromEntries(stateOrder.map((field,i)=>[field,e.state[i]]));
}
// Compact the cross-product and retain the eight named example decisions.
const vectors=matrix.map(x=>[Number(x.same),Number(x.current),Number(x.whole),x.previous,x.seq,
  ['stale','sendWhole','behind','apply'].indexOf(x.result)].join(' '));
save('testing/testdata/pi-session-recovery.json',{vectors,cases,retired,sweeps,windows,handoffs,compositions});
console.log('Pi session recovery',vectors.length,'fences',cases.reduce((n,c)=>n+c.events.filter(e=>!e.reload).length,0),
  'reports',retired.length,'retirement attempts',sweeps.length,'sweeps',windows.length,'start passes',handoffs.length,'runner handoffs',compositions.length,'compositions');

// Count the union by pinned file and exact title. Eleven store cases
// also appear in the focused report/fence replay above.
const catalog=JSON.parse(readFileSync(new URL('../hashish/internal/roomplugins/testdata/pi-session-store.json',import.meta.url),'utf8'));
assert.equal(catalog.revision,revision);
assert.equal(catalog.cases.length,43);
for(const row of catalog.cases){
  assert.ok(row.steps.length>0);
  const key='store\0'+row.title;
  selected.set(key,selected.has(key)?'both':'catalog');
}
const body=[
  '# Session recovery coverage','',
  'The [recovery](../../scripts/vroom-session-recovery-conformance.mjs) and [session store](../../scripts/vroom-session-store-conformance.mjs) comparisons run all 58 callbacks across these four pinned Pi files. Eleven store cases run in both comparisons and count once. Each callback produces inputs and expected results for a native V replay.','',
  'The comparisons use local host, clock and registry adapters. The server case supplies the worker principal locally. The route case uses the pinned runner resolver and retry loop with a local object hold. These checks do not build the Pi plugin bundle, exercise a production identity provider or cross a network.','',
  '| Pi file | Callbacks | Selected | Outside this replay |',
  '| --- | ---: | ---: | ---: |',
];
const detail=[],names={catalog:'Store',both:'Store and recovery',composition:'Runner composition',removal:'Removal',sweep:'Sweep',start:'Startup',handoff:'Runner change'};
const root='https://github.com/earendil-works/pi/blob/'+revision+'/apps/roam/plugins/sessions/test/';
let total=0,matched=0;
for(const [file,expected] of Object.entries({store:43,'session-removed':1,sweep:2,'start-pass':12})){
  const seen=new Set(), lines=read('test/'+file+'.test').split('\n');
  let used=0;
  detail.push('','## '+file+'.test.ts','','| Pi line | Callback | Replay |','| ---: | --- | --- |');
  for(const [i,line] of lines.entries()){
    if(!/^\s*(?:it|test)\(/.test(line))continue;
    const m=line.match(/^\s*it\("([^"]+)",/);
    assert.ok(m,file+' line '+(i+1));
    const name=m[1],which=selected.get(file+'\0'+name);
    assert.ok(!seen.has(name),file+': '+name);
    seen.add(name);
    if(which)used++;
    const url=root+file+'.test.ts#L'+(i+1);
    detail.push('| ['+(i+1)+']('+url+') | '+name.replaceAll('|','\\|')+' | '+(names[which]??'Outside')+' |');
  }
  assert.equal(seen.size,expected);
  matched+=used;
  total+=seen.size;
  body.push('| '+file+'.test.ts | '+seen.size+' | '+used+' | '+(seen.size-used)+' |');
}
assert.deepEqual([total,matched,selected.size],[58,58,58]);
const page=new URL('../docs/vroom/session-recovery-coverage.md',import.meta.url);
const markdown=[...body,...detail,''].join('\n');
if(process.argv[3]==='--write')writeFileSync(page,markdown);
else assert.equal(readFileSync(page,'utf8'),markdown,'Session coverage differs from the pinned callbacks');
console.log('Session recovery coverage',matched,'callbacks in replay,',total-matched,'outside this replay');
