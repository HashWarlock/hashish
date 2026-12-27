// Shared fixture host for Pi generation and tool rounds. Read only the pinned
// Git objects. The clock and provider answers are synthetic. The optional
// branch adapter uses Pi sessions and memory storage for agents and entries.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync} from 'node:fs';
import {registerHooks,stripTypeScriptTypes} from 'node:module';

export async function toolReference(repo,{branches=false,output=false,turns=false,summaries=false}={}) {
  const {revision,projects}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
  assert.match(revision,/^[0-9a-f]{40}$/);
  const git=(...args)=>execFileSync('git',['--no-replace-objects','-C',repo,...args],{
    encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'},
  });
  const root=revision+':packages/';
  for (const name of ['durable','chord'])
    assert.equal(git('rev-parse','--verify',root+name).trim(),projects['packages/'+name].tree);
  const blob=path=>git('cat-file','blob',root+path);
  const harness=name=>blob('durable/src/harness/'+name+'.ts');
  function excerpt(source,marker,end='\n}') {
    const start=source.indexOf(marker),stop=end?source.indexOf(end,start):source.length;
    assert.ok(start>=0 && stop>start,'Missing pinned declaration '+marker);
    return source.slice(start,stop+end.length);
  }

  // Keep the executable declarations intact. Only wire the imports needed
  // for model-issued calls, a fixed registry and an empty inbox. Unused paths
  // (streaming, compaction, nested calls, etc.) have no substituted behavior.
  const agent=harness('agent'),ends=harness('run-ends');
  const selected=new Map([
    ['pin:/live.ts',[
      'import {defineDoc} from "./durable/src/documents.ts";',
      'import {copyJson} from "./chord/src/json.ts";',
      excerpt(agent,'export const AgentDoc =','\n});'),
      excerpt(agent,'export async function createAgent('),
      excerpt(agent,'export function agentHooks('),
      excerpt(agent,'export async function addTools('),
      excerpt(agent,'export function resolveAgent<',''),
      excerpt(ends,'export async function noteRunEnd('),
      excerpt(ends,'export function conversationTail('),
      excerpt(ends,'function transaction('),
      excerpt(harness('live'),'export const LiveDoc =',''),
    ]],
    ['pin:/tool.ts',[
      'import {copyJson} from "./chord/src/json.ts";',
      'import {boundOutput,OutputBuffer,PROGRESS_BYTES_PER_SECOND,Progress} from "./chord/src/output.ts";',
      'import {validateToolArguments} from "./ai/src/utils/validation.ts";',
      'import {defineTask} from "./durable/src/tasks.ts";',
      'import {defineDocFamily} from "./durable/src/documents.ts";',
      'import {AssistantEntry,ToolResultEntry} from "./durable/src/entries.ts";',
      'import {errorMessage} from "./durable/src/errors.ts";',
      'import {DEFAULT_MAX_BYTES,DEFAULT_MAX_LINES} from "./durable/src/truncate.ts";',
      'import {BASE_PARKS,isPark} from "./durable/src/harness/parks.ts";',
      'import {recordUsage} from "./durable/src/harness/usage.ts";',
      'import {LiveDoc,cutOffTooOften,PROGRESS_COMMIT,findSlot,finishSlot,clearProgress,clearOutput} from "./live.ts";',
      excerpt(harness('tool'),'const MADE_NESTED_CALLS =',''),
    ]],
    ['pin:/rounds.ts',[
      'import {defineTask} from "./durable/src/tasks.ts";',
      'import {AssistantEntry} from "./durable/src/entries.ts";',
      'import {getCurrentTools} from "./ai/src/utils/transcript.ts";',
      'import {recordUsage} from "./durable/src/harness/usage.ts";',
      'import {applyBoundary,hasQueuedReset,prepareBoundary} from "./durable/src/harness/inbox.ts";',
      'import {LiveDoc,cutOffTooOften,endRun,agentHooks,addTools} from "./live.ts";',
      'import {ToolTask} from "./tool.ts";',
      excerpt(harness('generation'),'export const GenerationTask =',''),
      'export {classify,ToolTask};',
      'export {AgentDoc,LiveDoc,resolveAgent} from "./live.ts";',
      'export {getCurrentTools};',
      'export {planSystemEntry} from "./durable/src/harness/prompt.ts";',
      'export {createToolSearchTool,DEFAULT_TOOL_SEARCH_LIMIT} from "./durable/src/tool-search/tool-search.ts";',
      'export {UsageDoc} from "./durable/src/harness/usage.ts";',
      'export {InboxDoc} from "./durable/src/harness/inbox.ts";',
    ]],
  ]);
  if (summaries) {
    const source=harness('scheduler'),compact=harness('compaction');
    // The synthetic runtime supplies reporting and cancellation. Run the
    // scheduler's own iteration and catch logic without loading a worker.
    const runner=excerpt(source,'const hooks: HookRunner<Record<string, unknown>> = {','\n\t\t};');
    selected.set('pin:/summary.ts',[
      'import {defineTask} from "./durable/src/tasks.ts";',
      'import {CompactionEntry} from "./durable/src/entries.ts";',
      'import {defineDoc} from "./durable/src/documents.ts";',
      'import {copyJson} from "./chord/src/json.ts";',
      'import {calculateContextTokens,estimateMessageTokens} from "./ai/src/utils/estimate.ts";',
      'import {recordUsage} from "./durable/src/harness/usage.ts";',
      'import {agentHooks,LiveDoc,cutOffTooOften,addCompactionStatus,removeCompactionStatus} from "./live.ts";',
      'import {InboxDoc,applyBoundary,hasQueuedReset,prepareBoundary,isDisplayOnly,isStale} from "./durable/src/harness/inbox.ts";',
      excerpt(harness('provider'),'export const ProviderDoc =',''),
      excerpt(harness('context'),'export function orderToolResults',''),
      excerpt(harness('submissions'),'export async function admitSubmission('),
      excerpt(compact,'const TOOL_RESULT_MAX_CHARS',''),
      excerpt(source,'function reportTask(','conversationId: task.conversationId };\n}'),
      'export class FixtureHooks {',
      '  #report; constructor(report){this.#report=report}',
      '  run(agent,phase,invocation){',runner,'return hooks;}}',
    ]);
    selected.get('pin:/rounds.ts').push(
      'export {FixtureHooks,CompactionTask,createCompaction,ProviderDoc,providerSessionsByRuntime} from "./summary.ts";',
      'export {applyBoundary,prepareBoundary};',
    );
  }
  if (turns) selected.get('pin:/rounds.ts').push(
    'import {ResetEntry} from "./durable/src/entries.ts";',
    'import {copyJson} from "./chord/src/json.ts";',
    excerpt(harness('compaction'),'export const CompactionTask =','\n});'),
    'export {startToolRound,concludeAnswer,prepareBoundary};',
  );
  if (output) {
    selected.get('pin:/tool.ts').push(
      'import {toolSlot} from "./live.ts";',
      'import {utf8ByteLength} from "./chord/src/output.ts";',
      'import {overlap} from "./chord/src/delta/index.ts";',
      'export {startAttempt,finalResult,overlap};',
    );
    selected.get('pin:/rounds.ts').push('export {startAttempt,finalResult,overlap} from "./tool.ts";');
  }
  if (branches) selected.get('pin:/rounds.ts').push(
    'export {createAgent} from "./live.ts";',
    'export {SessionImpl} from "./durable/src/session/session.ts";',
    'export {MemoryStorage} from "./durable/src/storage/memory.ts";',
    'export {readContext} from "./durable/src/harness/context.ts";',
    'export {UserEntry,ResetEntry,SystemEntry} from "./durable/src/entries.ts";',
    'export {BACKGROUND_CONTEXT} from "./chord/src/context/index.ts";',
  );
  const aliases=new Map([
    ['@earendil-works/pi-ai/utils/transcript','pin:/ai/src/utils/transcript.ts'],
    ['@earendil-works/pi-codemode/discovery','pin:/codemode/src/discovery.ts'],
    ['@earendil-works/chord/json','pin:/chord/src/json.ts'],
    ['@earendil-works/chord/output','pin:/chord/src/output.ts'],
    ['@earendil-works/chord/context','pin:/chord/src/context/index.ts'],
    ['@earendil-works/chord/delta','pin:/chord/src/delta/index.ts'],
    ['@earendil-works/chord/watch','pin:/chord/src/watch.ts'],
    ['@earendil-works/pi-telemetry','pin:/telemetry/src/index.ts'],
    ['@earendil-works/pi-schema','pin:/schema/src/index.ts'],
    ['@earendil-works/pi-schema/formats','pin:/schema/src/formats/index.ts'],
  ]);
  const hooks=registerHooks({
    resolve(specifier,{parentURL}) {
      const url=aliases.get(specifier)??new URL(specifier,parentURL).href;
      assert.ok(selected.has(url)||/^pin:\/(?:durable|chord|ai|schema|codemode|telemetry)\/src\/[a-z0-9_./-]+\.ts$/.test(url),url);
      return {url,shortCircuit:true};
    },
    load(url) {
      const source=selected.get(url)?.join('\n')??blob(url.slice('pin:/'.length));
      return {format:'module',source:stripTypeScriptTypes(source),shortCircuit:true};
    },
  });
  const pi=await import('pin:/rounds.ts').finally(()=>hooks.deregister());
  assert.equal(pi.GenerationTask.definition.version,3);
  assert.equal(pi.ToolTask.definition.version,5);
  return {pi,revision};
}

