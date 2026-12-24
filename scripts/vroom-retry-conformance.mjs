// Node 24. Drive Durable's request interruption, failed response and retry
// phases with in-memory transactions and a controllable clock. No providers
// or npm packages are required. All provider responses are synthetic.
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
async function decide(status, attempt, overrides={}, {from=1_700_000_000_123,body=''}={}) {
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
  const input={kind,status,policy,attempt,from};
  if (kind==='interrupted') {
    live.generation.message={...message,stopReason:'pending',content:[{type:'text',text:'draft'}]};
    await pi.phases.request({state:{checkpoint},restarts:1},runtime,{});
  } else {
    const errorMessage=body ? status+': '+body : String(status);
    const failed={...message,content:[],stopReason:'error',errorMessage};
    if (body) {
      input.overflow=pi.isContextOverflow(failed);
      input.retryable=pi.isRetryableAssistantError(failed);
    }
    await pi.classify(runtime,checkpoint,failed,{});
  }
  assert.deepEqual(entries.map(m=>m.stopReason),[kind==='interrupted' ? 'aborted' : 'error']);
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

// Keep the numeric baseline independent of provider diagnostics.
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
    cases.push(await decide(status,attempt,{baseDelayMs:125,maxAgentDelayMs:300},{from:1}));
  }
  cases.push(await decide(status,1,{baseDelayMs:600000,maxAgentDelayMs:1}));
  cases.push(await decide(status,8,{maxRetries:8,baseDelayMs:600000,maxAgentDelayMs:600000},
    {from:Number.MAX_SAFE_INTEGER-600000}));
}
for (let attempt=1;attempt<=9;attempt++) {
  cases.push(await decide(429,attempt,{maxRetries:8}));
  cases.push(await decide(0,attempt,{maxRetries:8,baseDelayMs:1,maxAgentDelayMs:65}));
}
for (const status of [400,401,403,404,408,413,422,501,505,529]) cases.push(await decide(status,1));

// A first attempt with the default budget would retry every status here.
// Compare the same status with a JSON body. Verify that each veto comes
// from the intended classifier and that the other one permits a retry.
async function providerCase(status,error,kind) {
  assert.equal(http[status-400].retryable,true);
  const body=JSON.stringify({error},null,error.code===1308 ? 2 : 0);
  const row=await decide(status,1,{},{body});
  const limited=row.reason==='model_error';
  assert.equal(row.overflow,kind==='overflow' && limited,body);
  assert.equal(row.retryable,!(kind==='limit' && limited),body);
  return {status,body,limited};
}

const limits=[];
for (const [status,error] of [
  [429,{type:'GoUsageLimitError',message:'Too many requests'}],
  [429,{type:'FreeUsageLimitError',message:'Please retry your request'}],
  [500,'Monthly usage limit reached'],
  [502,'Enable available balance to continue'],
  [429,{code:'insufficient_quota',message:'Rate limit exceeded'}],
  [503,'Out of budget. Provider temporarily unavailable.'],
  [504,{type:'api_error',message:'Monthly quota exceeded'}],
  [520,'BiLLiNg is disabled'],
  [429,{code:'subscription_sharing_usage_limit_exceeded',message:'Usage limit reached'}],
  [429,{code:'subscription_sharing_workplace_individual_usage_limit_exceeded'}],
  [429,{code:1308,message:'Rate limit exceeded'}],
  [429,{code:'1308',message:'Try your request again'}],
  [524,"You've reached your monthly Google AI Ultra allowance"],
  [525,"Reached today's shared request limit"],
  [429,'Monthly Google AI Ultra allowance reached'],
  [429,'This model is not available on the Google AI Ultra plan'],
  [429,{type:'INSUFFICIENT_QUOTA',message:'Server busy'}],
  [429,'Rate limit exceeded. REACHED YOUR MONTHLY limit.'],
  // Ordinary throttles and near misses must preserve scheduled retries.
  [429,'Too many requests'],
  [429,{type:'rate_limit_error',message:'Rate limit exceeded'}],
  [429,{code:13080}],
  [429,{code:'13081'}],
  [429,{code:11308}],
  [429,'Request 1308 is queued'],
  [500,{code:'subscription_sharing_usage_unavailable'}],
  [502,{code:'subscription_sharing_user_unavailable'}],
  [503,{type:'api_error',message:'Temporarily unavailable'}],
  [504,'Monthly usage report delayed'],
  [520,'Quota temporarily unavailable'],
  [524,'Reached your hourly request limit'],
  [525,'Google AI Ultra allowance check timed out'],
  [429,"Reached today's peak throughput"],
  [429,'BİLLİNG unavailable'], // /i without /u does not fold U+0130 to ASCII i.
]) {
  limits.push(await providerCase(status,error,'limit'));
}

