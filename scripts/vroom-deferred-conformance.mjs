// Node 24. Run the pinned Durable phases with a simulated provider, clock and
// transactions. Reopen saved checkpoints across every sleep and interruption.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';

const [repo,mode]=process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length!==4)
  throw Error('Usage: node scripts/vroom-deferred-conformance.mjs <pi-repository> --check|--write');
const {revision}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[0-9a-f]{40}$/);
function blob(file) {
  return execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',
    revision+':packages/'+file+'.ts'],{encoding:'utf8'});
}
function excerpt(source,marker,end='\n}') {
  const start=source.indexOf(marker), last=source.indexOf(end,start);
  assert.ok(start>=0 && last>start,'Missing pinned declaration '+marker);
  return source.slice(start,last+end.length);
}
const harness=name=>blob('durable/src/harness/'+name);
const generation=harness('generation'), agent=harness('agent'), inbox=harness('inbox');
const live=harness('live'), ends=harness('run-ends'), session=blob('durable/src/session/session');
const source=[
  blob('ai/src/utils/retry'),blob('ai/src/utils/overflow'),blob('chord/src/json'),
  'const AgentDoc="pi.agent", LiveDoc="pi.live", InboxDoc="pi.inbox", UsageDoc="pi.usage";',
  'const AssistantEntry="pi.assistant", GenerationTask={definition:{name:"pi.generation"}};',
  excerpt(session,'let defaultRetention =',';'),
  excerpt(session,'const DEFAULT_PERSIST_WITHIN_MS =',';'),
  excerpt(session,'export function documentRetention('),
  excerpt(session,'export function persistWithin('),
  ...['RETRY','COMPACTION','PROGRESS'].map(key=>excerpt(agent,'export const DEFAULT_'+key+'_POLICY:','\n};')),
  excerpt(agent,'const DEFAULT_CONTEXT_RETENTION_MS =',';'),
  excerpt(agent,'export const DEFAULT_RESTART_LIMIT =',';'),
  excerpt(agent,'function restartLimit('),
  excerpt(agent,'export function resolveSettings('),
  excerpt(agent,'export function agentHooks('),
  excerpt(inbox,'export async function prepareBoundary('),
  excerpt(inbox,'export async function applyBoundary('),
  excerpt(inbox,'export function hasQueuedReset('),
  excerpt(harness('usage'),'export async function recordUsage('),
  excerpt(live,'export function cutOffTooOften('),
  excerpt(live,'export function answerOf<'),
  excerpt(live,'export async function endRun('),
  excerpt(live,'async function settleRun('),
  excerpt(ends,'function transaction('),
  excerpt(ends,'export function conversationTail('),
  excerpt(ends,'export async function noteRunEnd('),
  excerpt(generation,'const DEFAULT_POLL_AFTER_MS =',';'),
  excerpt(generation,'function deferredOf('),
  excerpt(generation,'function takesContinuation('),
  excerpt(generation,'export function plainAnswer('),
  excerpt(generation,'export function checkpointAnswer('),
  excerpt(generation,'export async function convertPartial('),
  ...['classify','answer','concludeAnswer','asksAfterRun','appendAssistant','interrupted',
      'cancelDeferred','prepareFailure','endFailedRun','failNoModel'].map(name=>excerpt(generation,'async function '+name+'(')),
  'export {classify,DEFAULT_POLL_AFTER_MS}; export const phases={',
  excerpt(generation,'poll: async (task, runtime, context) => {','\n\t\t},'),
  excerpt(generation,'retry: async (task, runtime, context) => {','\n\t\t},'),
  excerpt(generation,'abort: async (task, runtime, context) => {','\n\t},'),
  '};',
].join('\n');
const js=stripTypeScriptTypes(source,{mode:'strip'});
assert.doesNotMatch(js,/^import\s/m);
const pi=await import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));
const defaultPollMs=pi.DEFAULT_POLL_AFTER_MS;
const model={provider:'local',modelId:'demo'};
const handle={...model,api:'faux',id:'fixture',data:{part:1}};
const choice={model,cutoff:1,thinkingLevel:'low'};
const message={
  role:'assistant',provider:model.provider,model:model.modelId,timestamp:123,
  usage:{input:1,cacheRead:0,output:1,cacheWrite:0,totalTokens:2,
    cost:{input:0,cacheRead:0,output:0,cacheWrite:0,total:0}},
};
function simulation(now,attempt,retry={},provider='available',binding=model) {
  const live={run:{taskId:1,inputs:[1],first:1,turns:0},generation:{attempt}};
  const docs={'pi.live':live,'pi.inbox':{items:[]},'pi.agent':{extensions:[]},'pi.usage':{models:{},tools:{}}};
  const entries=[], settlements=[], notes=[], fetches=[], cancellations=[], reports=[];
  const tx={
    doc:kind=>docs[kind],latestHeadMarker:()=>undefined,tail:()=>entries.length+1,
    appendEntry(kind,id,draft) {
      const entry={kind,id:entries.length+2,...structuredClone(draft)};
      entries.push(entry);
      return entry;
    },
    settleSubmission:(id,outcome)=>settlements.push({id,...outcome}),
    note:value=>notes.push(value.end),
  };
  const failure=new Error('Synthetic cancellation failure');
  const state={now,live,entries,settlements,notes,fetches,cancellations,reports};
  const runtime={
    conversationId:1,taskId:1,signal:new AbortController().signal,now:()=>state.now,
    settings:pi.resolveSettings({retry,compaction:{enabled:false}}),
    agent:()=>docs['pi.agent'],hooks:{each() {}},
    async commit(write) { state.next=await write(tx); },
    sleepUntil(until,checkpoint) { state.next={status:'sleeping',until,checkpoint}; },
    models:{
      getModel(name,id) {
        assert.deepEqual({provider:name,modelId:id},binding);
        return provider==='missing' ? undefined : binding;
      },
      async fetchDeferred(ref,token) {
        assert.deepEqual(ref,binding);
        fetches.push(structuredClone(token));
        return state.respond();
      },
      async cancelDeferred(ref,token) {
        assert.deepEqual(ref,binding);
        cancellations.push(structuredClone(token));
        if (provider==='throws') throw failure;
      },
    },
    report(error,info) {
      assert.equal(error,failure);
      assert.deepEqual(info,{kind:'host',callback:'models'});
      reports.push(info);
    },
  };
  state.runtime=runtime;
  // Reconstruct the task from only its serialized checkpoint.
  state.run=async (phase,restarts)=>{
    const task={state:JSON.parse(JSON.stringify(state.next)),restarts};
    state.next=undefined;
    await pi.phases[phase](task,runtime,{});
    assert.ok(state.next);
  };
  return state;
}

