// Pi expresses its vocabulary as typed definitions. Exercise the pinned
// adapters with valid observations. Derive the shape tests separately from
// those definitions. The upstream recorder trusts its callers at runtime.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo,mode]=process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length!==4)
  throw Error('Usage: node scripts/vroom-durable-telemetry-conformance.mjs <pi-repository> --check|--write');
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
const js=stripTypeScriptTypes([
  section(index,'export function defineTelemetrySchema','type AttributeDefinitionValue'),
  section(index,'function bindTypedSpanStarter','export type {'),
  section(source('telemetry/src/metrics.ts'),'export function createTypedMetrics'),
  source('telemetry/src/noop.ts'),
  section(source('telemetry/src/memory.ts'),'export interface RecordedTelemetryEvent'),
  section(source('durable/src/harness/telemetry.ts'),'const entry ='),
].join('\n'),{mode:'strip'});
assert.doesNotMatch(js,/^import\s/m);
const pi=await import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));
const schema=pi.DURABLE_TELEMETRY_SCHEMA;
const {spans,metrics,version}=schema;
assert.equal(version,1);
const instruments={counter:'counter',histogram:'histogram',upDownCounter:'up_down_counter'};
const shapes=[];
for (const [name,span] of Object.entries(spans)) {
  assert.deepEqual(span.parents,{kind:'any'});
  assert.equal(span.status.default,'ok');
  shapes.push([{kind:'start',name},span.startAttributes],[{kind:'end',name},span.endAttributes]);
  for (const [event,definition] of Object.entries(span.events)) {
    shapes.push([{kind:'event',name:event,parent:name},definition.attributes]);
  }
}
for (const [name,definition] of Object.entries(metrics)) {
  const kind=instruments[definition.kind];
  assert.ok(kind);
  const measurement={kind,name,value:kind==='histogram'?1.75:1};
  if (definition.unit) measurement.unit=definition.unit;
  assert.ok(Object.values(definition.attributes).every(attr=>attr.cardinality!=='high'));
  shapes.push([measurement,definition.attributes]);
}

// These are synthetic registrations, never task arguments or message bodies.
const sample={'entry.kind':'pi.user','task.name':'pi.generation',phase:'prepare',task:'pi.generation',
  outcome:'next=request','tool.name':'outer','tool.call_id':'call-1',extension:'example'};
function initial(name,spec) {
  if (spec.values) return spec.values[0];
  if (spec.type==='boolean') return false;
  if (spec.type==='number') return name==='attempt'?1:42;
  assert.equal(spec.type,'string');
  assert.ok(Object.hasOwn(sample,name));
  return sample[name];
}
function attrsFor(fields) {
  return Object.fromEntries(Object.entries(fields).map(([key,spec])=>[key,initial(key,spec)]));
}

// ExactTelemetryAttributes excludes extra keys, start/event/metric declarations
// mark required keys, and InferOptionalAttributes makes end updates partial.
function conforms(signal,fields) {
  const {attrs}=signal;
  return Object.keys(attrs).every(key=>Object.hasOwn(fields,key)) &&
    Object.entries(fields).every(([key,spec])=>{
      if (!Object.hasOwn(attrs,key)) return signal.kind==='end'||!spec.required;
      const value=attrs[key];
      return typeof value===spec.type && (!spec.values || spec.values.includes(value));
    });
}

// Round-trip declarations through the actual Pi span and metric adapters.
// Keep the deterministic fields only. No timestamps or generated trace IDs.
async function replay(signal) {
  const {name,kind,attrs,parent}=signal;
  const recorder=new pi.InMemoryTelemetryContext();
  if (['counter','histogram','up_down_counter'].includes(kind)) {
    const api=pi.createTypedMetrics(recorder.metrics,[schema]);
    const instrument=api[metrics[name].kind](name);
    if (kind==='histogram') instrument.record(signal.value,attrs);
    else instrument.add(signal.value,attrs);
    const [record]=recorder.getMetrics();
    assert.equal(instruments[record.kind],kind);
    assert.equal(record.name,name);
    assert.equal(record.unit,signal.unit);
    assert.equal(record.value,signal.value);
    assert.deepEqual(record.attributes,attrs);
    return;
  }
  const spanName=parent??name;
  const begin=kind==='start'?attrs:attrsFor(spans[spanName].startAttributes);
  const start=pi.createTypedSpanStarter(recorder,[schema]);
  await start(spanName,begin,span=>{
    if (kind==='end') span.setAttributes(attrs);
    if (kind==='event') span.addEvent(name,attrs);
  });
  const [record]=recorder.getSpans();
  assert.equal(record.name,spanName);
  assert.equal(record.settled,true);
  assert.equal(record.status.status,spans[spanName].status.default);
  assert.deepEqual(record.attributes,kind==='end'?{...begin,...attrs}:begin);
  assert.deepEqual(record.events,kind==='event'?[{name,attributes:attrs}]:[]);
}

const probes=new Map();
for (const [header,fields] of shapes) {
  const full=attrsFor(fields), names=Object.keys(full);
  const probe=attrs=>{
    const signal={...header,attrs};
    probes.set(JSON.stringify(signal),{signal,accepted:conforms(signal,fields)});
  };
  assert.ok(names.length<=8);
  for (let mask=0;mask<2**names.length;mask++) {
    probe(Object.fromEntries(names.filter((_,i)=>mask&(1<<i)).map(key=>[key,full[key]])));
  }
  for (const [key,spec] of Object.entries(fields)) {
    for (const value of spec.values??[]) probe({...full,[key]:value});
    if (spec.values) probe({...full,[key]:'undeclared'});
    if (spec.type==='boolean') probe({...full,[key]:true});
    for (const value of [null,[],{},spec.type==='string'?false:'1']) probe({...full,[key]:value});
  }
  probe({...full,content:'unlisted'});
  probe({...full,'trace.id':10});
}
const cases=Array.from(probes.values());
const replayed=cases.filter(c=>c.accepted);
for (const test of replayed) await replay(test.signal);
const path=new URL('../hashish/internal/telemetry/testdata/pi-durable-telemetry.json',import.meta.url);
const content=[
  '{',
  '  "revision": '+JSON.stringify(revision)+',',
  '  "version": '+version+',',
  '  "cases": [',
  cases.map(row=>'    '+JSON.stringify(row)).join(',\n'),
  '  ]',
  '}','',
].join('\n');
if (mode==='--write') writeFileSync(path,content);
else assert.equal(readFileSync(path,'utf8'),content,'Durable telemetry vocabulary changed');
console.log('Durable telemetry:',shapes.length,'shapes,',replayed.length,'recorded,',
  cases.length-replayed.length,'schema exclusions,',cases.length,'probes',mode);
