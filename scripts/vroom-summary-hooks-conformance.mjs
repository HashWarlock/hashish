// Exercise the pinned scheduler hook loop, compaction phases, admission and
// boundary code with an in-memory transaction and a fixed provider answer.
import assert from 'node:assert/strict';
import {readFileSync,writeFileSync} from 'node:fs';
import {toolReference} from './vroom-tool-loop-reference.mjs';

const [repo,mode]=process.argv.slice(2);
assert.ok(repo && ['--write','--check'].includes(mode) && process.argv.length===4);
const {pi,revision}=await toolReference(repo,{summaries:true});
const cases=[];
const context={telemetry:{setAttributes(){}}};
const content=text=>[{type:'text',text}];
const usage={input:11,output:2,totalTokens:13,cacheRead:0,cacheWrite:0,
  cost:{input:0,output:0,total:0,cacheRead:0,cacheWrite:0}};
const answer={role:'assistant',provider:'local',model:'demo',stopReason:'stop',usage,timestamp:1};

async function scenario(flow,decisions) {
  const blocking=flow==='blocking',automatic=blocking||flow==='background';
  const busy=!['idle','reset'].includes(flow);
  const docs=new Map([pi.LiveDoc,pi.InboxDoc,pi.UsageDoc].map(d=>[d,d.definition.initial()]));
  docs.set(pi.ProviderDoc,{sessionId:'fixture'});
  if(busy)docs.get(pi.LiveDoc).run={taskId:8};
  const entries=[
    {id:4,kind:'pi.user',model:[{role:'user',content:content('Review'),timestamp:0}]},
    {id:6,kind:'pi.assistant',model:[{...answer,content:content('Checked')}]},
  ];
  if(busy)entries.push({id:9,kind:'pi.user',model:[{role:'user',content:content('Next'),timestamp:2}]});
  const view={entries,contributions:entries.map(e=>e.model),messages:entries.flatMap(e=>e.model)};
  const called=[],reported=[],markers=[];
  let firstKept,task,write,head,next=10,requests=0;
  const invalidate=()=>{if(flow==='reset')head=99};
  const extensions=decisions.map((value,index)=>({name:'h'+index,hooks:[
    {task:'pi.compaction',handlers:{beforeCompact(selection) {
      called.push('h'+index);
      firstKept=selection.firstKept;
      if(value==='error')throw Error('handler unavailable');
      if(value==='take'){invalidate();return {kind:'summary',summary:'Hook'}}
      if(value==='decline')return {kind:'decline'};
    }}},
  ]}));
  const agent={extensions,model:{provider:'local',modelId:'demo'},thinkingLevel:'off'};
  const tx={
    doc:d=>docs.get(d),
    createTask(token,input,options){
      task={input,owner:options.ownership.taskId,background:options.background,
        state:{checkpoint:token.definition.initial()}};
      return next;
    },
    latestHeadMarker(){return head?{head}:undefined},
    submissionByRequest(){},
    createSubmission(row){write={...row,id:++next};return write},
    appendEntry(id,draft){
      assert.equal(id,1);assert.equal(draft.kind,'pi.compaction');
      const entry={...draft,id:++next};markers.push(entry);return entry;
    },
    placeSubmission(id,entry){assert.equal(id,write.id);Object.assign(write,{status:'done',entry})},
    settleSubmission(id,row){assert.equal(id,write.id);Object.assign(write,row)},
  };
  const controller=new AbortController();
  const runtime={
    conversationId:1,taskId:10,signal:controller.signal,now:()=>123,agent:()=>agent,
    context:()=>view,snapshot:tx.doc,
    settings:{compaction:{enabled:true,keepRecentTokens:1,reserveTokens:30,backgroundTokens:68},
      stream:{deferred:true},retry:{enabled:false},restartLimit:3,
      steeringMode:'one-at-a-time',followUpMode:'one-at-a-time'},
    hooks:new pi.FixtureHooks((_error,{extension})=>reported.push(extension)).run(
      ()=>agent,{task:()=>pi.CompactionTask},{controller,context,conversationId:1,taskId:10,kind:'pi.compaction'}),
    async commit(fn){task.state=await fn(tx,task)},
    models:{
      getModel:()=>({maxTokens:32}),
      completeSimple(_model,_context,options){
        assert.equal(options.deferred,undefined);
        assert.equal(options.maxTokens,24);
        requests++;invalidate();return {...answer,content:content('Model')};
      },
    },
  };
  pi.providerSessionsByRuntime.set(runtime,new Set());
  await pi.createCompaction(tx,1,{reason:automatic?'threshold':'manual'},blocking?8:undefined);
  const phases=pi.CompactionTask.definition.phases;
  await phases.select(task,runtime,context);
  if(task.state.checkpoint?.phase==='summarize'){
    firstKept=task.state.checkpoint.firstKept;
    await phases.summarize(task,runtime,context);
  }
  assert.equal(task.state.outcome.status,'completed');
  const status=()=>write?.status==='queued'?'queued':write?.reason==='stale'?'stale':
    markers.length?'placed':'declined';
  const before=status();
  if(flow==='handoff')head=99;
  if(busy && !blocking)await pi.applyBoundary(tx,await pi.prepareBoundary(tx,1,runtime.settings),'final',123);
  assert.ok(markers.length<=1 && firstKept>0);
  const totals=docs.get(pi.UsageDoc).models['local/demo'];
  return {flow,decisions,called,reported,firstKept,before,after:status(),
    background:task.background,blocking:task.owner!==undefined,requests,
    input:totals?.input??0,output:totals?.output??0,text:markers[0]?.model[0].content[0].text??''};
}

for(const flow of ['idle','busy','reset','handoff','background','blocking'])
for(const decisions of [['error','pass','take','decline'],['error','decline','take'],['take','error'],['pass','error'],[]])
  cases.push(await scenario(flow,decisions));
const file=new URL('../hashish/internal/durable/testdata/pi-summary-hooks.json',import.meta.url);
const contentJson=JSON.stringify({revision,cases})+'\n';
if(mode==='--write')writeFileSync(file,contentJson);
else assert.equal(readFileSync(file,'utf8')===contentJson,true,'Pinned summary decisions changed');
console.log('Summary hooks and placement',cases.length,'Pi schedules');