async function schedule(s,attempt,delay,previous=0) {
  const token={...handle,...(delay===-1 ? {} : {pollAfterMs:delay})};
  const pending={...message,stopReason:'deferred',content:[],deferred:token};
  const request={...choice,attempt,compacted:1};
  if (previous===0) {
    await pi.classify(s.runtime,request,pending,{});
  } else {
    // The old deadline was reached on the host that started this fetch.
    // A different clock can govern the reply, including a backwards jump.
    const now=s.now;
    s.now=previous;
    s.live.generation.deferred={pollAt:previous};
    s.next={status:'sleeping',until:previous,checkpoint:{phase:'poll',...request,handle,pollAt:previous}};
    s.respond=()=>{ s.now=now; return pending; };
    await s.run('poll');
    assert.deepEqual(s.fetches,[handle]);
  }
  const pollAt=s.next.until;
  assert.ok(Number.isSafeInteger(pollAt) && pollAt>previous);
  assert.deepEqual(s.next,{status:'sleeping',until:pollAt,
    checkpoint:{phase:'poll',...request,handle:token,pollAt}});
  assert.deepEqual(s.live.generation,{attempt,deferred:{pollAt}});
  assert.deepEqual([s.entries,s.settlements,s.notes,s.cancellations],[[],[],[],[]]);
  return pollAt;
}

