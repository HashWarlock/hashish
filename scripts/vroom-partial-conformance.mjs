// Node 24. Replay text and tool argument streams through pinned Durable and Chord sources.
// The provider, timer and transactions run in memory. No npm dependencies.
import assert from 'node:assert/strict';
import {compareBlocks} from './vroom-provider-blocks.mjs';
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { registerHooks, stripTypeScriptTypes } from 'node:module';
import { setImmediate } from 'node:timers/promises';

const [repo, mode] = process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length !== 4)
  throw Error('Usage: node scripts/vroom-partial-conformance.mjs <pi-repository> --check|--write');
const { revision } = JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json', import.meta.url)));
assert.match(revision,/^[0-9a-f]{40}$/);
function blob(path) {
  return execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',
    revision+':packages/'+path],{encoding:'utf8'});
}
function excerpt(source, marker, end='\n}') {
  const start=source.indexOf(marker);
  const last=source.indexOf(end,start);
  assert.ok(start>=0 && last>start,'Missing pinned source for '+marker);
  return source.slice(start,last+end.length);
}
const harness = name => blob('durable/src/harness/'+name+'.ts');
const generation=harness('generation'), context=harness('context'), agent=harness('agent');
const usage=harness('usage'), live=harness('live'), json=harness('json');
// Run the actual argument parser and the pinned stream driver. The driver
// only uses append(), so the optional third-party repair parser is unused.
const parser=blob('ai/src/utils/streaming-json.ts').replace(/^import .*;$/gm,'');
const driver=blob('durable/test/harness-partial-changes.test.ts');
const setup=driver.slice(driver.indexOf('function setup()'),driver.indexOf('describe("PartialChanges"'));
assert.ok(setup.includes('const ARGUMENTS ='));
const changes=harness('partial-changes');
const oracle = [
  'import { appendText, track } from "./chord/src/delta/index.ts";',
  'import { copyJson } from "./chord/src/json.ts";',
  'import { retryDelayMs } from "./ai/src/utils/retry.ts";',
  'export const LiveDoc="pi.live", UsageDoc="pi.usage", AssistantEntry="pi.assistant";',
  excerpt(agent,'export const DEFAULT_PROGRESS_POLICY:','\n};'),
  excerpt(agent,'export const DEFAULT_RETRY_POLICY:','\n};'),
  excerpt(live,'export const PROGRESS_COMMIT:',';'),
  excerpt(live,'export async function endRun('),
  excerpt(json,'export function assignJson<'),
  excerpt(json,'function isRecord('),
  parser,setup,
  excerpt(changes,'export class PartialChanges {'),
  excerpt(changes,'function applyChange('),
  excerpt(changes,'function value('),
  'export { setup, ARGUMENTS };',
  excerpt(generation,'async function streamResponse('),
  excerpt(generation,'async function interrupted('),
  excerpt(generation,'export async function convertPartial('),
  excerpt(generation,'async function appendAssistant('),
  excerpt(usage,'export async function recordUsage('),
  excerpt(usage,'export function addUsage('),
  excerpt(context,'const EXCLUDED_STOP_REASONS:',';'),
  excerpt(context,'function contribute('),
  'export { track, streamResponse, interrupted, appendAssistant, contribute };',
].join('\n');

// Load the tracker's circular imports from the same Git pin as the excerpts.
const sources = new Map([['pin:/oracle.ts',oracle]]);
for (const file of ['ai/src/utils/retry','chord/src/json',
  ...['index','diff','pending','tracker','apply-immutable-trusted'].map(name=>'chord/src/delta/'+name)])
  sources.set('pin:/'+file+'.ts',blob(file+'.ts'));
const hooks = registerHooks({
  resolve(specifier,{parentURL}) {
    const url=new URL(specifier,parentURL).href;
    assert.ok(sources.has(url),'Unexpected oracle dependency '+url);
    return {url,shortCircuit:true};
  },
  load(url) {
    return {format:'module',source:stripTypeScriptTypes(sources.get(url)),shortCircuit:true};
  },
});
const pi = await import('pin:/oracle.ts').finally(()=>hooks.deregister());

