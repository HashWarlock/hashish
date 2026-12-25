// Run the pinned CompactionTask with a simulated transaction, model and clock.
// No network, live sessions, external packages or provider text in the fixture.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo,mode]=process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length!==4)
  throw Error('Usage: node scripts/vroom-summary-retry-conformance.mjs <pi-repository> --check|--write');
const {revision}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[0-9a-f]{40}$/);
const blob=file=>execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',
  revision+':packages/'+file+'.ts'],{encoding:'utf8'});
function excerpt(text,from,until) {
  const start=text.indexOf(from), end=until?text.indexOf(until,start):text.length;
  assert.ok(start>=0 && end>start,'Missing pinned declaration '+from);
  return text.slice(start,end);
}
const harness=file=>blob('durable/src/harness/'+file);
const live=harness('live');
const js=stripTypeScriptTypes([
  blob('ai/src/utils/retry'),blob('chord/src/json'),blob('durable/src/ids'),blob('durable/src/entries'),
  excerpt(blob('durable/src/tasks'),'export function defineTask'),
  'const LiveDoc="pi.live", UsageDoc="pi.usage", ProviderDoc="pi.provider";',
  excerpt(harness('agent'),'export const DEFAULT_RETRY_POLICY','export const DEFAULT_COMPACTION_POLICY'),
  excerpt(harness('context'),'export function orderToolResults'),
  excerpt(harness('provider'),'export const providerSessionsByRuntime'),
  excerpt(harness('usage'),'export async function recordUsage'),
  ...['cutOffTooOften','cutOffCount','addCompactionStatus','compactionStatus','removeCompactionStatus',
    'failCompactionStatus'].map(name=>excerpt(live,'export function '+name+'(','\n}')+'\n}'),
  excerpt(harness('compaction'),'const TOOL_RESULT_MAX_CHARS'),
  'export {summaryText};',
].join('\n'),{mode:'strip'});
assert.doesNotMatch(js,/^import\s/m);
const pi=await import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));
const {phases,abort}=pi.CompactionTask.definition;
const defaults=pi.DEFAULT_RETRY_POLICY;
const from=1_700_000_000_123;
const text=value=>({type:'text',text:value});
const failed=(status,limited=false)=>({stopReason:'error',content:[],
  errorMessage:String(status)+(limited?': Monthly usage limit reached':'')});

// Start at the exact checkpoint that select hands to summarize. Keep the
// request pinned across sleeps, including the cut and deferred option.
function runner(attempt=1,policy=defaults,start=from) {
  const model={provider:'local',modelId:'demo'};
  const request={attempt,model,thinkingLevel:'off',streamOptions:{deferred:true},maxTokens:512,tail:2,firstKept:2};
  const task={input:{reason:'manual',instructions:'Decisions'},owner:1,
    state:{status:'running',checkpoint:{phase:'summarize',...request}}};
  const live={}, ledger={models:{},tools:{}}, entries=[], controller=new AbortController();
  pi.addCompactionStatus(live,{taskId:2,trigger:'manual',blocking:true,attempt});
  let now=start, reply, interrupt=false, calls=0;
  const tx={
    doc(kind) {
      assert.ok(['pi.live','pi.usage'].includes(kind));
      return kind==='pi.live'?live:ledger;
    },
    appendEntry(id,entry) {
      assert.equal(id,1);
      entries.push(entry);
      return {id:3};
    },
  };
  const runtime={
    conversationId:1,taskId:2,settings:{retry:policy,restartLimit:3},signal:controller.signal,now:()=>now,
    snapshot(kind) { assert.equal(kind,'pi.provider'); return {sessionId:'test'}; },
    context(id,context,range) {
      assert.equal(id,1);
      assert.deepEqual(range,{at:2});
      return {entries:[{id:1},{id:2}],contributions:[
        [{role:'user',content:'Reviewed prefix'}],[{role:'user',content:'Retained tail'}],
      ]};
    },
    models:{
      getModel(provider,modelId) { assert.deepEqual({provider,modelId},model); return model; },
      completeSimple(selected,{messages},options) {
        calls++;
        assert.deepEqual(selected,model);
        assert.equal(options.deferred,undefined);
        assert.equal(options.maxTokens,512);
        assert.equal(options.sessionId,'test');
        const prompt=messages[1].content[0].text;
        assert.ok(prompt.includes('Reviewed prefix') && !prompt.includes('Retained tail'));
        assert.ok(prompt.endsWith('Additional focus: Decisions'));
        if (interrupt) controller.abort();
        return {role:'assistant',provider:'local',model:'demo',...reply,
          usage:{input:4,output:1,cacheRead:0,cacheWrite:0,totalTokens:5,
            cost:{input:0,output:0,cacheRead:0,cacheWrite:0,total:0}}};
      },
    },
    async commit(write) { task.state=await write(tx,task); },
    sleepUntil(until,checkpoint) { task.state={status:'sleeping',checkpoint,until}; },
  };
  pi.providerSessionsByRuntime.set(runtime,new Set());
  return {
    async summarize(response,abortInFlight=false) {
      reply=response;
      interrupt=abortInFlight;
      const run=phases.summarize(task,runtime,{});
      if (abortInFlight) {
        await assert.rejects(run,{name:'AbortError'});
        assert.deepEqual(ledger.models,{});
      } else {
        await run;
        assert.equal(ledger.models['local/demo'].totalTokens,5*calls);
      }
      if (task.state.status==='terminal') {
        assert.equal(live.compactions,undefined);
        if (task.state.outcome.status==='failed') {
          assert.equal(task.state.outcome.error.detail.reason,'model_error');
          assert.equal(live.compactionFailure.taskId,2);
          assert.equal(entries.length,0);
        }
      }
      return task.state;
    },
    async wake() {
      const sleeping=structuredClone(task.state), {until}=sleeping;
      assert.equal(sleeping.status,'sleeping');
      assert.deepEqual(sleeping.checkpoint,{phase:'retry',...request,until});
      assert.ok(Number.isSafeInteger(until) && until>start);
      const status=pi.compactionStatus(live,2);
      assert.equal(status.retry.from,start);
      assert.equal(status.retry.at,until);
      now=until-1;
      await phases.retry(task,runtime,{});
      assert.deepEqual(task.state,sleeping);
      const early=task.state.status;
      now=until;
      await phases.retry(task,runtime,{});
      assert.equal(task.state.status,'running');
      assert.deepEqual(task.state.checkpoint,{...request,phase:'summarize',attempt:attempt+1});
      assert.equal(status.retry,undefined);
      assert.equal(status.attempt,attempt+1);
      assert.equal(calls,1);
      return {early,due:task.state.status,nextAttempt:task.state.checkpoint.attempt};
    },
    async cancel() {
      const before=task.state.checkpoint.phase;
      await abort(task,runtime,{});
      assert.equal(task.state.status,'terminal');
      assert.equal(task.state.outcome.status,'aborted');
      assert.equal(live.compactions,undefined);
      assert.equal(live.compactionFailure,undefined);
      assert.equal(entries.length,0);
      return {before,outcome:task.state.outcome.status,calls};
    },
    entries,
  };
}

