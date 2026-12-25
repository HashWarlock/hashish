// Execute pinned Pi generation requests, overflow handling, child outcomes
// and retries on a disposable journal with a synthetic streaming provider.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo,mode]=process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length!==4)
  throw Error('Usage: node scripts/vroom-overflow-recovery-conformance.mjs <pi-repository> --check|--write');
const {revision}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[0-9a-f]{40}$/);
const blob=file=>execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',
  revision+':packages/'+file+'.ts'],{encoding:'utf8'});
function excerpt(text,from,until) {
  const start=text.indexOf(from),end=until?text.indexOf(until,start):text.length;
  assert.ok(start>=0 && end>start,'Missing pinned declaration '+from);
  return text.slice(start,end);
}
const harness=file=>blob('durable/src/harness/'+file);
const live=harness('live'),generation=harness('generation');
const fn=(src,start)=>excerpt(src,start,'\n}')+'\n}';
const inbox=harness('inbox'),agent=harness('agent');
const js=stripTypeScriptTypes([
  blob('ai/src/utils/overflow'),
  blob('ai/src/utils/retry'),blob('chord/src/json'),blob('durable/src/ids'),blob('durable/src/entries'),
  excerpt(blob('durable/src/tasks'),'export function defineTask'),
  'const LiveDoc="pi.live", UsageDoc="pi.usage", AgentDoc="pi.agent", ProviderDoc="pi.provider";',
  'const InboxDoc="pi.inbox";',
  excerpt(agent,'export const DEFAULT_RETRY_POLICY','export const DEFAULT_COMPACTION_POLICY'),
  fn(agent,'export function agentHooks('),
  fn(inbox,'export async function prepareBoundary('),
  fn(inbox,'export async function applyBoundary('),
  fn(inbox,'export function hasQueuedReset('),
  excerpt(live,'export const PROGRESS_COMMIT:', ';')+';',
  fn(harness('partial-changes'),'export class PartialChanges'),
  // The two pinned packages give different file-local helpers this name.
  excerpt(blob('ai/src/utils/text'),'export function contentText','/**\n * Render a later')
    .replaceAll('contentText','systemContentText'),
  excerpt(blob('ai/src/utils/estimate'),'const CHARS_PER_TOKEN'),
  excerpt(blob('ai/src/utils/transcript'),'function isSystemMessage'),
  excerpt(harness('context'),'const SCAN_PAGE_SIZE'),
  excerpt(harness('prompt'),'export function replaySections'),
  excerpt(harness('provider'),'export const providerSessionsByRuntime'),
  excerpt(harness('usage'),'export async function recordUsage'),
  excerpt(harness('run-ends'),'export async function noteRunEnd','const REGISTRY'),
  ...['cutOffTooOften','cutOffCount'].map(name=>excerpt(live,'export function '+name+'(','\n}')+'\n}'),
  excerpt(live,'export async function endRun','export function toolSlot'),
  excerpt(harness('compaction'),'const TOOL_RESULT_MAX_CHARS'),
  excerpt(generation,'export const GenerationTask','/** The calls '),
  excerpt(generation,'function thresholdCompaction','async function interrupted'),
  excerpt(generation,'async function prepareFailure','async function answer('),
  ...['answer','concludeAnswer','asksAfterRun','appendAssistant'].map(name=>fn(generation,'async function '+name+'(')),
  fn(generation,'function takesContinuation('),fn(generation,'export function plainAnswer('),
].join('\n'),{mode:'strip'});
assert.doesNotMatch(js,/^import\s/m);
const pi=await import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));
const generationTask=pi.GenerationTask.definition,childTask=pi.CompactionTask.definition;
const cases=[];
const model={provider:'local',modelId:'demo'};
const usage={input:3,output:1,cacheRead:0,cacheWrite:0,totalTokens:4,
  cost:{input:0,output:0,cacheRead:0,cacheWrite:0,total:0}};
const block=text=>({type:'text',text});
const failure=(status,detail='context_length_exceeded')=>({status,detail});
const transient=failure(503,'overloaded');
const decision='Delivery confirmed.';
const normal=['Arrange a final review.','Use the blue route.','Hold until Monday.','Which team is on call?'];