// Chord applies changes only on a successful commit. Compare the arguments
// visible in the persisted message, including incomplete strings and scalars.
const argumentCases=[];
for (const input of [pi.ARGUMENTS,{n:12,s:'abé"qA',t:true,u:'😀'},{query:'depot',limit:12}]) {
  // Use the same UTF-8-safe wire spelling at each split, including splits
  // between the two surrogate escapes. Endpoints receive whole JSON strings.
  const raw=JSON.stringify(input).replace(/[^\x00-\x7f]/g,ch=>'\\u'+ch.charCodeAt(0).toString(16).padStart(4,'0'));
  const checkpoints=new Map();
  const schedules=[];
  for (const width of [1,2,3,5,7,16]) for (const every of [1,3,10]) {
    const stream=pi.setup();
    const cuts=[];
    for (let i=0,step=1;i<raw.length;i+=width,step++) {
      stream.argument(raw.slice(i,i+width));
      if (i+width<raw.length && step%every) continue;
      stream.commit();
      const end=Math.min(raw.length,i+width);
      const snapshot=JSON.stringify(stream.committed().arguments);
      if (checkpoints.has(end)) assert.equal(checkpoints.get(end),snapshot);
      checkpoints.set(end,snapshot);
      cuts.push(end);
    }
    assert.deepEqual(stream.committed().arguments,input);
    schedules.push({width,every,cuts});
  }
  argumentCases.push({raw,schedules,snapshots:Array.from({length:raw.length},(_,i)=>checkpoints.get(i+1))});
}
const recoveryCases=[];
for (const cut of [1,10,15,21,24,26]) {
  const raw=argumentCases[2].raw;
  const stream=pi.setup();
  stream.argument(raw.slice(0,cut));
  stream.commit();
  stream.argument(raw.slice(cut));
  stream.commit(true);
  const entries=[];
  const change=stream.tracker.beginChange();
  await pi.convertPartial({doc:()=>({models:{}}),appendEntry:(kind,id,entry)=>entries.push(entry)},change.state,1);
  assert.equal(entries.length,1);
  const block=entries[0].model[0].content[1];
  assert.equal(entries[0].model[0].stopReason,'aborted');
  assert.equal(JSON.stringify(block.arguments),argumentCases[2].snapshots[cut-1]);
  recoveryCases.push({prefix:raw.slice(0,cut),id:block.id,name:block.name,arguments:JSON.stringify(block.arguments)});
  stream.commit();
  assert.deepEqual(stream.committed().arguments,JSON.parse(raw));
}
const argPath=new URL('../hashish/internal/durable/testdata/pi-partial-tools.json',import.meta.url);
const argContent=JSON.stringify({revision,argumentCases,recoveryCases},null,2)+'\n';
if (mode==='--write') writeFileSync(argPath,argContent);
else assert.equal(readFileSync(argPath,'utf8'),argContent,'Durable tool partials changed');
console.log('Tool arguments',argumentCases.flatMap(c=>c.schedules).length,'schedules',
  argumentCases.flatMap(c=>c.snapshots).length,'prefixes',recoveryCases.length,'interruptions',mode);

const prompt='Summarize the rollout.';
const textOf=message=>message.content[0].text;
const assistant=(text,stopReason)=>({
  role:'assistant',provider:'local',model:'demo',stopReason,
  content:text ? [{type:'text',text}] : [],
  usage:{input:0,output:0,totalTokens:0,cacheRead:0,cacheWrite:0,
    cost:{input:0,output:0,total:0,cacheRead:0,cacheWrite:0}},
});
async function trace(name,deltas,end,answer='') {
  const entries=[{model:[{role:'user',content:[{type:'text',text:prompt}]}]}];
  const tracker=pi.track({generation:{attempt:1}});
  const ledger={models:{}}, previews=[], errors=[];
  const partial=assistant('','pending');
  const terminal=assistant(end==='complete' ? answer : '',end==='complete' ? 'stop' : 'aborted');
  let tick, next;
  const events={
    async *[Symbol.asyncIterator]() {
      yield {type:'start',partial};
      assert.equal(tick,undefined);
      partial.content.push({type:'text',text:''});
      for (const update of deltas) {
        // Several provider events share a timer. Advance it once per preview.
        for (const delta of update) {
          partial.content[0].text+=delta;
          yield {type:'text_delta',contentIndex:0,delta,partial};
        }
        const flush=tick;
        tick=undefined;
        flush();
        await setImmediate();
        assert.deepEqual(errors,[]);
        previews.push(textOf(tracker.value.generation.message));
      }
      if (end==='complete') {
        // The terminal message may overtake a pending preview. Its timer
        // must be cancelled before we can commit the final entry.
        const prefix=partial.content[0].text;
        assert.ok(answer.startsWith(prefix));
        if (prefix && answer.length>prefix.length) {
          partial.content[0].text=answer;
          yield {type:'text_delta',contentIndex:0,delta:answer.slice(prefix.length),partial};
          assert.equal(typeof tick,'function');
        }
        yield {type:'done',reason:'stop',message:terminal};
      } else {
        yield {type:'error',reason:'aborted',error:terminal};
      }
    },
    result:()=>terminal,
  };
  const runtime={
    conversationId:1, signal:new AbortController().signal, now:()=>0,
    settings:{progress:pi.DEFAULT_PROGRESS_POLICY,retry:pi.DEFAULT_RETRY_POLICY},
    models:{streamSimple:()=>events}, report:error=>errors.push(error),
    setTimer(callback,ms) {
      assert.equal(ms,100);
      assert.equal(tick,undefined);
      tick=callback;
      return ()=>{tick=undefined;};
    },
    async commit(write) {
      const change=tracker.beginChange();
      next=await write({
        doc:kind=>kind===pi.LiveDoc ? change.state : ledger,
        appendEntry:(kind,id,entry)=>{assert.equal(kind,pi.AssistantEntry);entries.push(entry);},
      });
      tracker.adopt(change.prepare());
    },
  };
  const result=await pi.streamResponse(runtime,{},entries[0].model,{},1,{});
  assert.equal(tick,undefined);
  if (end==='restart') {
    await pi.interrupted(runtime,{phase:'request',attempt:1},{});
    assert.equal(next.checkpoint.phase,'retry');
    assert.equal(tracker.value.generation.message,undefined);
  }
  // Project only the assistant entry and the live generation. No run hooks,
  // inbox or scheduler are needed to settle these isolated text examples.
  await runtime.commit(async tx=>{
    const state=tx.doc(pi.LiveDoc);
    if (end==='abort') await pi.convertPartial(tx,state,1);
    else await pi.appendAssistant(tx,1,end==='restart' ? assistant(answer,'stop') : result);
    await pi.endRun(tx,state,1,1,{});
  });
  assert.equal(tracker.value.generation,undefined);
  const aborted=entries.flatMap(entry=>entry.model).filter(m=>m.stopReason==='aborted').map(textOf);
  assert.equal(aborted.length,end!=='complete' && previews.length ? 1 : 0);
  const context=entries.flatMap(entry=>pi.contribute(entry)).map(textOf);
  assert.deepEqual(context,answer ? [prompt,answer] : [prompt]);
  return {name,prompt,deltas,previews,end,answer,aborted:aborted[0]??'',context};
}
const traces=[
  await trace('complete immediately',[],'complete','Ready.'),
  await trace('complete at preview',['Roll','out',' ready.'],'complete','Rollout ready.'),
  await trace('extend preview',['Tests',' passed.','\nDeploy'],'complete','Tests passed.\nDeploy on Friday.'),
  await trace('abort before progress',[],'abort'),
  await trace('abort after progress',['Verify',' Montréal',' 📦'],'abort'),
  await trace('restart before progress',[],'restart','Review complete.'),
  await trace('restart after progress',['Review',' 東京',' 🚦','\nPhase 2'],'restart','New review pending.'),
];
const path=new URL('../hashish/internal/durable/testdata/pi-partial.json',import.meta.url);
const content=JSON.stringify({revision,traces},null,2)+'\n';
if (mode==='--write') writeFileSync(path,content);
else assert.equal(readFileSync(path,'utf8'),content,'Durable partial oracle changed');
console.log('Durable partials:',traces.length,'traces and',traces.flatMap(t=>t.previews).length,'previews',mode);