async function decide(status,attempt,change={},start=from,limited=false) {
  const policy={...defaults,...change};
  const run=runner(attempt,policy,start);
  const state=await run.summarize(failed(status,limited));
  const input={status,limited,attempt,policy,from:start};
  if (state.status==='terminal') {
    assert.equal(state.outcome.status,'failed');
    return {...input,until:0};
  }
  return {...input,until:state.until,...await run.wake()};
}

const http=[];
for (let status=400;status<=599;status++) {
  const row=await decide(status,1);
  http.push({status,until:row.until});
}
const cases=[];
for (const status of [429,503]) {
  for (let attempt=1;attempt<=defaults.maxRetries+1;attempt++) cases.push(await decide(status,attempt));
  cases.push(await decide(status,1,{enabled:false}),await decide(status,1,{maxRetries:0}),
    await decide(status,1,{},from,true),await decide(status,1,{baseDelayMs:600000,maxAgentDelayMs:1},1));
  for (let attempt=1;attempt<=9;attempt++)
    cases.push(await decide(status,attempt,{maxRetries:8,baseDelayMs:125,maxAgentDelayMs:300},1));
}
cases.push(await decide(500,8,{maxRetries:8,baseDelayMs:600000,maxAgentDelayMs:600000},
  Number.MAX_SAFE_INTEGER-600000));
for (const status of [400,401,403,408,413,422,501,505,529]) cases.push(await decide(status,1));

const cancellations=[];
for (const stage of ['before','inFlight','waiting']) {
  const run=runner();
  if (stage==='inFlight') await run.summarize({stopReason:'stop',content:[text('Late answer')]},true);
  if (stage==='waiting') await run.summarize(failed(503));
  cancellations.push({stage,...await run.cancel()});
}

const outcomes=[];
for (const [stopReason,content] of [
  ['stop',[text('  Shipment'),text('ready 🚚  ')]],
  ['stop',[text(' \t ')]],
  ['stop',[text('Ignored'),{type:'toolCall',id:'x',name:'lookup',arguments:{}}]],
  ['length',[text('Incomplete')]],['aborted',[]],
]) {
  const run=runner();
  await run.summarize(failed(503));
  await run.wake();
  const reply={role:'assistant',stopReason,content};
  const state=await run.summarize(reply);
  assert.equal(state.status,'terminal');
  const summary=pi.summaryText(reply)??'';
  if (state.outcome.status==='completed') {
    assert.ok(summary);
    assert.equal(run.entries.length,1);
    assert.equal(run.entries[0].head,2);
    assert.ok(run.entries[0].model[0].content[0].text.includes(summary));
  } else {
    assert.equal(state.outcome.status,'failed');
    assert.equal(summary,'');
  }
  outcomes.push({reply,outcome:state.outcome.status,summary});
}

const path=new URL('../hashish/internal/durable/testdata/pi-summary-retry.json',import.meta.url);
const rows={revision,defaults,from,http,cases,cancellations,outcomes};
const fields=Object.entries(rows).map(([key,value])=>'  '+JSON.stringify(key)+': '+
  (Array.isArray(value)?'[\n    '+value.map(row=>JSON.stringify(row)).join(',\n    ')+'\n  ]':JSON.stringify(value)));
const content='{\n'+fields.join(',\n')+'\n}\n';
if (mode==='--write') writeFileSync(path,content);
else assert.equal(readFileSync(path,'utf8'),content,'Durable summary retry fixture changed');
console.log('Summary retry:',http.length,'statuses,',cases.length,'policies and times,',
  cases.filter(c=>c.until).length,'scheduled cases,',cancellations.length,'aborts,',outcomes.length,'retry outcomes',mode);
