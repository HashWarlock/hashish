// Node 24. Classify successful assistant turns in Pi Durable with no selected
// hooks or queued inputs. The in-memory transaction has no provider or timer.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';

const [repo,mode]=process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length!==4)
  throw Error('Usage: node scripts/vroom-completion-conformance.mjs <pi-repository> --check|--write');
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
const generation=harness('generation'), context=harness('context'), inbox=harness('inbox');
const live=harness('live'), ends=harness('run-ends'), usage=harness('usage');
const source=[
  blob('ai/src/utils/overflow'),blob('chord/src/json'),
  'const AgentDoc="pi.agent", LiveDoc="pi.live", InboxDoc="pi.inbox", UsageDoc="pi.usage";',
  'const AssistantEntry="pi.assistant", GenerationTask={definition:{name:"pi.generation"}};',
  excerpt(harness('agent'),'export function agentHooks('),
  excerpt(context,'const EXCLUDED_STOP_REASONS:',';'),
  'const SystemEntry={is:entry=>entry.kind==="pi.system"};',
  ...['contribute','deriveRange','selectActive','settle','findBaseline','carriesSystemMessage','leadWithSystem'].map(
    name=>excerpt(context,'function '+name+'(')),
  excerpt(context,'export function orderToolResults('),
  excerpt(inbox,'export async function prepareBoundary('),
  excerpt(inbox,'export async function applyBoundary('),
  excerpt(inbox,'export function hasQueuedReset('),
  excerpt(usage,'export async function recordUsage('),
  excerpt(live,'export async function endRun('),
  excerpt(live,'async function settleRun('),
  excerpt(ends,'function transaction('),
  excerpt(ends,'export async function noteRunEnd('),
  ...['classify','answer','concludeAnswer','asksAfterRun','appendAssistant'].map(
    name=>excerpt(generation,'async function '+name+'(')),
  excerpt(generation,'function takesContinuation('),
  excerpt(generation,'export function plainAnswer('),
  'export {classify,contribute,deriveRange};',
].join('\n');
const js=stripTypeScriptTypes(source,{mode:'strip'});
assert.doesNotMatch(js,/^import\s/m);
const pi=await import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));

const cases=[];
let nextTurn;
const question='Review the remaining context.';
const follow='Which shipment is next?';
async function check(reason,input,cacheRead,output,window,errorMessage) {
  const text=reason==='stop' ? 'Ready.' : output===0 ? '' : 'Cut short';
  const model={provider:'local',modelId:'demo'};
  const message={
    role:'assistant',provider:model.provider,model:model.modelId,stopReason:reason,
    content:text ? [{type:'text',text}] : [],timestamp:123,
    usage:{input,cacheRead,output,cacheWrite:0,totalTokens:input+cacheRead+output,
      cost:{input:0,cacheRead:0,output:0,cacheWrite:0,total:0}},
    ...(errorMessage ? {errorMessage} : {}),
  };
  // The SDK can flag usage pressure independently of Durable's decision.
  const overflow=pi.isContextOverflow(message,window);
  assert.equal(pi.isContextOverflow(message),false);
  const docs={
    'pi.live':{run:{taskId:1,inputs:[1],first:1,turns:0},generation:{attempt:1}},
    'pi.inbox':{items:[]},'pi.agent':{extensions:[]},'pi.usage':{models:{},tools:{}},
  };
  const entries=[], settlements=[], notes=[], hooks=[], commits=[];
  const tx={
    doc(kind,id) { assert.equal(id,1); return docs[kind]; },
    latestHeadMarker() { return undefined; },
    appendEntry(kind,id,draft) {
      assert.equal(id,1);
      const entry={kind,id:2,...structuredClone(draft)};
      entries.push(entry);
      return entry;
    },
    settleSubmission(id,outcome) { settlements.push({id,...outcome}); },
    note(value) { notes.push(value.end); },
  };
  const runtime={
    conversationId:1,taskId:1,signal:new AbortController().signal,now:()=>124,
    settings:{steeringMode:'one-at-a-time',followUpMode:'one-at-a-time',compaction:{enabled:true}},
    agent:()=>docs['pi.agent'],hooks:{each(name) { hooks.push(name); }},
    async commit(write) { commits.push(await write(tx)); },
  };
  await pi.classify(runtime,{attempt:1,model,cutoff:1},message,{});
  assert.deepEqual(hooks,['afterResponse','onYield']);
  assert.deepEqual(commits,[{status:'terminal',outcome:{status:'completed',result:{entryId:2}}}]);
  assert.deepEqual(entries,[{kind:'pi.assistant',id:2,model:[message]}]);
  assert.deepEqual(pi.contribute(entries[0],undefined),[message]);
  // Project the committed assistant entry in between two user turns.
  // Compare the role and text on the wire, excluding adapter framing.
  if (!text) {
    const user=(id,content)=>({id,kind:'pi.input',model:[{role:'user',content}]});
    const {view}=pi.deriveRange({tail:3},[user(1,question),entries[0],user(3,follow)],true);
    const turns=view.messages.map(m=>({role:m.role,
      content:typeof m.content==='string'?m.content:m.content.map(c=>c.text).join('')}));
    assert.deepEqual(turns,[{role:'user',content:question},{role:'assistant',content:''},{role:'user',content:follow}]);
    nextTurn=turns;
  }
  assert.deepEqual(docs['pi.usage'].models,{'local/demo':message.usage});
  assert.deepEqual(docs['pi.live'],{});
  assert.deepEqual(settlements,[{id:1,status:'done',answer:2}]);
  assert.deepEqual(notes,[{kind:'answered',reason:'answer',taskId:1,first:1,answer:2,last:2}]);
  const answer=settlements[0].answer===entries[0].id;
  cases.push({reason,input,cacheRead,output,window,text,...(errorMessage ? {errorMessage} : {}),overflow,answer});
}

