// Compare real Pi debug projections, worker queries and original page tests.
// Only synthetic records enter the adapter. No session directory is opened.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {source,evaluate,save,revision} from './lib-pinned-roam.mjs';
import {source as fragment,renderCases} from './lib-pinned-react.mjs';
const dir='plugins/debug/';
const read=name=>source(dir+name+'.ts');
const {entry,response,usage,CONVERSATION}=evaluate(read('test/entries'),{},'{entry,response,usage,CONVERSATION}');
const {rawJson}=evaluate(read('raw-json'),{},'{rawJson}');
const {stepOf}=evaluate(read('steps'),{CODEMODE_TOOL_NAME:'codemode'},'{stepOf}');
const {traceOf}=evaluate(read('trace'),{},'{traceOf}');
const documents=Object.fromEntries(['Agent','Provider','Live','Inbox','Usage'].map(name=>
  [name+'Doc',{definition:{kind:'pi.'+name.toLowerCase()}}]));
const {promptInEffect,conversationDetail}=evaluate(read('conversation-detail'),{...documents,rawJson},
  '{promptInEffect,conversationDetail}');
const cases=[],steps=[],traces=[],prompts=[];
const known=new Map();
const record=(file,title)=>{
  const line=source(file).split('\n').findIndex(s=>s.trim().startsWith('it('+JSON.stringify(title)+','))+1;
  assert.ok(line && !cases.some(x=>x.file===file && x.line===line),title);
  cases.push({file,line,title});
};
function step(row){
  const key=JSON.stringify(row);
  if(!known.has(key)){
    known.set(key,steps.length);
    steps.push({input:key,expected:JSON.stringify(stepOf(row))});
  }
  return JSON.parse(steps[known.get(key)].expected);
}
function trace(rows){
  const value=traceOf(rows);
  const indices=rows.map(row=>steps.findIndex(s=>s.expected===JSON.stringify(row)));
  assert.ok(indices.every(n=>n>=0));
  traces.push({indices,expected:JSON.stringify(value)});
  return value;
}
function prompt(view){
  const value=promptInEffect(view);
  prompts.push({input:JSON.stringify(view),expected:JSON.stringify(value)});
  return value;
}
for(const [suite,count] of [['steps',5],['trace',6],['conversation-detail',2]]){
  const file=dir+'test/'+suite+'.test.ts',start=cases.length;
  evaluate(source(file),{entry,response,CONVERSATION,assert,stepOf:step,traceOf:trace,promptInEffect:prompt,
    describe:(_,fn)=>fn(),it:(title,fn)=>{fn();record(file,title);}});
  assert.equal(cases.length-start,count);
}

// Include edge cases outside the original callbacks and a partial history.
const image={type:'image',mimeType:'image/png',data:'AQID'};
const ext=[
  entry(12,'pi.reset',[]),entry(13,'pi.checkpoint',[]),
  entry(14,'pi.user',[{role:'user',content:[{type:'text',text:'\t💡 café　 你好\n'},image],timestamp:5000}],
    {data:{memo:'軽い'},byTaskId:5}),
  entry(15,'pi.assistant',[{...response(5200,12,'a\nb',[{id:'z',name:'read',arguments:{hint:'🔑'}}],
    {...usage(32,4,1,0.0006),cacheWrite:12,reasoning:1}),responseModel:'small',thinkingLevel:'low',
    stopReason:'error',errorMessage:'synthetic error'}]),
  entry(16,'pi.tool-result',[{role:'toolResult',timestamp:5300,toolCallId:'z',toolName:'read',isError:true,
    content:[image,{type:'text',text:'fail'}],nestedCalls:{complete:false,calls:[
      {name:'look',arguments:{key:'K'.repeat(224)},status:'error',error:'denied'}]}}]),
  entry(17,'pi.assistant',[response(5500,1,'ok',[])]),
  entry(18,'pi.tool-result',[{role:'toolResult',timestamp:5599,toolCallId:'missing',toolName:'codemode',
    content:[],isError:false,details:{calls:[{name:'edit',args:'{}',status:'cancelled'}]}}]),
];
trace(ext.map(step));
trace(ext.slice(4).map(step));
trace([]);
const content={role:'system',timestamp:0,content:'Review',sections:{x:'new',y:null},
  toolsAdded:[{name:'check',description:'Inspect',parameters:{type:'object'}}]};
const entries=[entry(1,'pi.system',[content]),...ext.slice(2)];
// Feed the worker the pinned Durable view, not a flattening of the transcript.
// Error responses and orphaned tool results remain visible in the trace only.
const durableSource=file=>execFileSync('git',['--no-replace-objects','-C',process.argv[2],
  'cat-file','blob',revision+':packages/durable/src/'+file+'.ts'],{
  encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}});
const system=durableSource('entries').match(/export const SystemEntry = defineEntry\("([^"]+)"\)/)?.[1];
assert.equal(system,'pi.system');
const {deriveRange}=evaluate(durableSource('harness/context'),{SystemEntry:{is:e=>e.kind===system}},'{deriveRange}');
const {view}=deriveRange({tail:entries.at(-1).id},entries,true);
assert.deepEqual(view.messages.map(m=>m.role),['system','user','assistant']);
prompt(view);
const agent={model:{provider:'local',modelId:'small'},tools:[{name:'check'}],callable:[],
  sections:[{key:'x'}],extensions:[{name:'sample',tools:[{name:'check'}],sections:[{key:'x'}]}],
  thinkingLevel:'low',instructions:'Review',maxTurns:3};