async function run(label,failures,{history=normal,keep=8,enabled=true,threshold=false,childMode='model',
    retry={},override,afterPrepare,afterPlacement}={}) {
  const settings={compaction:{enabled,reserveTokens:64,backgroundTokens:0,keepRecentTokens:keep,
    ...(override?{modelOverrides:{'local/demo':override}}:{})},
    retry:{...pi.DEFAULT_RETRY_POLICY,...retry},afterFailedRun:'keep',restartLimit:3,stream:{},
    steeringMode:'one-at-a-time',followUpMode:'one-at-a-time',progress:{partialIntervalMs:100}};
  const selected={model,thinkingLevel:'off',extensions:[],sections:[],tools:[]};
  const live={run:{taskId:10,inputs:[4],first:1,turns:0}};
  const docs={'pi.live':live,'pi.usage':{models:{},tools:{}},'pi.agent':{},'pi.inbox':{items:[]}};
  const task={state:{status:'running',checkpoint:generationTask.initial()}};
  const journal=[],settled=[],notes=[],packets=[];
  let clock=1_700_000_000_123,child,terminal,childCount=0,modelCalls=0;
  const now=()=>clock;
  const append=entry=>{
    const next={...entry,id:journal.length+1};
    journal.push(next);
    return next;
  };
  for (const text of history) append({kind:pi.UserEntry.kind,
    model:[{role:'user',content:[block(text)],timestamp:now()}]});
  const storage={scanEntries({conversationId,minEntryId=1,maxEntryId}) {
    assert.equal(conversationId,1);
    return {items:journal.slice(minEntryId-1,maxEntryId).reverse()};
  }};
  function view(tail=journal.length) {
    const head=journal.slice(0,tail).findLast(e=>e.head!==undefined);
    return pi.deriveContext(storage,1,{head,tail},{});
  }
  const tx={
    doc(kind,id) { assert.equal(id,1); assert.ok(kind in docs); return docs[kind]; },
    latestHeadMarker() { return journal.findLast(e=>e.head!==undefined); },
    latestEntryId(id) { assert.equal(id,1); return journal.length; },
    tail(id) { return this.latestEntryId(id); },
    note(value) { notes.push(value.end); },
    settleSubmission(id,value) { assert.equal(id,4); settled.push(value); },
    appendEntry(...args) {
      const kind=args.length===3?args.shift().kind:undefined;
      assert.equal(args[0],1);
      return append({kind,...args[1]});
    },
    createTask(kind,input,options) {
      assert.equal(kind,pi.CompactionTask);
      assert.equal(++childCount,1,'Only one compaction per generation');
      assert.deepEqual(options,{ownership:{kind:'task',taskId:10},conversationId:1,background:false});
      child={input,owner:10,state:{status:'running',checkpoint:childTask.initial()}};
      return 20;
    },
  };
  const result=(stopReason,content,errorMessage)=>({role:'assistant',provider:model.provider,model:model.modelId,
    timestamp:now(),stopReason,content,usage:structuredClone(usage),...(errorMessage?{errorMessage}:{})});
  const runtime={
    conversationId:1,taskId:10,settings,now,agent:()=>selected,env:()=>({}),signal:new AbortController().signal,
    snapshot(kind) { assert.equal(kind,'pi.provider'); return {sessionId:'fixture'}; },
    context(id,context,range) { assert.equal(id,1); return view(range?.at); },
    hooks:{async each(name,fn) {
      if (name==='beforeCompact') await fn(input=>{
        assert.ok(input.messages.every(m=>m.stopReason!=='error'));
        if (childMode==='decline') return {kind:'decline'};
      });
    }},
    models:{
      getModel(provider,modelId) {
        assert.deepEqual({provider,modelId},model);
        return {...model,contextWindow:threshold?144:4096,maxTokens:128};
      },
      streamSimple(_,input,options) {
        assert.equal(options.sessionId,'fixture');
        assert.ok(input.messages.every(m=>m.stopReason!=='error'));
        assert.ok(!JSON.stringify(input).includes('errorMessage'));
        packets.push(input.messages);
        const message=terminal;
        return {async *[Symbol.asyncIterator]() {
          yield message.stopReason==='error'?{type:'error',error:message}:{type:'done',message};
        },result:()=>message};
      },
      completeSimple(_,{messages}) {
        modelCalls++;
        assert.ok(!JSON.stringify(messages).includes('context_length_exceeded'));
        return childMode==='failed'?result('error',[],'400'):result('stop',[block(decision)]);
      },
    },
    outcomes(ids) { assert.deepEqual(ids,[20]); return [child.state.outcome]; },
    async commit(write) {
      const state=await write(tx,task);
      if (state!==undefined) task.state=state;
    },
  };
  pi.providerSessionsByRuntime.set(runtime,new Set());
  const worker={...runtime,taskId:20,async commit(write) { child.state=await write(tx,child); }};
  pi.providerSessionsByRuntime.set(worker,new Set());
  const phase=key=>{
    assert.equal(task.state.checkpoint.phase,key);
    return generationTask.phases[key](task,runtime,{});
  };
  async function finishChild(reason) {
    assert.equal(task.state.status,'waiting');
    assert.deepEqual(task.state.on,[20]);
    assert.equal(task.state.policy,'allSettled');
    assert.equal(task.state.checkpoint.compacted,20);
    assert.equal(child.input.reason,reason);
    assert.equal(live.generation,undefined);
    assert.deepEqual(live.compactions,[{taskId:20,trigger:reason,blocking:true,attempt:1}]);
    await childTask.phases.select(child,worker,{});
    if (child.state.status==='running') {
      assert.equal(child.state.checkpoint.phase,'summarize');
      if (childMode==='aborted') await childTask.abort(child,worker,{});
      else await childTask.phases.summarize(child,worker,{});
    }
    assert.equal(live.compactions,undefined);
    const outcome=child.state.outcome;
    const placed=outcome.result?.entryId!==undefined;
    if (placed) {
      assert.equal(journal.at(-1).id,outcome.result.entryId);
      assert.equal(journal.at(-1).data.reason,reason);
    }
    task.state={status:'running',checkpoint:task.state.checkpoint};
    await phase('prepare');
    return {child:outcome.status,placed};
  }

  await phase('prepare');
  if (threshold) await finishChild('threshold');
  if (afterPrepare) selected.compaction=afterPrepare;
  for (const [index,{status,detail}] of failures.entries()) {
    const {attempt,cutoff,compacted}=task.state.checkpoint;
    const before=await view(cutoff);
    const policy=pi.compactionPolicy(settings,model,selected.compaction);
    const cut=pi.selectCut(before,policy.keepRecentTokens)??-1;
    const errorMessage=status+': '+detail;
    terminal=result('error',[],errorMessage);
    const overflow=pi.isContextOverflow(terminal);
    await phase('request');
    assert.equal(journal.at(-1).kind,pi.AssistantEntry.kind);
    assert.equal(journal.at(-1).model[0].errorMessage,errorMessage);
    assert.deepEqual((await view()).messages,before.messages);
    const state=task.state.status;
    if (overflow && compacted!==undefined) {
      // The new policy could advance the cut. A second child still cannot start.
      assert.ok(cut>=0 && policy.enabled);
      assert.equal(state,'terminal');
    }
    let outcome={child:'none',placed:false};
    if (state==='waiting') {
      assert.equal(task.state.checkpoint.overflow,errorMessage);
      outcome=await finishChild('overflow');
      if (task.state.status==='terminal') assert.equal(task.state.outcome.error.message,errorMessage);
      if (outcome.placed && afterPlacement) selected.compaction=afterPlacement;
    } else if (state==='sleeping') {
      assert.equal(task.state.checkpoint.phase,'retry');
      clock=task.state.until;
      await phase('retry');
      await phase('prepare');
    } else assert.equal(state,'terminal');
    const resumed=task.state.checkpoint?.phase==='request';
    const next_attempt=resumed?task.state.checkpoint.attempt:0;
    if (resumed) {
      assert.equal(next_attempt,state==='sleeping'?attempt+1:attempt);
      if (outcome.placed) assert.equal(task.state.checkpoint.compacted,20);
    } else {
      assert.equal(task.state.outcome.status,'failed');
      assert.equal(task.state.outcome.error.detail.reason,'model_error');
      assert.equal(settled[0].status,'unanswered');
      assert.equal(notes[0].kind,'unanswered');
    }
    // Carry effective inputs and observable decisions only. Error bodies
    // and error entries excluded from context stay outside the fixture.
    cases.push({name:label+(failures.length>1?' '+(index+1):''),status,overflow,
      compacted:compacted!==undefined,enabled:policy.enabled,keep_recent_tokens:policy.keepRecentTokens,
      head:!!before.head,entries:before.entries.map((entry,i)=>({id:entry.id,messages:before.contributions[i]})),
      cut,attempt,retry_enabled:settings.retry.enabled,max_retries:settings.retry.maxRetries,
      state,...outcome,resumed,next_attempt});
  }
  if (task.state.status==='running') {
    terminal=result('stop',[block('Confirmed.')]);
    await phase('request');
    assert.equal(task.state.outcome.status,'completed');
    assert.equal(settled[0].status,'done');
    assert.equal(notes[0].kind,'answered');
  }
  if (child) {
    assert.equal(modelCalls,['decline','aborted'].includes(childMode)?0:1);
    if (child.state.outcome.result?.entryId) {
      assert.ok(JSON.stringify(packets.at(-1)).includes(decision));
      assert.ok(!JSON.stringify(packets.at(-1)).includes(history[0]));
    }
  }
  assert.equal(settled.length,1);
}

