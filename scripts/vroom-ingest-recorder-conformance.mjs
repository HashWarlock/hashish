// Re-run the pinned Chord recorder and the actual page / worker ingest handlers.
// The harness substitutes only an explicit clock, registration hooks and grants.
// No Chord transport, server, network request or persistent store is involved.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync, writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo,mode] = process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length !== 4)
  throw Error('Usage: node scripts/vroom-ingest-recorder-conformance.mjs <pi-repo> --check|--write');
const {revision,projects} = JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[0-9a-f]{40}$/);
const git = (...args)=>execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  encoding:'utf8', env:{...process.env,GIT_NO_LAZY_FETCH:'1'},
}).trimEnd();
const project = 'packages/chord', root = revision+':'+project;
assert.equal(git('cat-file','-t',revision),'commit');
assert.equal(git('rev-parse','--verify',root),projects[project].tree);
let now = 0;
const DateShim = {now:()=>now};
function load(name,bindings,keys) {
  const ts = git('cat-file','blob',root+'/src/telemetry-ingest/'+name+'.ts');
  const js = stripTypeScriptTypes(ts,{mode:'strip'})
    .replace(/^import \{[^}]+\} from "[^"]+";/gm,'').replace(/^export /gm,'');
  assert.doesNotMatch(js,/\bimport\s*[(.'"]|^\s*(?:import|export)\s/m);
  return new Function(...Object.keys(bindings),'"use strict";\n'+js+'\nreturn {'+keys+'};')(...Object.values(bindings));
}
const {TelemetryRecorder,INTERVAL_MS} = load('recorder',{Date:DateShim},'TelemetryRecorder,INTERVAL_MS');
const {telemetryIngestFacet,PAGE_SPANS_PER_MINUTE} = load('facet',{
  Date:DateShim, PageTelemetry:'page', WorkerTelemetry:'worker',
  forbidden:()=>Error('forbidden'),defineFacet:f=>f,constant:x=>x,allow:x=>x,
},'telemetryIngestFacet,PAGE_SPANS_PER_MINUTE');
assert.equal(INTERVAL_MS,10000);
assert.equal(PAGE_SPANS_PER_MINUTE,1200);
const span = (id,options={})=>({id,traceId:id,name:'room.select',startedMs:1,endedMs:3,
  attributes:{},events:[],links:[],status:{status:'ok'},...options});
const metric = (name,intervalMs=0,options={})=>({name,intervalMs,kind:'counter',attributes:{},
  count:1,sum:2,min:2,max:2,...options});
const ingest = (spans=[],metrics=[])=>({op:'ingest',batch:{spans,metrics}});
const page = (page,spans,options={})=>({op:'page',page,batch:{spans},...options});
const take = (partial=false,limit)=>({op:'take',partial,...(limit===undefined?{}:{limit})});
const release = {op:'release'};
const measure = (name,value,attrs={},kind='counter',unit)=>({op:'measure',kind,name,value,attrs,
  ...(unit===undefined?{}:{unit})});
const traces = [];
let steps = 0, pageCalls = 0, takes = 0;
async function trace(name,capacity,actions) {
  now=0;
  const r = new TelemetryRecorder(()=>'test',capacity);
  const methods = new Map();
  telemetryIngestFacet({
    target:r,
    admit:principal=>principal!=='denied',
    principalAttributes:principal=>principal==='anonymous'?{}:{'chord.principal':principal,'user.name':'Approved'},
    workerHost:principal=>principal==='worker'?'worker:local':undefined,
  })({serve:(key,serve,access)=>methods.set(key,{serve,access})});
  const pages=new Map(), frames=[];
  let held;
  for (const action of actions) {
    if (Object.hasOwn(action,'now')) now=action.now;
    const principal=action.principal??'viewer';
    let result;
    switch(action.op) {
      case 'ingest': result=r.ingest(action.batch); break;
      case 'measure': {
        const instrument=r.metrics[action.kind](action.name,{unit:action.unit});
        (instrument.record??instrument.add)(action.value,action.attrs);
        break;
      }
      case 'take': held=r.take(action.partial,action.limit); result=held; takes++; break;
      case 'release': r.release(); break;
      case 'requeue': r.release(); result=r.ingest(held); break;
      case 'stop': r.stop(action.discard?'discard':'keep'); break;
      case 'worker': {
        const {serve,access}=methods.get('worker');
        result=access.admit({},principal).granted?.includes('worker')?
          await serve({},principal).ingest(action.batch,{}):'denied';
        break;
      }
      case 'page': {
        if (!pages.has(principal)) {
          try { pages.set(principal,methods.get('page').serve({},principal)); }
          catch (error) { assert.equal(error.message,'forbidden');result='denied';break; }
        }
        const batch=action.copies?{spans:Array(action.copies).fill(action.batch.spans[0])}:action.batch;
        result={written:0,dropped:0};
        for (let n=0;n<(action.repeat??1);n++) {
          const incarnation=action.unique?action.page+n:action.page;
          const receipt=await pages.get(principal).ingest(batch,{incarnation});
          result.written+=receipt.written;
          result.dropped+=receipt.dropped;
          pageCalls++;
        }
        break;
      }
      default: throw Error('Unknown trace action');
    }
    frames.push({action,result,now,queued:r.queuedSpans,droppedSpans:r.droppedSpans,
      droppedMeasurements:r.droppedMeasurements,stopped:r.stopped,pending:r.pending(false),partial:r.pending(true)});
    steps++;
  }
  traces.push({name,capacity,frames});
}
const a=span('w:1'), b=span('w:2'), c=span('w:3');
await trace('independent capacities, oldest first and release',2,[
  ingest([a,b,c],[metric('x'),metric('y'),metric('x'),metric('z',0,{count:20})]),
  take(true,1),ingest([c],[metric('x')]),release,ingest([c],[metric('x')]),take(true),release,
]);
await trace('partial intervals, clock rollback, zero span limit',5,[
  {...measure('hits',2,{z:1,a:true}),now:20001},measure('hits',3,{a:true,z:1}),
  {...take(),now:29999},release,{...ingest([b],[metric('future',50000)]),now:30000},
  take(false,0),release,{...take(),now:20000},release,take(true,0),release,
]);
await trace('series identity, mixed origins and negative values',10,[
  measure('hits',2,{a:true,b:1}),measure('hits',-4,{b:1,a:true},'upDownCounter'),
  measure('hits',3.125,{b:1,a:true},'histogram','ms'),measure('hits',3.25,{a:true,b:1},'histogram','ms'),
  measure('hits',0,{a:true,b:1},'counter',''),measure('hits',9,{b:'1',a:true}),
  ingest([],[metric('hits',0,{attributes:{b:1,a:true},sum:9,count:2,min:-2,max:11})]),
  {...measure('hits',1,{b:1,a:true}),now:10000},take(),release,take(true),release,
]);
await trace('series can grow while a different interval is in flight',2,[
  ingest([],[metric('old'),metric('live',10000)]),{...take(),now:10000},
  measure('live',-1),measure('new',1),release,measure('new',2),take(true),release,
]);
await trace('unavailable receiver queues a released batch at the back',3,[
  ingest([a,b,c],[metric('bytes')]),take(true,2),{op:'requeue'},take(true),release,
]);
await trace('stop keeps waiting rows and ignores new input',3,[
  ingest([a],[metric('a')]),{op:'stop',discard:false},measure('later',1),
  ingest([b],[metric('b')]),take(true),release,
]);
await trace('discard while in flight',3,[
  ingest([a,b],[metric('a')]),take(false,1),{op:'stop',discard:true},release,take(true),
]);
await trace('zero capacity counts every row',0,[ingest([a,b],[metric('a'),metric('a')]),measure('x',4),take(true)]);
const own=span('browser:p:1',{attributes:{'chord.host':'server','chord.principal':'spoof','chord.extra':7,
  'user.name':'Input','safe':true}});
const other=span('browser:q:2');
await trace('page admission, identity, duration and protected fields',5,[
  page('p',[own],{principal:'denied'}),
  page('p',[other,{...own,traceId:'server:1'},{...own,parentId:'browser:q:1'},{...own,startedMs:4},
    own,{...own,startedMs:3,parentId:'browser:p:4'}]),
  page('p',[own],{principal:'anonymous'}),take(false),release,
]);
await trace('worker grant, host stamp and receipt',1,[
  {op:'worker',principal:'viewer',batch:{spans:[a],metrics:[]}},
  {op:'worker',principal:'worker',batch:{spans:[{...a,attributes:{'chord.host':'page',ok:[2,'x']}},b],
    metrics:[metric('calls'),metric('calls')]}},take(true),release,
]);
await trace('budget counts eligible spans even if the target drops them',1,[
  page('p',[own],{now:100,copies:100,repeat:12}),take(),release,
  page('p',[own],{now:60099}),page('q',[other]),take(),release,
  page('p',[own],{principal:'peer'}),take(),release,page('p',[own],{now:60100}),take(),release,
]);
await trace('invalid records do not exhaust a minute and reads do not refresh eviction',1,[
  page('p',[own],{copies:100,repeat:11}),page('p',[own],{copies:99}),page('p',[other,own,own]),
  take(),release,page('empty',[],{repeat:999,unique:true}),page('p',[own]),
  page('another',[]),page('p',[own]),take(),release,
]);
const result={revision,intervalMs:INTERVAL_MS,pageSpansPerMinute:PAGE_SPANS_PER_MINUTE,steps,pageCalls,takes,traces};
const target=new URL('../hashish/internal/telemetry/testdata/pi-ingest-recorder.json',import.meta.url);
const text=JSON.stringify(result,null,2)+'\n';
if (mode==='--write') writeFileSync(target,text);
else assert.equal(readFileSync(target,'utf8'),text,'Ingest recorder fixture changed');
console.log(JSON.stringify({traces:traces.length,steps,pageCalls,takes}));
