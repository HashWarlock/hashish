// Node 24. Run Pi's single-call admission and recovery phases against an
// in-memory transaction. Capture the boundary before execution. No tool,
// provider, package install, network or external process is invoked by Pi.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {registerHooks,stripTypeScriptTypes} from 'node:module';

const [repo,mode]=process.argv.slice(2);
if (!repo||!['--check','--write'].includes(mode)||process.argv.length!==4)
  throw Error('Usage: node scripts/vroom-tool-call-conformance.mjs <pi-repository> --check|--write');
const {revision,projects}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[0-9a-f]{40}$/);
const git=(...args)=>execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'},
});
const root=revision+':packages/';
for (const name of ['durable','chord'])
  assert.equal(git('rev-parse','--verify',root+name).trim(),projects['packages/'+name].tree);
const blob=path=>git('cat-file','blob',root+path);
function excerpt(source,marker,end='\n}') {
  const start=source.indexOf(marker),stop=source.indexOf(end,start);
  assert.ok(start>=0 && stop>start,'Missing pinned declaration '+marker);
  return source.slice(start,stop+end.length);
}
const harness=name=>blob('durable/src/harness/'+name+'.ts');
const tool=harness('tool'),live=harness('live'),generation=harness('generation');
// The task and generation handlers stay intact. The three adapters stop
// at the point they would run code, reject a call or settle an interruption.
const oracle=[
  'import {copyJson} from "./chord/src/json.ts";',
  'import {getCurrentTools} from "./ai/src/utils/transcript.ts";',
  'import {validateToolArguments} from "./ai/src/utils/validation.ts";',
  'import {defineTask} from "./durable/src/tasks.ts";',
  'import {AssistantEntry} from "./durable/src/entries.ts";',
  'import {errorMessage} from "./durable/src/errors.ts";',
  'import {recordUsage,UsageDoc} from "./durable/src/harness/usage.ts";',
  'import {defineDoc} from "./durable/src/documents.ts";',
  excerpt(live,'export const LiveDoc =','\n});'),
  excerpt(live,'export const PROGRESS_COMMIT:',';'),
  ...['cutOffTooOften','cutOffCount','salvageable','findSlot','clearProgress','clearOutput']
    .map(name=>excerpt(live,'export function '+name+'(')),
  excerpt(live,'function nestedSlot('),
  excerpt(generation,'async function startToolRound('),
  excerpt(generation,'function createToolTask('),
  excerpt(generation,'async function appendAssistant('),
  excerpt(tool,'export const ToolTask =','\n});'),
  ...['commitIntent','readCall','resolveTool','toolForLimits','missingTool','endCutOff']
    .map(name=>excerpt(tool,'async function '+name+'(')),
  ...['isUnoffered','resolvedCall','renamed','prepare','validate','invalid','toolDiagnostic','intendedAt','intendedOf']
    .map(name=>excerpt(tool,'function '+name+'(')),
  excerpt(tool,'export function harnessError('),
  'function run(runtime,input,call,tool,args) {runtime.execute(call,tool,args)}',
  'function reject(runtime,input,call,tool,result) {runtime.reject(result.diagnostics[0].code)}',
  'function settleFromSlot(runtime,input,call,hooks,ending,code) {runtime.interrupt(ending,code)}',
  'export {startToolRound,AssistantEntry,UsageDoc};',
].join('\n');
const aliases=new Map([
  ['@earendil-works/chord/json','pin:/chord/src/json.ts'],
  ['@earendil-works/pi-schema','pin:/schema/src/index.ts'],
  ['@earendil-works/pi-schema/formats','pin:/schema/src/formats/index.ts'],
]);
const hooks=registerHooks({
  resolve(specifier,{parentURL}) {
    const url=aliases.get(specifier)??new URL(specifier,parentURL).href;
    assert.match(url,/^pin:\/(?:oracle|(?:durable|chord|ai|schema)\/src\/[a-z0-9_./-]+)\.ts$/);
    return {url,shortCircuit:true};
  },
  load(url) {
    const source=url==='pin:/oracle.ts'?oracle:blob(url.slice('pin:/'.length));
    return {format:'module',source:stripTypeScriptTypes(source),shortCircuit:true};
  },
});
const pi=await import('pin:/oracle.ts').finally(()=>hooks.deregister());
const {definition}=pi.ToolTask;
assert.equal(definition.name,'pi.tool');
assert.equal(definition.version,5);
assert.deepEqual(definition.initial(),{phase:'call'});