// With compaction disabled, context overflow must end a run even when
// the bare status and provider retry classifier both allow another call.
const overflow=[];
for (const [status,error] of [
  // One example for each applicable pattern in ai/src/utils/overflow.ts.
  [429,'Prompt is too long: 213462 tokens > 200000 maximum'],
  [500,'Prompt exceeds max length'],
  [502,{type:'request_too_large',message:'Request exceeds the maximum size'}],
  [503,'Upstream request failed: decoded body exceeds 50331648 bytes'],
  [504,'Input is too long for requested model'],
  [520,'Your input exceeds the context window of this model'],
  [524,"Input exceeds the model's maximum context length of 131,072 tokens"],
  [525,'Context window exceeded for this call'],
  [429,'The input token count (1196265) exceeds the maximum allowed (1048575)'],
  [500,"This model's maximum prompt length is 131072"],
  [502,'Please reduce the length of the messages or completion'],
  [503,"This endpoint's maximum context length is 4096 tokens"],
  [504,'Input length 23000 exceeds the maximum allowed input length of 20,000 tokens'],
  [520,"The input (8193 tokens) is longer than the model's context length (8192 tokens)"],
  [524,'Prompt token count of 100 exceeds the limit of 99'],
  [525,'The request exceeds the available context size, try increasing it'],
  [429,'Tokens to keep from the initial prompt is greater than the context length'],
  [500,'Invalid params, context window exceeds limit'],
  [502,'Your request exceeded model token limit: 100'],
  [503,'Prompt contains 901 tokens, too large for model with 900 maximum context length'],
  [504,'Prompt has 10,241 tokens, but the configured context size is 10,240 tokens'],
  [520,{code:'model_context_window_exceeded'}],
  [524,'Prompt too long; exceeded max context length'],
  [525,'Range of input length should be [1, 65536]'],
  [429,{code:'context_length_exceeded'}],
  [429,'Too many tokens'],
  [429,'Token limit exceeded'],
  // Alternative spellings, numeric formats and token boundaries.
  [500,'PROMPT TOO LONG'],
  [502,'[REQUEST_TOO_LARGE]'],
  [503,'Size exceeds maximum context length of 1 token'],
  [504,"Input exceeds model's maximum context length (262144)"],
  [520,'Input exceeds the models maximum context length(32,768)'],
  [524,'Input exceeds maximum context length   (4,096)'],
  [525,'Input exceeds maximum allowed input length of 1 token'],
  [429,'Input (42 tokens) is longer than the models context length (32 tokens)'],
  [500,'Prompt has 2 tokens, but the configured context size is 1 token'],
  [502,'Context length exceeded'],
  [503,'Context_length exceeded'],
  [504,{type:'rate_limit_error',message:'Too many tokens'}],
  [520,'Too many tokens. Please retry your request.'],
  // Throttling exclusions, then controls for similar but unrelated text.
  [429,'Too many requests: too many tokens in the last minute'],
  [500,'Too many tokens. RATE LIMIT reached'],
  [502,{code:'context_length_exceeded',message:'Rate limit exceeded'}],
  [503,{message:'Prompt too long. TOO MANY REQUESTS.'}],
  [504,'request_too_large_v2'],
  [520,'xrequest_too_large'],
  [524,'request_too_larger'],
  [525,'1request_too_large'],
  [429,'request_too_large0'],
  [503,'request_too_largeK'], // The Kelvin sign stays outside [a-z0-9_].
  [504,'Input exceeds the maximum context length\u00a0(32,768)'],
  [525,'Input token count\u2028exceeds the maximum'],
  [500,'_request_too_large'],
  [502,'Gateway reported 413 status code (no body)'],
  [503,'Decoded body exceeds 1,024 bytes'],
  [504,'Input token count is temporarily unavailable'],
  [520,'Exceeds the maximum input token count'],
  [524,'Exceeds the maximum context length of tokens'],
  [525,'Exceeds maximum context length (32768'],
  [429,'Maximum context length is 4,096 tokens'],
  [500,'Exceeds maximum allowed input length of 500 bytes'],
  [502,'Prompt has 2 tokens, but the configured context size is unknown'],
  [503,'Too large for model with variable maximum context length'],
  [504,'Exceeds the limit of requests per minute'],
  [520,'Input (20 tokens) is longer than the model context length (10 tokens)'],
  [524,'Context-length-exceeded'],
  [525,'Maximum prompt length is unknown'],
]) {
  overflow.push(await providerCase(status,error,'overflow'));
}
// Only the anchored HTTP 413 rule is inapplicable to these statuses.
const uncovered=pi.getOverflowPatterns().filter(pattern=>!overflow.some(
  row=>row.limited && pattern.test(row.status+': '+row.body)));
assert.equal(uncovered.length,1);
assert.ok(uncovered[0].test('413: {}'));

const path=new URL('../hashish/internal/durable/testdata/pi-retry.json',import.meta.url);
const content=JSON.stringify({revision,defaults,http,cases,limits,overflow},null,2)+'\n';
if (mode==='--write') writeFileSync(path,content);
else assert.equal(readFileSync(path,'utf8'),content,'Durable retry oracle changed');
console.log('Durable retries:',http.length,'HTTP statuses,',cases.length,'decisions,',
  limits.length,'provider limit cases,',overflow.length,'context overflow cases',mode);
