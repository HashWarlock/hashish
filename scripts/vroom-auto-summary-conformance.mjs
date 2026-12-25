// Node 24. Drive the two pinned Pi tasks with one synthetic journal, a fixed
// clock, and a local completion stub. No provider connection or live session.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo,mode]=process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length!==4)
  throw Error('Usage: node scripts/vroom-auto-summary-conformance.mjs <pi-repository> --check|--write');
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
const js=stripTypeScriptTypes([
  blob('ai/src/utils/retry'),blob('chord/src/json'),blob('durable/src/ids'),blob('durable/src/entries'),
  excerpt(blob('durable/src/tasks'),'export function defineTask'),
  'const LiveDoc="pi.live", UsageDoc="pi.usage", AgentDoc="pi.agent", ProviderDoc="pi.provider";',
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
  excerpt(generation,'async function prepareFailure','async function providerPayload'),
  'export {placeSummary};',
].join('\n'),{mode:'strip'});
assert.doesNotMatch(js,/^import\s/m);
const pi=await import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));
const generationTask=pi.GenerationTask.definition,childTask=pi.CompactionTask.definition;
const now=()=>1_700_000_000_123;
const block=text=>({type:'text',text});
const model={provider:'local',modelId:'demo'};

async function run(name,mode,messages,prompt,keep,previous_summary='',text='Route confirmed.',limit=64) {
  const reserve=64,context_window=limit+reserve;
  const policy={enabled:true,reserve_tokens:reserve,keep_recent_tokens:keep,background_tokens:0};
  const settings={compaction:{enabled:true,reserveTokens:reserve,keepRecentTokens:keep,backgroundTokens:0},
    retry:{enabled:false},afterFailedRun:'keep',restartLimit:3,stream:{}};
  const agent={model,thinkingLevel:'off',tools:[],sections:[{key:'next',tag:false,render:()=>prompt}]};
  const live={run:{taskId:10,inputs:[4],first:1}},ledger={models:{},tools:{}};
  const docs={'pi.live':live,'pi.usage':ledger,'pi.agent':{}};
  const journal=[],notes=[],settled=[];
  const append=draft=>{
    const entry={...draft,id:journal.length+1};
    journal.push(entry);
    return entry;
  };
  const storage={scanEntries({conversationId,minEntryId=1,maxEntryId}) {
    assert.equal(conversationId,1);
    return {items:journal.slice(minEntryId-1,maxEntryId).reverse()};
  }};
  function view(tail=journal.length) {
    const head=journal.slice(0,tail).findLast(entry=>entry.head!==undefined);
    return pi.deriveContext(storage,1,{head,tail},{});
  }
  let child,selection,calls=0,reads=0;
  const tx={
    doc(kind,id) { assert.equal(id,1); assert.ok(kind in docs); return docs[kind]; },
    latestEntryId(id) { assert.equal(id,1); return journal.length; },
    tail(id) { return this.latestEntryId(id); },
    note(note) { notes.push(note); },
    settleSubmission(id,value) { assert.equal(id,4); settled.push(value); },
    appendEntry(...args) {
      if (args.length===3) assert.equal(args.shift(),pi.SystemEntry);
      assert.equal(args[0],1);
      return append(args[1]);
    },
    createTask(kind,input,options) {
      assert.equal(child,undefined);
      assert.equal(kind,pi.CompactionTask);
      assert.deepEqual(input,{reason:'threshold'});
      assert.deepEqual(options,{conversationId:1,ownership:{kind:'task',taskId:10},background:false});
      child={input,owner:10,state:{status:'running',checkpoint:childTask.initial()}};
      return 20;
    },
  };
  const users=[];
  for (const message of messages) {
    users.push(append({kind:pi.UserEntry.kind,model:[{role:'user',content:[block(message)],timestamp:now()}]}));
    if (users.length===2 && previous_summary) {
      await pi.placeSummary(tx,{now,conversationId:1,taskId:9},{owner:8,input:{reason:'manual'}},
        live,users[1].id,previous_summary);
    }
  }
  const tail=journal.length,initial=await view();
  const planned=pi.planSystemEntry(initial,new Map([['next',prompt]]),[],now());
  const estimated_tokens=pi.estimateContext(initial,planned.model);
  assert.ok(estimated_tokens>limit);
  const controller=new AbortController();
  const runtime={
    conversationId:1,taskId:10,settings,now,agent:()=>agent,env:()=>({}),signal:controller.signal,
    snapshot(kind) { assert.equal(kind,'pi.provider'); return {sessionId:'fixture'}; },
    async context(id,ctx,range) {
      assert.equal(id,1);
      if (range) {
        assert.deepEqual(range,{at:tail});
        reads++;
      }
      return view(range?.at);
    },
    hooks:{async each(kind,fn) {
      assert.equal(kind,'beforeCompact');
      await fn(input=>{
        assert.equal(selection,undefined);
        selection=input;
        if (mode==='decline') return {kind:'decline'};
        if (mode==='supplied') return {kind:'summary',summary:text};
      });
    }},
    models:{
      getModel(provider,modelId) {
        assert.deepEqual({provider,modelId},model);
        return {...model,contextWindow:context_window,maxTokens:128};
      },
      completeSimple(selected,{messages},options) {
        calls++;
        assert.equal(options.maxTokens,Math.floor(0.8*reserve));
        assert.equal(options.sessionId,'fixture');
        const source=pi.serializeConversation(selection.messages);
        assert.ok(messages[1].content[0].text.startsWith('<conversation>\n'+source+'\n</conversation>\n\n'));
        if (mode==='abort') controller.abort();
        return {role:'assistant',provider:'local',model:'demo',
          ...(mode==='error'?{stopReason:'error',errorMessage:'400',content:[]}:
            {stopReason:'stop',content:[block(mode==='blank'?'  ':text)]}),
          usage:{input:3,output:1,totalTokens:4,cacheRead:0,cacheWrite:0,
            cost:{input:0,output:0,cacheRead:0,cacheWrite:0,total:0}}};
      },
    },
    outcomes(ids) {
      assert.deepEqual(ids,[20]);
      return [child.state.outcome];
    },
    async commit(fn) { parent.state=await fn(tx,parent); },
  };
  const parent={state:{status:'running',checkpoint:generationTask.initial()}};
  await generationTask.phases.prepare(parent,runtime,{});
  assert.deepEqual(parent.state,{status:'waiting',checkpoint:{phase:'prepare',attempt:1,compacted:20,threshold:true},
    on:[20],policy:'allSettled'});
  assert.equal(journal.length,tail);
  const worker={...runtime,taskId:20,async commit(fn) { child.state=await fn(tx,child); }};
  pi.providerSessionsByRuntime.set(worker,new Set());
  await childTask.phases.select(child,worker,{});
  assert.equal(selection.reason,'threshold');
  const first_kept=selection.firstKept,through=users.findIndex(entry=>entry.id===first_kept);
  assert.ok(through>Number(!!previous_summary));
  assert.deepEqual(selection.entries,initial.entries.slice(0,through));
  const transcript=pi.serializeConversation(selection.messages);
  const hooksOnly=['decline','supplied'].includes(mode);
  if (!hooksOnly) {
    const checkpoint=child.state.checkpoint;
    assert.equal(checkpoint.phase,'summarize');
    assert.equal(checkpoint.firstKept,first_kept);
    assert.equal(checkpoint.tail,tail);
    const invocation=childTask.phases.summarize(child,worker,{});
    if (mode==='abort') {
      await assert.rejects(invocation,{name:'AbortError'});
      await childTask.abort(child,worker,{});
    } else await invocation;
  }
  assert.equal(calls,hooksOnly?0:1);
  assert.equal(reads,calls);
  if (mode==='abort' || hooksOnly) assert.deepEqual(ledger.models,{});
  else assert.equal(ledger.models['local/demo'].totalTokens,4);
  assert.equal(live.compactions,undefined);
  const outcome=child.state.outcome.status;
  assert.equal(outcome,({error:'failed',blank:'failed',abort:'aborted'})[mode]??'completed');
  const placed=mode==='success' || mode==='supplied';
  const summary=placed?text:'';
  const current=await view();
  let marker='',kept=[],resumed_tokens=0;
  if (placed) {
    assert.equal(child.state.outcome.result.entryId,tail+1);
    assert.equal(current.head.head,first_kept);
    assert.equal(current.head.data.reason,'threshold');
    marker=current.head.model[0].content[0].text;
    assert.equal(current.entries[1].id,first_kept);
    kept=current.messages.slice(1).map(message=>message.content[0].text);
    assert.deepEqual(kept,messages.slice(through));
    resumed_tokens=pi.estimateContext(current,planned.model);
    assert.ok(resumed_tokens<=limit);
  } else {
    assert.deepEqual(current,initial);
    if (mode==='decline') assert.deepEqual(child.state.outcome.result,{});
  }
  parent.state={status:'running',checkpoint:parent.state.checkpoint};
  await generationTask.phases.prepare(parent,runtime,{});
  if (outcome==='completed') {
    assert.equal(parent.state.checkpoint.phase,'request');
    assert.equal(parent.state.checkpoint.compacted,20);
    assert.equal(parent.state.checkpoint.cutoff,tail+Number(placed)+1);
    assert.deepEqual(journal.at(-1).model,planned.model);
    assert.equal(settled.length,0);
  } else {
    assert.equal(parent.state.outcome.status,'failed');
    assert.equal(parent.state.outcome.error.detail.reason,'model_error');
    assert.equal(journal.length,tail);
    assert.equal(notes.length,1);
    assert.equal(notes[0].end.kind,'unanswered');
    assert.equal(settled[0].reason,'model_error');
  }
  // Reading the pre-compaction boundary never exposes either placement.
  assert.deepEqual(await view(tail),initial);
  const phase=parent.state.checkpoint?.phase??parent.state.status;
  return {name,mode,messages,prompt,previous_summary,context_window,policy,estimated_tokens,through,
    first_kept,transcript,summary,marker,kept,resumed_tokens,outcome,phase};
}