const docs={'pi.agent':{model:agent.model},'pi.live':{image},'pi.usage':{},'pi.inbox':{},'pi.provider':{}};
const graph={tasks:[{id:4}]}, inspection={tasks:[{id:4,conversationId:1}],submissions:[],image};
const conversation={id:1,agent:async()=>agent,context:async()=>view,
  entries:async({minEntryId=1,maxEntryId=Infinity,order},limit)=>{
    const items=entries.filter(x=>x.id>=minEntryId && x.id<=maxEntryId);
    if(order==='descending')items.reverse();
    return {items:items.slice(0,limit),next:items.length>limit?{}:undefined};
  }};
const durable={commit:async fn=>fn({conversation:id=>({id})}),snapshot:async doc=>docs[doc.definition.kind],
  inspect:async()=>inspection,conversation:async id=>id===1?conversation:undefined,usage:async()=>({})};
const shape={record:{id:1},agent,view,docs};
const harness={durable,closing:false,active:{value:true},deadline:{value:{}}};
const SessionHarness={},SessionDebug={},WorkerRuntime={},HarnessSettings={},follow={};
const {serveSessionDebug}=evaluate(read('session-debug'),{
  debugPlugin:{local:()=>follow},unknown:()=>null,SessionHarness,WorkerRuntime,HarnessSettings,SessionDebug,
  admitBySessionAccess:x=>x,until:async r=>r.value,conversationId:Number,invalid:()=>Error('invalid'),
  stepOf,rawJson,conversationDetail,
  readdir:async()=>['synthetic'],stat:async()=>({isFile:()=>true,size:100}),join:()=>'.',
  process:{pid:1,version:'synthetic',platform:'test',arch:'test',memoryUsage:()=>({}),uptime:()=>0},
},'{serveSessionDebug}');
let access;
serveSessionDebug({serve:(token,fn,opts)=>{
  if(token===follow)return;
  assert.equal(opts.admit,SessionDebug);
  access=fn({},null,{},{
    get:key=>{assert.equal(key,follow);return {graph};},
    registry:k=>({value:k===SessionHarness?harness:k===WorkerRuntime?{dir:'demo'}:{}}),
  });
}});
assert.deepEqual(access.tasks(),graph);
const worker=[];
for(const [method,params] of [
  ['steps',{conversation:'1',limit:3}],['steps',{conversation:'1',before:16,limit:2}],
  ['steps',{conversation:'1',before:1,limit:1}],['entry',{conversation:'1',entry:16}],
  ['entry',{conversation:'1',entry:4}],['conversation',{conversation:'1'}],
  ['conversation',{conversation:'7'}],['inspect',{}],['overview',{}],
]){
  try{
    let value=await access[method](params,{});
    if(method==='overview')value={tasks:value.durable.tasks,submissions:value.durable.submissions,usage:value.durable.usage};
    worker.push({method,params:JSON.stringify(params),expected:JSON.stringify(value)});
  }catch(e){assert.equal(e.message,'invalid');worker.push({method,params:JSON.stringify(params),expected:'refused'});}
}

// Drive the pinned page loop and overlap merge with the same boundaries
// and committed IDs as the native long-history test.
const pane=source(dir+'trace-section.tsx');
const rows=Array.from({length:450},(_,i)=>({entry:i+100}));
const pageOf=async(_debug,_conversation,before)=>{
  const remaining=rows.filter(row=>before===undefined || row.entry<before);
  return {steps:remaining.slice(-200),more:remaining.length>200};
};
const start=pane.indexOf('async function newestSince('),end=pane.indexOf('function Trace(');
assert.ok(start>=0 && end>start);
const {newestSince,merged}=evaluate(pane.slice(start,end),{pageOf},'{newestSince,merged}');
const pages=[],timeline=[];
const project=page=>({entries:page.steps.map(s=>s.entry),more:page.more});
for(const after of [0,149,130,549]){
  pages.push({after,...project(await newestSince(null,'1',after,{}))});
}
let loaded;
for(const action of ['refresh','earlier','earlier','refresh','append']){
  if(action==='append')rows.push({entry:550});
  if(action==='earlier'){
    const prior=await pageOf(null,'1',loaded.steps[0].entry);
    loaded={steps:[...prior.steps,...loaded.steps],more:prior.more};
  }else{
    loaded=merged(loaded,await newestSince(null,'1',loaded?.steps.at(-1)?.entry ?? 0,{}));
  }
  timeline.push({action,...project(loaded)});
}

// Execute both upstream JSX callbacks in a network-isolated Chromium page.
const part=(path,marker)=>fragment(dir+path,marker);
const page=await renderCases('session-info-frame.tsx',[
  "const CODEMODE_TOOL_NAME='codemode',STEPS_PAGE_MAX=200;",
  fragment('src/api/v1/web/action.ts','export function useAction('),
  part('messages.ts','const MOMENT:'),part('test/entries.ts','export function usage('),
  part('steps.ts','const PREVIEW_CHARS ='),part('trace.ts','const COMPACTION ='),
  part('loads.ts','export function useLoad<'),part('parts.tsx','export function Block('),
  part('trace-section.tsx','export function TraceSection('),
  part('test/trace-section.stand-ins.test.tsx','it("Show entry'),
].join('\n'));
assert.equal(page.length,2);
for(const row of page)record(dir+'test/trace-section.stand-ins.test.tsx',row.title);
assert.equal(cases.length,15);
save('internal/roomdebug/testdata/pi-session-info.json',{cases,steps,traces,prompts,page,worker,
  source:JSON.stringify(shape),inspection:JSON.stringify(inspection),pages,timeline});
console.log('Session info',cases.length,'callbacks including',page.length,'browser cases,',steps.length,
  'steps,',traces.length,'traces,',prompts.length,'prompts,',worker.length,'worker calls,',pages.length,'page queries and',timeline.length,'timeline states');
