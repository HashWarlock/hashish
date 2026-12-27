// Run Pi's real trace boundaries and publication logic over the V host's
// checkpoint vocabulary. The fixture supplies storage outcomes, not a Pi
// model, sandbox, scheduler loop or clock. Never run code from the worktree.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo,mode]=process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length!==4)
  throw Error('Usage: node scripts/vroom-turn-telemetry-conformance.mjs <pi-repository> --check|--write');
const {revision}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[0-9a-f]{40}$/);
function source(path) {
  return execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',revision+':packages/'+path],
    {encoding:'utf8'});
}
function section(text,from,until) {
  const start=text.indexOf(from), end=until?text.indexOf(until,start):text.length;
  assert.ok(start>=0 && end>start,'Missing pinned declaration '+from);
  return text.slice(start,end);
}
const index=source('telemetry/src/index.ts');

const scheduler=source('durable/src/harness/scheduler.ts');
const submissions=source('durable/src/harness/submissions.ts');
const session=source('durable/src/session/session.ts');
const tool=source('durable/src/harness/tool.ts');
const js=stripTypeScriptTypes([
  section(index,'export function defineTelemetrySchema','type AttributeDefinitionValue'),
  section(index,'function bindTypedSpanStarter','export type {'),
  section(source('telemetry/src/metrics.ts'),'export function createTypedMetrics'),
  source('telemetry/src/noop.ts'),
  section(source('telemetry/src/memory.ts'),'export interface RecordedTelemetryEvent'),
  section(source('durable/src/harness/telemetry.ts'),'const entry ='),
  section(source('durable/src/harness/harness.ts'),'function safeReport(','/**'),
  'function withTelemetry(telemetry,context){return {...context,telemetry}}',
  'function ownedSlice(text,start,end){return text.slice(start,end)}',
  'export class Probe { #resume(){} #resumed=new Set(); #closing=false;',
  ' #commitListeners=new Set(); #internalListeners=new Set(); #telemetry=new InMemoryTelemetryContext();',
  ' #activeMetric; #durationMetric; #report=safeReport(undefined,this.#telemetry);',
  ' constructor(){',section(scheduler,'const metrics = createTypedMetrics(this.#telemetry.', 'this.#durationMetric ='),
  section(scheduler,'this.#durationMetric =',';'),'; }',
  section(submissions,'#traced(\n','/** Handle').replace('#traced(', 'submit('),
  section(scheduler,'#phase<T>(', '/**').replace('#phase<T>(', 'phase<T>('),
  section(scheduler,'#countActive(delta:', '/**').replace('#countActive(', 'count('),
  ' publish(writes,context){const changes=undefined;',
  section(session,'for (const write of writes) {\n\t\t\tswitch (write.type) {\n\t\t\t\tcase "entry":\n\t\t\t\t\tthis.#event', 'if (changes === undefined)'),
  '}',section(session,'#event(name: string,','/**'),
  ' checkpoint(invocation,current,next){let checkpoint;',
  section(scheduler,'if (next?.status === "running" && current.state.checkpoint.phase','// A task that ends'),
  section(scheduler,'if (checkpoint !== undefined) {\n\t\t\t\t\tinvocation.context.telemetry.addEvent', '\n\t\t\t},'),
  '} replay(context,name,replayed){',section(tool,'if (replayed) {\n\t\tcontext.telemetry.addEvent','return id!'),
  '} resume(id){this.#resumed.add(id)} get telemetry(){return this.#telemetry}',
  ' report(info,context){this.#report(Error("private-diagnostic"),info,context)} }',
].join('\n'),{mode:'strip'});
assert.doesNotMatch(js,/^import\s/m);
const {Probe}=await import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));
async function scenario(notes) {
  const probe=new Probe(), memory=probe.telemetry;
  const task='pi.generation';
  const entry=(id,kind)=>({type:'entry',value:{id,kind}});
  const settlement=(id,status,answer)=>({type:'submission',value:{id,status,answer}});
  async function input(id,caller=memory) {
    await probe.submit(1,{type:'input'},{telemetry:caller},async span=>{
      probe.publish([entry(id+1,'pi.user')],{telemetry:span});
      probe.count(1,task);
      return {id,status:'placed'};
    });
    return memory.getSpans().at(-1).context;
  }
  const running=phase=>({status:'running',checkpoint:{phase}});
  async function invoke(id,trace,phase,next,writes=[],mode='run',replay=false) {
    const current={id,trace,kind:task,state:running(phase)};
    const state=['completed','aborted','faulted'].includes(next)
      ? {status:'terminal',outcome:{status:next,error:{message:'private-diagnostic'}}} : running(next);
    const invocation={mode,context:{telemetry:memory},record:{state}};
    await probe.phase(invocation,current,async()=>{
      probe.replay(invocation.context,'review',replay);
      if (next==='faulted') probe.report({kind:'task_error',task:{id}},invocation.context);
      probe.publish(writes,invocation.context);
      probe.checkpoint(invocation,current,state);
      if (state.status==='terminal' && next!=='faulted') probe.count(-1,task);
    });
  }
  if (notes) {
    const trace=await input(3);
    await assert.rejects(probe.submit(1,{type:'continue'},{telemetry:memory},async()=>{
      throw Error('ConversationBusy');
    }),/ConversationBusy/);
    const context={telemetry:memory.propagation.extract(trace)};
    await probe.submit(1,{type:'write'},context,async span=>{
      probe.publish([entry(7,'app.note'),settlement(6,'done')],{telemetry:span});
      return {id:6,status:'done'};
    });
    await invoke(3,trace,'model','completed',[entry(9,'pi.assistant'),settlement(3,'done',9)]);
    await probe.submit(1,{type:'continue'},context,async()=>{
      probe.count(1,task);
      return {id:11,status:'placed'};
    });
    const continuation=memory.getSpans().at(-1).context;
    probe.count(-1,task);
    probe.resume(11);
    probe.count(1,task);
    await invoke(11,continuation,'model','completed',[entry(13,'pi.assistant'),settlement(11,'done',13)]);
  } else {
    const first=await input(3);
    await invoke(3,first,'model','tools',[entry(6,'pi.assistant')]);
    await invoke(3,first,'tools','afterTools',[entry(8,'pi.tool-result')]);
    probe.count(-1,task);
    probe.resume(3);
    probe.count(1,task);
    await invoke(3,first,'afterTools','model',[],'run',true);
    await invoke(3,first,'model','completed',[entry(11,'pi.assistant'),settlement(3,'done',11)]);
    const second=await input(13,memory.propagation.extract(first));
    await invoke(13,second,'model','aborted',[settlement(13,'unanswered')],'abort');
    const third=await input(17);
    await invoke(17,third,'model','faulted');
    probe.count(-1,task);
  }
  const rows=memory.getSpans();
  const address=context=>rows.findIndex(span=>JSON.stringify(span.context)===JSON.stringify(context));
  const spans=rows.map(span=>{
    assert.ok(span.settled);
    return {name:span.name,attributes:span.attributes,parent:address(span.parentContext),
      links:span.links.map(link=>address(link.context)),status:span.status.status,events:span.events};
  });
  const metrics=memory.getMetrics().map(({kind,name,attributes,value,unit})=>{
    if (kind==='histogram') assert.ok(value>=0 && unit==='ms');
    return {kind,name,attributes,...(kind==='histogram'?{unit}:{value})};
  });
  return {spans,metrics};
}
const {spans,metrics}=await scenario(false);
const notes=await scenario(true);
assert.deepEqual(notes.spans.map(s=>s.parent),[-1,-1,0,0,-1,4]);
assert.deepEqual(notes.spans[4].links,[0]);
assert.deepEqual(spans.map(s=>s.parent),[-1,0,0,0,0,-1,5,-1,7]);
assert.equal(spans.length,9);
assert.equal(metrics.length,15);
assert.deepEqual(spans[5].links,[0]);
const path=new URL('../hashish/internal/durable/testdata/pi-turn-telemetry.json',import.meta.url);
const content=JSON.stringify({revision,spans,metrics,notes},null,2)+'\n';
if (mode==='--write') writeFileSync(path,content);
else assert.equal(readFileSync(path,'utf8'),content,'Turn signal boundaries changed');
const all=[...spans,...notes.spans];
console.log('Durable turn telemetry',all.length,'spans',all.flatMap(s=>s.events).length,'events',
  metrics.length+notes.metrics.length,'samples',mode);