async function early(s,phase) {
  const before=structuredClone(s.next);
  s.now=before.until-1;
  await s.run(phase);
  assert.deepEqual(s.next,before);
}
async function answer(s) {
  const {pollAt,handle:token}=s.next.checkpoint;
  const before=s.fetches.length;
  s.now=pollAt;
  s.respond=()=>({...message,stopReason:'stop',content:[{type:'text',text:'Ready.'}]});
  await s.run('poll');
  assert.deepEqual(s.fetches.slice(before),[token]);
  assert.deepEqual(s.next,{status:'terminal',outcome:{status:'completed',result:{entryId:2}}});
  assert.deepEqual(s.settlements,[{id:1,status:'done',answer:2}]);
  assert.deepEqual(s.entries.map(e=>e.model[0].stopReason),['stop']);
  assert.deepEqual(s.live,{});
  assert.deepEqual(s.cancellations,[]);
  return s.fetches.length-before;
}

const cases=[], interruptions=[], cancellations=[];
const epoch=1_700_000_000_123, max=Number.MAX_SAFE_INTEGER;
async function check(now,previous,delay,attempt) {
  const s=simulation(now,attempt);
  const pollAt=await schedule(s,attempt,delay,previous);
  const before=s.fetches.length;
  await early(s,'poll');
  const earlyFetches=s.fetches.length-before;
  assert.equal(earlyFetches,0);
  const dueFetches=await answer(s);
  cases.push({now,previous,delay,pollAt,attempt,earlyFetches,dueFetches});
}
// A missing hint is encoded as -1. Zero is a provider request to poll
// immediately. The previous deadline is 0 only for a new request.
for (const delay of [-1,0,1,25,4999,5000,5001,60000,599999,600000]) {
  for (const previous of [0,epoch-1000,epoch,epoch+1,epoch+700000]) {
    await check(epoch,previous,delay,1+cases.length%3);
  }
}
await check(1,0,1,1);
await check(max-defaultPollMs,0,-1,2);
await check(max,0,0,3);
await check(max-600000,0,600000,1);
await check(max-1,max-1,0,2);
await check(max-1,max-1,1,3);

async function interrupt(now,pollAt,attempt,retry={}) {
  const s=simulation(pollAt,attempt,retry);
  const policy=s.runtime.settings.retry;
  await schedule(s,attempt,0);
  const {handle:token}=s.next.checkpoint;
  s.now=now;
  await s.run('poll',1);
  assert.deepEqual(s.fetches,[]);
  const row={now,pollAt,attempt,policy};
  if (s.next.status==='terminal') {
    const {reason}=s.next.outcome.error.detail;
    assert.equal(s.next.outcome.status,'failed');
    assert.equal(reason,'interrupted');
    assert.equal(s.settlements[0].reason,reason);
    assert.equal(s.notes[0].reason,reason);
    assert.equal(s.live.generation,undefined);
    assert.deepEqual(s.cancellations,[token]);
    interruptions.push({...row,until:0,nextAttempt:0,resumedAt:0,sameHandle:false,cancelled:true,reason});
    return;
  }
  const {until}=s.next;
  assert.ok(Number.isSafeInteger(until) && until>now);
  assert.deepEqual(s.next,{status:'sleeping',until,checkpoint:{
    phase:'retry',attempt,compacted:1,until,poll:{...choice,handle:token},
  }});
  assert.equal(s.live.generation.retry.from,now);
  assert.equal(s.live.generation.retry.at,until);
  await early(s,'retry');
  s.now=until;
  await s.run('retry');
  const {attempt:nextAttempt,pollAt:resumedAt}=s.next.checkpoint;
  assert.deepEqual(s.next,{status:'running',checkpoint:{
    phase:'poll',attempt:attempt+1,compacted:1,...choice,handle:token,pollAt:until,
  }});
  assert.deepEqual(s.live.generation,{attempt:nextAttempt,deferred:{pollAt:resumedAt}});
  assert.deepEqual(s.fetches,[]);
  await answer(s);
  assert.deepEqual(s.fetches,[token]);
  interruptions.push({...row,until,nextAttempt,resumedAt,sameHandle:true,cancelled:false,reason:''});
}

for (const now of [epoch-10000,epoch,epoch+10000]) {
  for (let attempt=1;attempt<=4;attempt++) await interrupt(now,epoch,attempt);
  await interrupt(now,epoch,1,{enabled:false});
  await interrupt(now,epoch,1,{maxRetries:0});
}
for (let attempt=1;attempt<=9;attempt++)
  await interrupt(1,1,attempt,{maxRetries:8,baseDelayMs:1,maxAgentDelayMs:65});