const text={type:'string',pattern:'\\S'};
const integer=(minimum,maximum)=>({type:'integer',minimum,maximum});
const parameters=(key,fields)=>({type:'object',properties:{[key]:text,...fields},required:[key],additionalProperties:false});
const query={kind:text,limit:integer(1,50)};
const schemas=[
  {step:'context.query',name:'find',parameters:parameters('query',query)},
  {step:'context.get',name:'inspect',parameters:parameters('id',{limit:integer(4,16384),offset:integer(0,2147483647)})},
  {step:'context.build',name:'prepare_context',parameters:parameters('query',{
    ...query,depth:integer(0,3),budgetBytes:integer(1024,65536),
  })},
];
const calls=[],recoveries=[],coercions=[];
const limit=3;
const context={telemetry:{setAttributes(){}}};
const registration=(schema,name,replay)=>({name,description:name,parameters:schema.parameters,...(replay?{replay}:{})});
const tools=(schema,name,replay)=>name?[registration(schema,name,replay)]:[];

// Each test combines a historical offer with the current registration.
// Reading a task's call uses the same assistant entry that created it.
async function admission(schema,args,{offered=true,candidate=schema.name,policy='safe',restarts=0,coercion=false}={}) {
  const {name}=schema;
  const call={id:'call_1',type:'toolCall',name,arguments:args};
  const message={role:'assistant',provider:'fixture',model:'local',stopReason:'toolUse',
    content:[call],timestamp:123,usage:{input:9,output:2,totalTokens:11}};
  const declaration=registration(schema,name,policy);
  const messages=[{role:'system',toolsAdded:[declaration]}];
  if (!offered) messages.push({role:'system',toolsRemoved:[{name}]});
  const live=pi.LiveDoc.definition.initial(),usage=pi.UsageDoc.definition.initial();
  let input,entry,checkpoint,decision;
  const tx={
    async doc(token,id) {
      assert.equal(id,4);
      if (token===pi.UsageDoc) return usage;
      assert.equal(token,pi.LiveDoc);
      return live;
    },
    async appendEntry(token,id,draft) {
      assert.equal(token,pi.AssistantEntry);
      assert.equal(id,4);
      entry={...draft,id:15};
      return entry;
    },
    async createTask(task,value,options) {
      assert.equal(task,pi.ToolTask);
      assert.deepEqual(options.ownership,{kind:'task',taskId:3});
      assert.equal(input,undefined);
      input=value;
      return 5;
    },
  };
  const runtime={
    conversationId:4,taskId:3,settings:{restartLimit:limit},
    agent:async()=>({tools:tools(schema,candidate,policy)}),
    hooks:{async each(kind){assert.equal(kind,'beforeTool')}},
    async entry(token,id) {
      assert.equal(token,pi.AssistantEntry);
      assert.equal(id,15);
      return entry;
    },
    async commit(callback,ctx,options) {
      assert.equal(ctx,context);
      const next=await callback(tx);
      if (this.taskId===3) {
        assert.deepEqual(next.on,[5]);
        assert.equal(next.policy,'allSettled');
        assert.equal(next.status,'waiting');
      } else if (options) {
        assert.equal(options.persistence.kind,'deferred');
        assert.equal(live.tools[0].status,'running');
        assert.equal(next,undefined);
      } else {
        assert.equal(next.status,'running');
        assert.equal(checkpoint,undefined);
        checkpoint=structuredClone(next.checkpoint);
      }
    },
    reject(code){decision=code},
    interrupt(ending,code){assert.equal(ending.status,'failed');decision=code},
    execute(resolved,tool,final) {
      assert.equal(resolved.name,tool.name);
      assert.deepEqual(checkpoint,{phase:'execute',arguments:final,replay:policy||'unsafe'});
      if (coercion) assert.notDeepEqual(final,args);
      else assert.deepEqual(final,args,'Fixture expects no schema coercion');
      decision='execute';
    },
  };
  await pi.startToolRound(runtime,{messages},message,[call],context);
  assert.equal(input.unoffered===true,!offered);
  runtime.taskId=5;
  await definition.phases.call({input,state:{checkpoint:definition.initial()},restarts},runtime,context);
  assert.ok(['execute','tool_unavailable','invalid_arguments','restart_limit'].includes(decision));
  assert.equal(!!checkpoint,decision==='execute');
  if (coercion) {
    assert.equal(decision,'execute');
    coercions.push({step:schema.step,args,normalized:checkpoint.arguments});
    return;
  }
  calls.push({step:schema.step,requested:name,candidate,offered,policy,args,restarts,decision,
    ...(checkpoint?{saved:checkpoint.replay}:{})});
  return {input,checkpoint,entry,admission:calls.length-1};
}