const context={telemetry:{setAttributes(){}}};
const cut=Error('simulated loss after commit');
const model='demo',provider='local';

export async function runToolTurns(pi,{tools,calls,limit,recoverAt=0,capped=false,branch}) {
  const count=calls.length;
  const docs=new Map([pi.AgentDoc,pi.LiveDoc,pi.UsageDoc,pi.InboxDoc].map(token=>[token,token.definition.initial()]));
  const live=docs.get(pi.LiveDoc);
  const tasks=new Map(),entries=[],settlements=[],notes=[],offers=[],controls=[];
  let current,turn=0,intents=0,cutOnce=false;
  if (branch) docs.set(pi.AgentDoc,await branch.snapshot());
  if (capped) docs.get(pi.AgentDoc).maxTurns=limit;
  const plugin={name:'synthetic',tools:tools.map(tool=>({
    ...tool,execute(args,api,ctx) {
      assert.equal(current.state.checkpoint.phase,'execute');
      assert.equal(current.state.checkpoint.replay,'safe');
      assert.deepEqual(current.state.checkpoint.arguments,args);
      return tool.execute(args,api,ctx);
    },
  }))};
  const registry={installed:()=>[plugin],extension:name=>name===plugin.name?plugin:undefined};
  const messages=[];
  const tx={
    doc(token,id){assert.equal(id,1);assert.ok(docs.has(token));return docs.get(token)},
    latestHeadMarker(){},
    appendEntry(token,id,draft) {
      assert.equal(id,1);
      const row={kind:token.kind,id:entries.length+2,...structuredClone(draft)};
      entries.push(row);
      messages.push(...row.model);
      return row;
    },
    createTask(token,input,options) {
      const id=tasks.size+1;
      if (token===pi.ToolTask) assert.deepEqual(options.ownership,{kind:'task',taskId:live.run.taskId});
      else { assert.equal(token,pi.GenerationTask);assert.equal(options.ownership.kind,'conversation') }
      tasks.set(id,{id,token,input,state:{checkpoint:token.definition.initial()}});
      return id;
    },
    settleSubmission(id,outcome){assert.equal(id,1);settlements.push(outcome)},
    note({end}){notes.push(end)},
    tail(){return entries.at(-1).id},
  };
  const runtime={
    conversationId:1,get taskId(){return current.id},now:()=>123,
    signal:new AbortController().signal,settings:{toolExecution:'sequential',afterFailedRun:'keep',
      progress:{outputIntervalMs:100},restartLimit:3},
    hooks:{each(){}},agent:()=>pi.resolveAgent(docs.get(pi.AgentDoc),registry,runtime.settings,error=>{throw error}),
    snapshot:tx.doc,entry(token,id){const entry=entries[id-2];assert.equal(entry.kind,token.kind);return entry},
    outcomes:ids=>ids.map(id=>tasks.get(id).state.outcome),
    env(){return {}},ownedTasks(){return []},memo(){},
    async commit(write) {
      // Optionally put the agent and entries on a Pi session's commit line.
      // The task scheduler and provider remain synthetic in both modes.
      const next=branch?await branch.commit(tx,t=>write(t,current)):await write(tx,current);
      if (branch) docs.set(pi.AgentDoc,await branch.snapshot());
      if (next===undefined) return;
      current.state=structuredClone(next);
      if (next.checkpoint?.phase==='execute') {
        assert.equal(next.checkpoint.replay,'safe');
        assert.deepEqual(next.checkpoint.arguments,calls[turn-1].args);
        intents++;
        if (turn===recoverAt && !cutOnce) {cutOnce=true;throw cut}
      }
    },
  };
  await pi.startRun(tx,1,live,{inputs:[1],first:1});
  for (turn=1;turn<=count+1;turn++) {
    const generation=tasks.get(live.run.taskId);
    current=generation;
    const agent=runtime.agent();
    const view=branch?await branch.view():{entries,messages};
    const patch=pi.planSystemEntry(view,new Map(),agent.tools,123);
    if (branch) {
      messages.splice(0,messages.length,...view.messages);
      if (patch) await branch.system(patch);
    }
    if (patch) messages.push(...patch.model);
    const offered=agent.tools.map(tool=>tool.name);
    const shown=pi.getCurrentTools(messages).map(tool=>tool.name);
    if (branch) assert.deepEqual(shown.toSorted(),offered.toSorted());
    else {
      assert.deepEqual(shown,offered);
      assert.equal(patch?.model[0].toolsRemoved,undefined);
    }
    offers.push({offered,remaining:agent.deferred.map(tool=>tool.name),
      ...(branch?{shown,removed:patch?.model[0].toolsRemoved?.map(tool=>tool.name)??[]}:{}),
      added:patch?.model[0].toolsAdded?.map(tool=>tool.name)??[]});
    const {name,args}=calls[turn-1]??{};
    const call={type:'toolCall',id:(branch?.prefix??'catalog_')+turn,name,arguments:args};
    const read=turn<=count,input=10*turn+limit,output=turn+1;
    const message={role:'assistant',provider,model,stopReason:read?'toolUse':'stop',
      content:read?[call]:[{type:'text',text:'Checked '+count+' records.'}],timestamp:123,
      usage:{input,output,totalTokens:input+output,cacheRead:0,cacheWrite:0,
        cost:{input:0,output:0,total:0,cacheRead:0,cacheWrite:0}}};
    await pi.classify(runtime,{messages,attempt:1,model:{provider,modelId:model}},message,context);
    if (!read) break;
    assert.equal(generation.state.status,'waiting');
    assert.equal(generation.state.on.length,1);
    assert.equal(live.run.turns,turn);
    current=tasks.get(generation.state.on[0]);
    assert.equal(current.token,pi.ToolTask);
    assert.equal(current.input.callId,call.id);
    try { await pi.ToolTask.definition.phases.call(current,runtime,context) }
    catch (err) {
      if (err!==cut) throw err;
      current.restarts=1;
      await pi.ToolTask.definition.phases.execute(current,runtime,context);
    }
    assert.equal(current.state.outcome.status,'completed');
    assert.equal(live.tools[0].entry,entries.at(-1).id);
    controls.push(current.state.outcome.result.control);
    current=generation;
    await pi.GenerationTask.definition.phases.tools(generation,runtime,context);
    assert.equal(generation.state.status,'terminal');
    if (live.run===undefined) break;
    assert.notEqual(live.run.taskId,generation.id);
  }
  assert.equal(cutOnce,recoverAt>0);
  assert.equal(intents,count);
  assert.equal(live.run,undefined);
  assert.equal(notes.length,1);
  assert.equal(settlements.length,1);
  const {reason}=notes[0];
  assert.equal(reason,capped?'turn_limit':'answer');
  assert.equal(settlements[0].status,capped?'unanswered':'done');
  const totals=docs.get(pi.UsageDoc).models[provider+'/'+model];
  return {entries,reason,settlements,totals,offers,controls};
}
