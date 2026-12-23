// Node 24. Drive Durable's request interruption, failed response and retry
// phases with in-memory transactions and a controllable clock. No providers
// or npm packages are required. Only numeric HTTP statuses cross the fixture.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';

const [repo, mode] = process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length !== 4)
  throw Error('Usage: node scripts/vroom-retry-conformance.mjs <pi-repository> --check|--write');
const { revision } = JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json', import.meta.url)));
assert.match(revision,/^[0-9a-f]{40}$/);
function blob(path) {
  return execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',
    revision+':packages/'+path+'.ts'],{encoding:'utf8'});
}
function excerpt(source, marker, end='\n}') {
  const start=source.indexOf(marker);
  const last=source.indexOf(end,start);
  assert.ok(start>=0 && last>start,'Missing pinned source for '+marker);
  return source.slice(start,last+end.length);
}
const harness = name => blob('durable/src/harness/'+name);
const generation=harness('generation'), live=harness('live'), agent=harness('agent');
const session=blob('durable/src/session/session'), ends=harness('run-ends'), usage=harness('usage');
const source=[
  blob('ai/src/utils/retry'),blob('ai/src/utils/overflow'),blob('chord/src/json'),
  'const LiveDoc="pi.live", UsageDoc="pi.usage", AgentDoc="pi.agent", AssistantEntry="pi.assistant";',
  excerpt(session,'let defaultRetention =',';'),
  excerpt(session,'const DEFAULT_PERSIST_WITHIN_MS =',';'),
  excerpt(session,'export function documentRetention('),
  excerpt(session,'export function persistWithin('),
  ...['RETRY','COMPACTION','PROGRESS'].map(key=>excerpt(agent,'export const DEFAULT_'+key+'_POLICY:','\n};')),
  excerpt(agent,'const DEFAULT_CONTEXT_RETENTION_MS =',';'),
  excerpt(agent,'export const DEFAULT_RESTART_LIMIT =',';'),
  excerpt(agent,'function restartLimit('),
  excerpt(agent,'export function resolveSettings('),
  excerpt(harness('compaction'),'export function compactionPolicy('),
  excerpt(live,'export function cutOffTooOften('),
  excerpt(live,'export async function endRun('),
  excerpt(live,'async function settleRun('),
  excerpt(ends,'function transaction('),
  excerpt(ends,'export function conversationTail('),
  excerpt(ends,'export async function noteRunEnd('),
  excerpt(usage,'export async function recordUsage('),
  excerpt(usage,'export function addUsage('),
  ...['prepareFailure','endFailedRun','appendAssistant','interrupted','classify'].map(
    name=>excerpt(generation,'async function '+name+'(')),
  excerpt(generation,'export async function convertPartial('),
  'export { classify }; export const phases={',
  excerpt(generation,'request: async (task, runtime, context) => {','\n\t\t},'),
  excerpt(generation,'retry: async (task, runtime, context) => {','\n\t\t},'),
  '};',
].join('\n');
const js=stripTypeScriptTypes(source,{mode:'strip'});
const pi=await import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));
const defaults=pi.resolveSettings().retry;

