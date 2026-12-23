// Exercise Chord's actual sender and recorder. A controlled held object
// exposes admission and completion independently, with no sockets or grants.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';
import {setImmediate} from 'node:timers/promises';

const [repo,mode] = process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length !== 4)
  throw Error('Usage: node scripts/vroom-ingest-sender-conformance.mjs <pi-repo> --check|--write');
const {revision,projects} = JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[0-9a-f]{40}$/);
const git = (...args)=>execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'},
}).trimEnd();
const project='packages/chord',root=revision+':'+project;
assert.equal(git('cat-file','-t',revision),'commit');
assert.equal(git('rev-parse','--verify',root),projects[project].tree);
const source = name=>git('cat-file','blob',root+'/src/telemetry-ingest/'+name+'.ts');
function load(name,bindings,keys) {
  const js=stripTypeScriptTypes(source(name),{mode:'strip'})
    .replace(/^import \{[^}]+\} from "[^"]+";/gm,'').replace(/^export /gm,'');
  assert.doesNotMatch(js,/\bimport\s*[(.'"]|^\s*(?:import|export)\s/m);
  return new Function(...Object.keys(bindings),'"use strict";\n'+js+'\nreturn {'+keys+'};')(...Object.values(bindings));
}
let now=0;
const {TelemetryRecorder}=load('recorder',{Date:{now:()=>now}},'TelemetryRecorder');
const limits=Object.fromEntries([...source('batch').matchAll(/^export const (PAGE_BATCH_SPANS|WORKER_BATCH_ROWS) = (\d+);/gm)]
  .map(([,key,n])=>[key,Number(n)]));
assert.deepEqual(limits,{PAGE_BATCH_SPANS:100,WORKER_BATCH_ROWS:1000});
const background=Symbol('background');
const {sendPageTelemetry,sendWorkerTelemetry}=load('sender',{...limits,
  PageTelemetry:'page',WorkerTelemetry:'worker',BACKGROUND_CONTEXT:background},'sendPageTelemetry,sendWorkerTelemetry');
const span=i=>({id:'browser:p:'+i,traceId:'browser:p:'+i,name:'work',startedMs:1,endedMs:2,
  attributes:{},events:[],links:[],status:{status:'ok'}});
const metric=(i,intervalMs,count=1)=>({name:'hits.'+i,intervalMs,kind:'counter',attributes:{},
  count,sum:count,min:1,max:1});
const add=(first,spans,metrics=0,interval=0)=>({op:'add',first,spans,metrics,interval});
const fill=(n,start,build)=>Array.from({length:n},(_,i)=>build(start+i));
// Recipes are lossless. Verify every field and the full order before
// storing only consecutive runs of otherwise identical rows.
function ranges(items,metrics) {
  const result=[];
  for (const item of items) {
    const i=Number((metrics?item.name:item.id).split(metrics?'.':':').at(-1));
    const attrs=metrics?[item.intervalMs,item.count]:[];
    assert.deepEqual(item,metrics?metric(i,...attrs):span(i));
    const last=result.at(-1);
    if (last && last[0]+last[1]===i && attrs.every((v,n)=>v===last[2+n])) last[1]++;
    else result.push([i,1,...attrs]);
  }
  return result;
}
const traces=[];
let steps=0,calls=0;
async function trace(name,role,capacity,actions) {
  now=0;
  const r=new TelemetryRecorder(()=>'browser:p',capacity);
  const frames=[],context=Symbol('hold');
  let state='unbound',active,releases=0,pending=0,output;
  const held={
    state:{get value(){return {kind:state==='unbound'?'waiting':'live'};}},
    get ingest() {
      if (state==='missing') return undefined;
      return (batch,ctx)=>{
        assert.equal(ctx,background);
        assert.equal(state,'live');
        assert.ok(!active && !output);
        assert.deepEqual(Object.keys(batch),role==='page'?['spans']:['spans','metrics']);
        output={spans:ranges(batch.spans,false)};
        if (role==='worker') output.metrics=ranges(batch.metrics,true);
        calls++;
        return new Promise((resolve,reject)=>{active={resolve,reject};});
      };
    },
    release(){releases++;state='unbound';},
  };
  const host={hold(object,params,ctx){
    assert.equal(object,role);assert.deepEqual(params,{});assert.equal(ctx,context);return held;
  }};
  const sender=(role==='page'?sendPageTelemetry:sendWorkerTelemetry)(host,r,context);
  for (const action of actions) {
    output=undefined;
    switch(action.op) {
      case 'add':
        r.ingest({spans:fill(action.spans,action.first,span),
          metrics:fill(action.metrics,action.first,i=>metric(i,action.interval))});
        break;
      case 'time': now=action.ms;break;
      case 'bind': state=action.state;break;
      case 'send':
        for (const partial of action.partial) {
          pending++;
          sender.send(partial).then(()=>pending--);
        }
        if (action.stop) sender.stop();
        break;
      case 'complete':
        assert.ok(active);
        if (action.result==='loss') active.reject(Error('lost'));
        else active.resolve(action.result==='drop'?{written:0,dropped:1}:{written:1,dropped:0});
        active=undefined;
        break;
      case 'stop': sender.stop();break;
      case 'recorderStop': r.stop(action.discard?'discard':'keep');break;
      default: throw Error('Unknown sender operation');
    }
    // Drain the promise chain up to its next externally controlled delivery.
    await setImmediate();
    frames.push({action,output,active:!!active,pending,releases,queued:r.queuedSpans,
      droppedSpans:r.droppedSpans,droppedMeasurements:r.droppedMeasurements,
      closed:r.pending(false),partial:r.pending(true),stopped:r.stopped});
    steps++;
  }
  assert.equal(pending,0);
  assert.ok(!active);
  const remaining=r.take(true);
  traces.push({name,role,capacity,frames,remaining:{
    spans:ranges(remaining.spans,false),metrics:ranges(remaining.metrics,true)}});
}
const live={op:'bind',state:'live'}, missing={op:'bind',state:'missing'};
const send=(...partial)=>({op:'send',partial});
const regular=send(false),partial=send(true),stop={op:'stop'};
const ok={op:'complete',result:'ok'},loss={op:'complete',result:'loss'},drop={op:'complete',result:'drop'};
const at=ms=>({op:'time',ms});
await trace('page waits for a span, then omits all eligible metrics','page',5,[
  add(1,0,1),live,partial,at(10000),regular,add(2,1,1,10000),regular,ok,partial,
  add(3,1),partial,ok,partial,stop,
]);
await trace('unbound page rotates 100 spans and restores metrics','page',120,[
  add(1,102,2),partial,live,send(true,true),ok,loss,regular,stop,
]);
await trace('worker waits through a missing grant and rejected delivery','worker',4,[
  add(1,1,1),partial,missing,partial,live,partial,loss,partial,add(2,1),partial,drop,partial,
]);
await trace('partial sends include open and future metrics, even after clock rollback','worker',8,[
  live,add(1,0,1),add(1,0,1),at(9999),regular,at(10000),add(2,0,1,10000),
  add(3,0,1,30000),regular,ok,at(0),regular,partial,ok,partial,
]);
await trace('worker rotates full take offline then discards only surplus live metric rows','worker',1100,[
  add(1,1000,1000),add(1001,3,3),partial,live,send(true,true,true),ok,ok,partial,
]);
await trace('sends serialize and reserve both capacities in flight','worker',3,[
  live,add(1,2,2),send(false,true),add(3,3,2),at(10000),regular,loss,add(6,1,1,10000),ok,ok,partial,
]);
await trace('queued flags keep their order and inspect the grant at dispatch','worker',8,[
  live,add(1,1,1),send(false,true,false),add(2,1),missing,ok,live,partial,ok,
]);
await trace('stop releases hold while a call and a queued send remain','page',8,[
  live,add(1,1),send(false,true),add(2,1,1),stop,partial,ok,partial,stop,
]);
await trace('same-turn stop does not erase a queued request','worker',3,[
  live,add(1,1,1),{...partial,stop:true},partial,add(2,1),regular,
]);
await trace('recorder keep with no binding cannot reingest','worker',3,[
  add(1,1,1),{op:'recorderStop',discard:false},partial,live,partial,
]);
await trace('recorder discard leaves an in-flight completion intact','worker',4,[
  live,add(1,1,1),partial,add(2,2,2),{op:'recorderStop',discard:true},add(3,1,1),loss,partial,
]);
const result={revision,limits,steps,calls,traces};
const path=new URL('../hashish/internal/telemetry/testdata/pi-ingest-sender.json',import.meta.url);
const text=JSON.stringify(result,null,2)+'\n';
if (mode==='--write') writeFileSync(path,text);
else assert.equal(readFileSync(path,'utf8'),text,'Sender fixture changed');
console.log(JSON.stringify({traces:traces.length,steps,calls}));