// Feed the pinned event queue directly. Count only visible text emitted
// before termination. The local fixture uses a clean early EOF to represent
// transport loss, which Pi describes with an error event and a partial.
const types=blob('ai/src/types.ts');
for (const name of ['text_delta','done','error']) assert.ok(types.includes('type: "'+name+'"'));
const js=stripTypeScriptTypes(blob('ai/src/utils/event-stream.ts'));
assert.doesNotMatch(js,/\bimport\s*[(.'"]|^\s*import\s/m);
const {createAssistantMessageEventStream}=await import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));
await compareBlocks(pi,createAssistantMessageEventStream,revision,mode);
async function exchange(parts,stopReason) {
  const stream=createAssistantMessageEventStream();
  const partial=assistant('','stop');
  if (parts.length) {
    partial.content.push({type:'text',text:''});
    stream.push({type:'start',partial});
    stream.push({type:'text_start',contentIndex:0,partial});
    for (const delta of parts) {
      partial.content[0].text+=delta;
      stream.push({type:'text_delta',contentIndex:0,delta,partial});
    }
    stream.push({type:'text_end',contentIndex:0,content:textOf(partial),partial});
  }
  const message=assistant(parts.join(''),stopReason);
  if (stopReason==='stop') stream.push({type:'done',reason:stopReason,message});
  else stream.push({type:'error',reason:stopReason,error:message});
  stream.push({type:'text_delta',contentIndex:0,delta:'ignored after terminal',partial});
  const deltas=[];
  let end;
  for await (const event of stream) {
    if (event.type==='text_delta' && event.delta) deltas.push(event.delta);
    if (event.type==='done' || event.type==='error') end=event.type;
  }
  assert.deepEqual(deltas,parts.filter(Boolean));
  assert.equal(await stream.result(),message);
  const outcome=end==='done' ? 'completed' : message.stopReason==='aborted' ? 'interrupted' : 'failed';
  return {deltas,end,stopReason,outcome};
}
const streams=[
  await exchange(['Parcel ','review ','ready.'],'stop'),
  await exchange(['Hold',' dispatch.'],'aborted'),
  await exchange([],'error'),
];
const file=new URL('../test/integration/pi-streams.json',import.meta.url);
const payload=JSON.stringify({revision,streams},null,2)+'\n';
if (mode==='--write') writeFileSync(file,payload);
else assert.equal(readFileSync(file,'utf8'),payload,'Assistant stream oracle changed');
console.log('Assistant event streams:',streams.length,'terminal traces',mode);