// Exercise the actual policy branch, including the handling of an overflow
// when compaction is disabled. A host interruption always charges the current
// attempt, converting its committed partial even when the budget is exhausted.
async function decide(status, attempt, overrides={}, from=1_700_000_000_123) {
  const kind=status===0 ? 'interrupted' : 'http';
  const settings=pi.resolveSettings({retry:overrides,compaction:{enabled:false}});
  const policy=settings.retry;
  const model={provider:'local',modelId:'demo'};
  const message={role:'assistant',provider:model.provider,model:model.modelId,usage:{input:0,output:0}};
  const checkpoint={phase:'request',attempt,model,cutoff:1};
  const live={run:{taskId:1,inputs:[1],first:1,turns:0},generation:{attempt}};
  const docs={'pi.live':live,'pi.usage':{models:{}},'pi.agent':{}};
  const entries=[];
  let now=from, next, settlement, note;
  const tx={
    doc:kind=>docs[kind],
    appendEntry:(kind,id,entry)=>entries.push(...entry.model),
    tail:()=>entries.length+1,
    settleSubmission:(id,outcome)=>{settlement=outcome;},
    note:value=>{note=value.end;},
  };
  const runtime={
    conversationId:1,taskId:1,settings,signal:new AbortController().signal,
    hooks:{each() {}},agent:()=>({}),now:()=>now,
    async commit(write) { next=await write(tx); },
    sleepUntil(until,checkpoint) { next={status:'sleeping',until,checkpoint}; },
  };
  if (kind==='interrupted') {
    live.generation.message={...message,stopReason:'pending',content:[{type:'text',text:'draft'}]};
    await pi.phases.request({state:{checkpoint},restarts:1},runtime,{});
  } else {
    await pi.classify(runtime,checkpoint,{...message,content:[],stopReason:'error',errorMessage:String(status)},{});
  }
  assert.deepEqual(entries.map(m=>m.stopReason),[kind==='interrupted' ? 'aborted' : 'error']);
  const input={kind,status,policy,attempt,from};
  if (next.status==='terminal') {
    assert.equal(next.outcome.status,'failed');
    const reason=next.outcome.error.detail.reason;
    assert.equal(reason,kind==='interrupted' ? 'interrupted' : 'model_error');
    assert.equal(settlement.reason,reason);
    assert.equal(note.reason,reason);
    assert.equal(live.generation,undefined);
    return {...input,delayMs:0,until:0,nextAttempt:0,reason};
  }
  const {until}=next;
  const delayMs=until-from;
  assert.equal(next.status,'sleeping');
  assert.ok(Number.isSafeInteger(until) && delayMs>0);
  assert.deepEqual(next.checkpoint,{phase:'retry',attempt,until});
  assert.equal(live.generation.retry.from,from);
  assert.equal(live.generation.retry.at,until);
  assert.equal(live.generation.message,undefined);
  // Reopen using the saved deadline. One tick early sleeps again. At the
  // deadline the phase advances the attempt exactly once and clears retry.
  const sleeping=structuredClone(next);
  now=until-1;
  next=undefined;
  await pi.phases.retry({state:sleeping},runtime,{});
  assert.deepEqual(next,sleeping);
  now=until;
  await pi.phases.retry({state:next},runtime,{});
  assert.equal(next.status,'running');
  assert.equal(next.checkpoint.phase,'prepare');
  const nextAttempt=next.checkpoint.attempt;
  assert.equal(nextAttempt,attempt+1);
  assert.deepEqual(live.generation,{attempt:nextAttempt});
  assert.equal(settlement,undefined);
  return {...input,delayMs,until,nextAttempt,reason:''};
}

// Numeric status only. Pi's separate error-text heuristics for quotas,
// network failures and other provider messages are outside this comparison.
const http=[];
for (let status=400;status<=599;status++) {
  const row=await decide(status,1);
  http.push({status,retryable:row.nextAttempt!==0});
}
const cases=[];
for (const status of [0,503]) {
  for (let attempt=1;attempt<=defaults.maxRetries+1;attempt++) cases.push(await decide(status,attempt));
  cases.push(await decide(status,1,{enabled:false}));
  cases.push(await decide(status,1,{maxRetries:0}));
  for (let attempt=1;attempt<=4;attempt++) {
    cases.push(await decide(status,attempt,{baseDelayMs:125,maxAgentDelayMs:300},1));
  }
  cases.push(await decide(status,1,{baseDelayMs:600000,maxAgentDelayMs:1}));
  cases.push(await decide(status,8,{maxRetries:8,baseDelayMs:600000,maxAgentDelayMs:600000},
    Number.MAX_SAFE_INTEGER-600000));
}
for (let attempt=1;attempt<=9;attempt++) {
  cases.push(await decide(429,attempt,{maxRetries:8}));
  cases.push(await decide(0,attempt,{maxRetries:8,baseDelayMs:1,maxAgentDelayMs:65}));
}
for (const status of [400,401,403,404,408,413,422,501,505,529]) cases.push(await decide(status,1));

const path=new URL('../hashish/internal/durable/testdata/pi-retry.json',import.meta.url);
const content=JSON.stringify({revision,defaults,http,cases},null,2)+'\n';
if (mode==='--write') writeFileSync(path,content);
else assert.equal(readFileSync(path,'utf8'),content,'Durable retry oracle changed');
console.log('Durable retries:',http.length,'HTTP statuses and',cases.length,'decisions',mode);