async function recover(schema,first,candidate,current,restarts,lost) {
  const {input,checkpoint,entry}=first;
  const {name}=schema;
  const original=structuredClone(checkpoint);
  const slot={callId:input.callId,taskId:5,name,status:lost?'pending':'running'};
  if (!lost) Object.assign(slot,{output:'partial',details:{n:1},diagnostics:[],droppedBytes:2,droppedLines:1});
  const live={tools:[slot]};
  let decision,commits=0;
  const runtime={
    conversationId:4,taskId:5,settings:{restartLimit:limit},
    agent:async()=>({tools:tools(schema,candidate,current)}),
    async entry(token,id){assert.equal(token,pi.AssistantEntry);assert.equal(id,15);return entry},
    async commit(callback,ctx) {
      assert.equal(ctx,context);
      commits++;
      await callback({async doc(token,id){assert.equal(token,pi.LiveDoc);assert.equal(id,4);return live}});
    },
    execute(call,tool,final) {
      assert.equal(tool.name,name);
      assert.deepEqual(final,original.arguments);
      assert.deepEqual(slot,{callId:input.callId,taskId:5,name,status:'running'});
      decision='execute';
    },
    interrupt(ending,code){assert.equal(ending.status,'failed');decision=code},
  };
  await definition.phases.execute({input,state:{checkpoint},restarts},runtime,context);
  assert.deepEqual(checkpoint,original);
  assert.ok(['execute','interrupted','restart_limit'].includes(decision));
  assert.equal(commits,Number(decision==='execute'));
  recoveries.push({admission:first.admission,candidate,current,restarts,lost,decision});
}

for (const schema of schemas) {
  const {name,step}=schema;
  const get=step==='context.get',key=get?'id':'query';
  const args={[key]:'review/部署'};
  const edges=[{}, {[key]:''}, {[key]:'   '}, {...args,extra:'unknown'}];
  for (const [field,rule] of Object.entries(schema.parameters.properties)) {
    if (rule.type==='integer') for (const n of [rule.minimum-1,rule.minimum,rule.maximum,rule.maximum+1])
      edges.push({...args,[field]:n});
  }
  if (!get) edges.push({...args,kind:'component'},{...args,kind:''});
  for (const values of edges) await admission(schema,values);
  // Pi repairs these inputs. The stricter V broker refuses them without
  // invoking the action. Record this boundary separately from parity.
  for (const values of [{...args,limit:4.5},{...args,limit:'4'},{[key]:42}])
    await admission(schema,values,{coercion:true});
  for (const candidate of [name,name.toUpperCase(),name+'-other','']) {
    for (const offered of [false,true]) await admission(schema,args,{candidate,offered});
  }
  for (const restarts of [1,2,3,4]) await admission(schema,args,{restarts});
  for (const policy of ['safe','unsafe','']) {
    const first=await admission(schema,args,{policy});
    const registrations=[[name,'safe'],[name,'unsafe'],[name,''],[name.toUpperCase(),'safe'],['','']];
    for (const [candidate,current] of registrations)
      for (const restarts of [1,2,3,4]) for (const lost of [false,true])
        await recover(schema,first,candidate,current,restarts,lost);
  }
}
const rows=list=>list.map(row=>'    '+JSON.stringify(row)).join(',\n');
const encoded='{"revision":'+JSON.stringify(revision)+',"restart_limit":'+limit+',\n  "schemas":[\n'+rows(schemas)+
  '\n  ],\n  "calls":[\n'+rows(calls)+'\n  ],\n  "recoveries":[\n'+rows(recoveries)+
  '\n  ],\n  "coercions":[\n'+rows(coercions)+'\n  ]\n}\n';
const path=new URL('../hashish/internal/durable/testdata/pi-tool-call.json',import.meta.url);
if (mode==='--write') writeFileSync(path,encoded);
else assert.equal(readFileSync(path,'utf8'),encoded,'Durable tool replay decisions changed');
console.log('Durable tool call',calls.length,'admissions,',recoveries.length,'recovery decisions,',
  recoveries.filter(row=>row.decision==='execute').length,'reruns,',coercions.length,'strict-input differences',mode);