await interrupt(max-600000,max-600000,8,{maxRetries:8,baseDelayMs:600000,maxAgentDelayMs:600000});

// Pi invokes an optional provider cancellation callback. These observations
// are separate from Vroom's local cancellation and stale lease rejection.
for (const phase of ['poll','retry']) {
  for (const provider of ['available','missing','throws']) {
    const s=simulation(epoch,1,{},provider);
    await schedule(s,1,-1);
    if (phase==='retry') {
      s.now=s.next.until;
      await s.run('poll',1);
    }
    assert.equal(s.next.checkpoint.phase,phase);
    await s.run('abort');
    assert.deepEqual(s.next,{status:'terminal',outcome:{status:'aborted'}});
    assert.deepEqual(s.cancellations,provider==='missing' ? [] : [handle]);
    assert.equal(s.reports.length,provider==='throws' ? 1 : 0);
    assert.deepEqual([s.fetches,s.entries],[[],[]]);
    assert.equal(s.live.generation,undefined);
    const {reason}=s.settlements[0];
    assert.equal(reason,'aborted');
    assert.equal(s.notes[0].reason,reason);
    cancellations.push({phase,provider,calls:s.cancellations.length,reports:s.reports.length,reason});
  }
}
// Two providers offer the same model. Reopen with a fresh runtime at the
// retry boundary. A missing model must never cause a call to the other one.
const bindings=[];
for (const provider of ['lake','hill']) {
  const ref={provider,modelId:'demo.wait'};
  const token={...handle,...ref,id:provider+'-job',pollAfterMs:0,expiresAt:4102444800000,
    data:{layout:provider==='lake'?'array':'object',row:7,columns:['text','units'],flags:[false,null],
      marker:'line\n"quoted" / 試'}};
  const response={...message,provider,model:ref.modelId};
  const original=simulation(epoch,1,{},'available',ref);
  await pi.classify(original.runtime,{...choice,model:ref,attempt:1,compacted:1},
    {...response,stopReason:'deferred',content:[],deferred:token},{});
  await original.run('poll',1);
  assert.equal(original.next.checkpoint.phase,'retry');
  assert.deepEqual(original.fetches,[]);
  for (const available of [false,true]) {
    const s=simulation(original.next.until,1,{},available?'available':'missing',ref);
    s.next=structuredClone(original.next);
    Object.assign(s.live,structuredClone(original.live));
    await s.run('retry');
    const {model:choiceAtRestart,attempt,handle:reopened}=s.next.checkpoint;
    assert.deepEqual(choiceAtRestart,ref);
    assert.deepEqual(reopened,token);
    assert.equal(attempt,2);
    s.respond=()=>({...response,stopReason:'stop',content:[{type:'text',text:'Ready.'}]});
    await s.run('poll');
    assert.deepEqual(s.fetches,available?[token]:[]);
    assert.equal(s.entries.length,available?1:0);
    const {status,error}=s.next.outcome;
    assert.equal(status,available?'completed':'failed');
    const reason=error?.detail.reason ?? '';
    assert.equal(reason,available?'':'no_model');
    bindings.push({...ref,available,attempt,fetches:s.fetches.length,status,reason,
      api:reopened.api,expiresAt:reopened.expiresAt,data:reopened.data});
  }
}
for (const rows of [cases,interruptions,cancellations,bindings])
  assert.equal(new Set(rows.map(row=>JSON.stringify(row))).size,rows.length);
const target=new URL('../hashish/internal/durable/testdata/pi-deferred.json',import.meta.url);
const content=JSON.stringify({revision,defaultPollMs,cases,interruptions,cancellations,bindings},null,2)+'\n';
if (mode==='--write') writeFileSync(target,content);
else assert.equal(readFileSync(target,'utf8'),content,'Durable deferred oracle changed');
console.log('Durable deferred',cases.length,'poll schedules,',interruptions.length,'interruptions,',
  cancellations.length,'Pi cancellations,',bindings.length,'provider restarts',mode);