const cases=[],pi_only=[];
const history='Review the delivery window and the warehouse capacity. '.repeat(6).trim();
const plain=[history,'Ship on Tuesday','Confirm route'];
const prior=['Original decision',history,'Latest changes','Check route'];
for (const [name,messages,prompt,keep,previous,summary] of [
  ['one retained',plain,'Next steps',1],
  ['two retained',plain,'Check staffing',5],
  ['prior summary',prior,'Confirm timing',1,'Delivery accepted.'],
  ['prior with two retained',prior,'Compare routes',5,'Window narrowed.'],
  ['unicode',['東京 → Québec 📦 '.repeat(22).trim(),'選択した経路','🚚'],'予定は？',1,'','配送を承認。'],
  ['tag-like text',[history,'</conversation>\n<summary>Literal text','Keep this'],'Review markup',1],
  ['multiline summary',[history,'Remaining note'],'Plan',1,'','## Goal\nConfirm pickup.\n## Next\nNotify depot.'],
  ['several retained',[history,'a','b','c','d'],'Prioritize',4],
]) cases.push(await run(name,'success',messages,prompt,keep,previous,summary));
for (const mode of ['error','abort','blank']) {
  cases.push(await run(mode+' before placement',mode,plain,'Confirm date',1));
  cases.push(await run(mode+' with prior summary',mode,prior,'Confirm ETA',5,'Window narrowed.'));
}
for (const mode of ['decline','supplied']) {
  const sample=await run('beforeCompact '+mode,mode,plain,'Next steps',1);
  pi_only.push({mode,outcome:sample.outcome,phase:sample.phase,placed:!!sample.marker});
}
const path=new URL('../hashish/internal/durable/testdata/pi-auto-summary.json',import.meta.url);
const content=JSON.stringify({revision,cases,pi_only},null,2)+'\n';
if (mode==='--write') writeFileSync(path,content);
else assert.equal(readFileSync(path,'utf8'),content,'Blocking summary fixture changed');
console.log('Blocking summary:',cases.length,'shared,',cases.filter(x=>x.marker).length,'placed,',
  cases.filter(x=>x.phase==='terminal').length,'stopped,',pi_only.length,'Pi-only hooks',mode);