// Probe both sides of 99% for a zero-output length stop and both sides of
// the full window for an ordinary stop. Include exact and fractional cuts.
const max=10_000_000;
for (const window of [0,1,73,99,100,101,199,201,299,1023,1024,4096,32768,131072,1048576,max-1,max]) {
  const boundary=Math.ceil(window*99/100);
  const totals=window===0 ? [0,1,256,max] : [boundary-1,boundary,window-1,window,window+1];
  for (const total of new Set(totals)) {
    if (total>max) continue;
    const cacheRead=Math.floor(total/3), input=total-cacheRead;
    await check('stop',input,cacheRead,1,window);
    await check('length',input,cacheRead,0,window);
    await check('length',input,cacheRead,1,window);
  }
}
// Cached prompts, the Xiaomi input from Pi's overflow tests, and token
// counts at the worker's upper bound. Successful stop reasons take priority
// over any error text attached to the assistant message.
for (const total of [9_899_999,9_900_000,max]) {
  await check('length',total,0,0,max);
  await check('length',0,total,0,max);
}
await check('length',58,1048512,0,1048576);
await check('length',4062,0,256,4096);
await check('stop',1,0,max,1);
await check('length',1,0,max,1);
for (const reason of ['length','stop']) {
  await check(reason,100,0,2,300,'503: Prompt is too long');
  await check(reason,1,300,2,300,'429: Too many requests');
}
assert.equal(new Set(cases.map(row=>JSON.stringify(row))).size,cases.length);
const target=new URL('../hashish/internal/durable/testdata/pi-completion.json',import.meta.url);
// Keep the original request limit independent of any window clamping.
const limits=[];
function probe(reason,input,cacheRead,output,original,window) {
  const message={stopReason:reason,usage:{input,cacheRead,output}};
  const overflow=pi.isContextOverflow(message,window);
  const short=pi.isRecoverableLength(message,original);
  limits.push({reason,input,cacheRead,output,original,window,overflow,short});
}
for (const reason of ['length','stop']) for (const input of [50,989,990,1000,1001])
  for (const output of [0,1,255,256,257]) probe(reason,input,0,output,256,1000);
assert.equal(limits.filter(x=>x.short&&!x.overflow).length,12);
assert.equal(limits.filter(x=>x.short&&x.overflow).length,3);
for (const original of [0,1,1024,128000,max])
  for (const output of new Set([0,1,original-1,original,original+1,max])) {
    if (output<0 || output>max) continue;
    for (const reason of ['stop','length']) probe(reason,1,5,output,original,0);
  }
probe('length',3,253584,16,128000,1048576);
probe('length',4062,0,1024,1024,4096);
probe('length',100,0,0,128000,0);
assert.ok(nextTurn);
console.log('Original limits:',limits.length,'signals,',limits.filter(x=>x.short).length,
  'short,',limits.filter(x=>x.short&&!x.overflow).length,'without overflow');
const content=JSON.stringify({revision,cases,limits,nextTurn},null,2)+'\n';
if (mode==='--write') writeFileSync(target,content);
else assert.equal(readFileSync(target,'utf8'),content,'Durable completion oracle changed');
console.log('Durable completions:',cases.length,'answers,',cases.filter(row=>row.overflow).length,
  'SDK overflow signals,',cases.filter(row=>!row.text).length,'empty length stops',mode);
