// Drive unmodified Pi generation phases and inbox selection from pinned
// sources. Task completions, clock, storage and tool services are synthetic.
import assert from 'node:assert/strict';
import {readFileSync,writeFileSync} from 'node:fs';
import {toolReference} from './vroom-tool-loop-reference.mjs';

const [repo,mode]=process.argv.slice(2);
assert.ok(repo && ['--write','--check'].includes(mode) && process.argv.length===4);
const {pi,revision}=await toolReference(repo,{turns:true});
const modes=['one-at-a-time','all'];
const cases=[];
const context={telemetry:{setAttributes(){}}};
const review={definition:{name:'review',version:1,initial:()=>({phase:'review'}),phases:{review(){}}}};

async function scenario(serial,order,steering,follow,stop,hook) {
  const docs=new Map([pi.AgentDoc,pi.LiveDoc,pi.InboxDoc,pi.UsageDoc].map(d=>[d,d.definition.initial()]));
  const live=docs.get(pi.LiveDoc),inbox=docs.get(pi.InboxDoc);
  const tools=[{name:'a'},{name:'b',...(serial==='tool'?{executionMode:'sequential'}:{})}];
  const generation={id:1};
  const queued=[
    {id:2,content:'Alpha',mode:'followUp'},{id:3,content:'Now',mode:'steer'},
    {id:4,content:'Bravo',mode:'followUp'},{id:5,content:'More',mode:'steer'},
    {id:6,content:'Charlie',mode:'followUp'},
  ];
  const placed=[],done=[],outcomes=new Map(),requests=[],entries=[];
  let nextId=0,head=0,decisions=0;
  const tx={
    doc(d,id){assert.equal(id,1);assert.ok(docs.has(d));return docs.get(d)},
    appendEntry(token,id,draft){
      assert.equal(id,1);
      const row={id:++nextId,kind:token.kind,...structuredClone(draft)};
      if(row.head==='self')row.head=head=row.id;
      entries.push(row);
      return row;
    },
    createTask(task,input,options){
      const id=++nextId;
      if(task===pi.GenerationTask)assert.equal(options.ownership.kind,'conversation');
      else assert.equal(options.ownership.taskId,generation.id);
      if(task.definition.name==='review'){
        requests.push(id);
        assert.deepEqual(task.definition.initial(input),{phase:'review'});
      }
      return id;
    },
    latestHeadMarker(){return head?{head}:undefined},
    placeSubmission(id){placed.push(id)},
    settleSubmission(id,row){assert.equal(row.status,'done');done.push(id)},
    note(){},tail(){return entries.at(-1).id},
  };
  const runtime={
    conversationId:1,taskId:1,now:()=>123,
    settings:{toolExecution:serial==='host'?'sequential':'parallel',steeringMode:steering,followUpMode:follow,restartLimit:3},
    hooks:{async each(phase,visitor){
      assert.equal(phase,'afterTools');
      if(!hook)return;
      await visitor((assistant,results)=>{
        decisions++;
        assert.deepEqual(results,live.tools.map(slot=>slot.entry));
        return {tasks:[{task:review,input:{assistant}}]};
      });
    }},
    registry:{task:name=>name==='review'?review:undefined},
    agent:()=>({tools,extensions:[]}),snapshot:tx.doc,
    outcomes:ids=>ids.map(id=>outcomes.get(id)),
    async commit(write){generation.state=structuredClone(await write(tx,generation))},
  };
  await pi.startRun(tx,1,live,{inputs:[1],first:1});
  const messages=[{role:'system',content:'Review',timestamp:123,toolsAdded:tools}];
  assert.deepEqual(pi.getCurrentTools(messages).map(t=>t.name),['a','b']);
  const calls=tools.map(({name},i)=>({type:'toolCall',id:['one','two'][i],name,arguments:{}}));
  const message={role:'assistant',provider:'local',model:'demo',stopReason:'toolUse',content:calls,timestamp:123,
    usage:{input:1,output:1,totalTokens:2,cacheRead:0,cacheWrite:0,cost:{input:0,output:0,total:0,cacheRead:0,cacheWrite:0}}};
  await pi.startToolRound(runtime,{messages},message,calls,context);
  const width=generation.state.checkpoint.tools.length;
  inbox.items.push(...structuredClone(queued));
  for(const index of order) {
    const slot=live.tools[index];
    if(slot.taskId===undefined)await pi.GenerationTask.definition.phases.tools(generation,runtime,context);
    assert.ok(slot.taskId);
    slot.entry=++nextId;
    const control={handoff:slot.callId,terminate:index<stop};
    outcomes.set(slot.taskId,{status:'completed',result:{control}});
  }
  await pi.GenerationTask.definition.phases.tools(generation,runtime,context);
  if(hook) {
    assert.equal(decisions,1);
    assert.equal(generation.state.checkpoint.phase,'afterTools');
    assert.deepEqual(generation.state.checkpoint.tasks,requests);
    assert.equal(requests.length,1);
    outcomes.set(requests[0],{status:'completed',result:hook===2?{terminate:true}:null});
    await pi.GenerationTask.definition.phases.afterTools(structuredClone(generation),runtime,context);
    assert.equal(decisions,1);
  }
  const summary=()=>({
    placed:[...placed],done:[...done],run:[...(live.run?.inputs??[])],
    remaining:inbox.items.map(i=>i.id),context:entries.filter(e=>e.id>=head).flatMap(e=>e.model.map(m=>m.content)),
  });
  assert.ok(head>0);
  const post=summary();
  if(live.run?.inputs.includes(1)) {
    runtime.taskId=live.run.taskId;
    const boundary=await pi.prepareBoundary(tx,1,runtime.settings);
    await pi.concludeAnswer(tx,runtime,live,boundary,++nextId,undefined,false);
  }
  return {serial,order,steering,follow,stop,hook,width,post,final:summary()};
}

for(const serial of ['parallel','host','tool'])
for(const order of serial==='parallel'?[[0,1],[1,0]]:[[0,1]])
for(const steering of modes)for(const follow of modes)
for(const [stop,hook] of [[0,0],[1,1],[2,0],[0,2]])
  cases.push(await scenario(serial,order,steering,follow,stop,hook));
const file=new URL('../hashish/internal/durable/testdata/pi-turns.json',import.meta.url);
const content=JSON.stringify({revision,cases})+'\n';
if(mode==='--write')writeFileSync(file,content);
else assert.equal(readFileSync(file,'utf8')===content,true,'Pinned turn decisions changed');
console.log('Private tool rounds',cases.length,'Pi schedules');
