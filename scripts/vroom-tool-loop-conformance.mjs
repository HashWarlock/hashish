// Node 24. Execute single-call rounds through the pinned Pi generation and
// tool phases. Inputs, read results, the clock and the transaction are local
// fixtures. No provider, server, OS command or package loader runs in Pi.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {registerHooks,stripTypeScriptTypes} from 'node:module';

const [repo,mode]=process.argv.slice(2);
if (!repo||!['--check','--write'].includes(mode)||process.argv.length!==4)
  throw Error('Usage: node scripts/vroom-tool-loop-conformance.mjs <pi-repository> --check|--write');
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
// for a model-issued read, an empty inbox and no extensions. Unused paths
// (streaming, compaction, nested calls, etc.) have no substituted behavior.
const agent=harness('agent'),ends=harness('run-ends');
const selected=new Map([
  ['pin:/live.ts',[
    'import {defineDoc} from "./durable/src/documents.ts";',
    'import {copyJson} from "./chord/src/json.ts";',
    excerpt(agent,'export const AgentDoc =','\n});'),
    excerpt(agent,'export function agentHooks('),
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
    'import {LiveDoc,cutOffTooOften,endRun,agentHooks} from "./live.ts";',
    'import {ToolTask} from "./tool.ts";',
    excerpt(harness('generation'),'export const GenerationTask =',''),
    'export {classify,ToolTask};',
    'export {AgentDoc,LiveDoc} from "./live.ts";',
    'export {UsageDoc} from "./durable/src/harness/usage.ts";',
    'export {InboxDoc} from "./durable/src/harness/inbox.ts";',
  ]],
]);
const aliases=new Map([
  ['@earendil-works/chord/json','pin:/chord/src/json.ts'],
  ['@earendil-works/chord/output','pin:/chord/src/output.ts'],
  ['@earendil-works/pi-schema','pin:/schema/src/index.ts'],
  ['@earendil-works/pi-schema/formats','pin:/schema/src/formats/index.ts'],
]);
const hooks=registerHooks({
  resolve(specifier,{parentURL}) {
    const url=aliases.get(specifier)??new URL(specifier,parentURL).href;
    assert.ok(selected.has(url)||/^pin:\/(?:durable|chord|ai|schema)\/src\/[a-z0-9_./-]+\.ts$/.test(url),url);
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
const data=new URL('../hashish/internal/durable/testdata/',import.meta.url);
const catalog=JSON.parse(readFileSync(new URL('pi-tool-call.json',data)));
assert.equal(catalog.revision,revision);
const context={telemetry:{setAttributes(){}}};
const cut=Error('simulated loss after commit');
const model='demo',provider='local';

async function trace(limit,count,recoverAt=0,capped=false) {
  const docs=new Map([pi.AgentDoc,pi.LiveDoc,pi.UsageDoc,pi.InboxDoc].map(token=>[token,token.definition.initial()]));
  const live=docs.get(pi.LiveDoc);
  const tasks=new Map(),entries=[],settlements=[],notes=[],executed=[];
  let current,turn=0,intents=0,cutOnce=false;
  const tools=catalog.schemas.map(({name,parameters})=>({
    name,parameters,description:name,replay:'safe',
    execute(args,api) {
      assert.equal(current.state.checkpoint.phase,'execute');
      assert.equal(current.state.checkpoint.replay,'safe');
      assert.deepEqual(current.state.checkpoint.arguments,args);
      executed.push(api.callId);
      return {output:[{type:'text',text:JSON.stringify({name,...args,turn})}]};
    },
  }));
  const messages=[{role:'system',toolsAdded:tools.map(({name,description,parameters})=>({name,description,parameters}))}];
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
    hooks:{each(){}},agent:()=>({tools,extensions:[],...(capped?{maxTurns:limit}:{})}),
    snapshot:tx.doc,entry(token,id){const entry=entries[id-2];assert.equal(entry.kind,token.kind);return entry},
    outcomes:ids=>ids.map(id=>tasks.get(id).state.outcome),
    env(){return {}},ownedTasks(){return []},memo(){},
    async commit(write) {
      const next=await write(tx,current);
      if (next===undefined) return;
      current.state=structuredClone(next);
      if (next.checkpoint?.phase==='execute') {
        intents++;
        if (turn===recoverAt && !cutOnce) {cutOnce=true;throw cut}
      }
    },
  };
  await pi.startRun(tx,1,live,{inputs:[1],first:1});
  for (turn=1;turn<=count+1;turn++) {
    const generation=tasks.get(live.run.taskId);
    current=generation;
    const {name,step}=catalog.schemas[(turn+limit-2)%catalog.schemas.length];
    const args=step==='context.get'?{id:'component:demo-'+turn}:{query:'inventory '+turn,limit:turn};
    const call={type:'toolCall',id:'catalog_'+turn,name,arguments:args};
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
  const responses=entries.filter(entry=>entry.kind==='pi.assistant');
  const totals=docs.get(pi.UsageDoc).models[provider+'/'+model];
  const steps=[];
  let answer;
  for (const entry of responses) {
    const {content,usage,model}=entry.model[0];
    const receipt={model,inputTokens:usage.input,outputTokens:usage.output};
    if (content[0].type==='text') {
      assert.equal(entry.id,settlements[0].answer);
      answer={...receipt,text:content[0].text};
      continue;
    }
    const {id,name,arguments:args}=content[0];
    const result=entries[entry.id-1].model[0];
    assert.equal(result.role,'toolResult');
    assert.equal(result.toolName,name);
    assert.equal(result.toolCallId,id);
    assert.equal(result.isError,false);
    steps.push({call:{id,name,arguments:JSON.stringify(args),...receipt},result:result.content[0].text});
  }
  assert.deepEqual(executed,steps.map(step=>step.call.id));
  assert.equal(steps.length,count);
  return {limit,recover_at:recoverAt,reason,steps,...(answer?{answer}:{}),
    usage:{responses:responses.length,inputTokens:totals.input,outputTokens:totals.output}};
}

const traces=[];
for (let limit=1;limit<=4;limit++) {
  for (let count=0;count<=limit;count++) traces.push(await trace(limit,count));
  for (let cut=1;cut<=limit;cut++) traces.push(await trace(limit,limit,cut));
  // Pi maxTurns stops after the Nth round without requesting an answer.
  // Vroom limits reads separately and still allows a final text response.
  traces.push(await trace(limit,limit,0,true));
}
const encoded='{"revision":'+JSON.stringify(revision)+',"traces":[\n'+
  traces.map(row=>'  '+JSON.stringify(row)).join(',\n')+'\n]}\n';
const path=new URL('pi-tool-loop.json',data);
if (mode==='--write') writeFileSync(path,encoded);
else assert.equal(readFileSync(path,'utf8'),encoded,'Durable tool round traces changed');
console.log('Durable tool loop',traces.length,'traces,',traces.reduce((n,t)=>n+t.steps.length,0),
  'reads,',traces.filter(t=>t.recover_at).length,'restarts,',traces.filter(t=>t.reason==='turn_limit').length,
  'turn-limit differences',mode);