await run('explicit context error',[failure(400)]);
await run('payload too long',[failure(413,'Prompt is too long')],{keep:1});
await run('retryable status with overflow',[failure(429)]);
await run('disabled retry still compacts',[failure(503)],{retry:{enabled:false}});
await run('declined summary',[failure(503)],{childMode:'decline'});
await run('failed summary',[failure(400)],{childMode:'failed'});
await run('aborted summary',[failure(400)],{childMode:'aborted'});
await run('disabled compaction',[failure(503)],{enabled:false});
await run('one message',[failure(400)],{history:['Where is the shipment?']});
await run('keep all',[failure(429)],{keep:200});
await run('model override enables',[failure(400)],{enabled:false,override:{enabled:true}});
await run('conversation disabled after prepare',[failure(400)],{override:{enabled:true},afterPrepare:{enabled:false}});
await run('after blocking threshold',[failure(400)],{threshold:true,afterPrepare:{keepRecentTokens:1},history:[normal[0].repeat(16),...normal.slice(1)]});
await run('repeated overflow',[failure(400),failure(503)],{afterPlacement:{keepRecentTokens:1}});
await run('overflow on last attempt',[transient,failure(400)],{retry:{maxRetries:1}});
await run('retry budget survives compaction',[failure(400),transient],{retry:{maxRetries:1}});
await run('ordinary overload',[transient]);
await run('exhausted retries',[transient,transient],{retry:{maxRetries:1}});

const path=new URL('../hashish/internal/durable/testdata/pi-overflow-recovery.json',import.meta.url);
const content='{\n  "revision": '+JSON.stringify(revision)+',\n  "cases": [\n    '+
  cases.map(row=>JSON.stringify(row)).join(',\n    ')+'\n  ]\n}\n';
assert.ok(!content.includes('errorMessage'));
if (mode==='--write') writeFileSync(path,content);
else assert.equal(readFileSync(path,'utf8'),content,'Overflow decision fixture changed');
const count=state=>cases.filter(c=>c.state===state).length;
console.log('Overflow recovery:',cases.length,'failures,',count('waiting'),'waiting,',
  count('sleeping'),'retrying,',count('terminal'),'terminal,',cases.filter(c=>c.placed).length,'placed',mode);
