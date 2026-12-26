// Node 24. Run the pinned Durable ledger functions and Chord copyJson
// against in-memory conversation documents. No host or model is started.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';

const [repo,mode] = process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length !== 4)
  throw Error('Usage: node scripts/vroom-usage-conformance.mjs <pi-repository> --check|--write');
const {revision,projects}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[0-9a-f]{40}$/);
const git=(...args)=>execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'},
});
assert.equal(git('cat-file','-t',revision).trim(),'commit');
function blob(project,file) {
  const root=revision+':'+project;
  assert.equal(git('rev-parse','--verify',root).trim(),projects[project].tree);
  return git('cat-file','blob',root+'/src/'+file);
}
const usage=blob('packages/durable','harness/usage.ts');
const begin=usage.indexOf('export type UsageState =');
assert.ok(begin>0);
const generation=blob('packages/durable','harness/generation.ts');
const start=generation.indexOf('async function appendAssistant(');
const end=generation.indexOf('\n}',start);
assert.ok(start>0 && end>start);
const text=[blob('packages/chord','json.ts'),'const defineDoc = spec => spec;',usage.slice(begin),
  'const AssistantEntry = "assistant";',generation.slice(start,end+2),'export {appendAssistant};'].join('\n');
const js=stripTypeScriptTypes(text,{mode:'strip'});
assert.doesNotMatch(js,/\bimport\s*[(.'"]|^\s*import\s/m);
const pi=await import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));
assert.deepEqual(pi.UsageDoc.initial(),{models:{},tools:{}});
assert.equal(pi.UsageDoc.fork,'initial');
assert.equal(pi.UsageDoc.scope,'conversation');

// Preserve optional zeroes and missing properties. For the V fixture only,
// change counter names to snake case. Tool and model keys are never changed.
const view=u=>({
  input:u.input,output:u.output,cache_read:u.cacheRead,cache_write:u.cacheWrite,
  cache_write_1h:u.cacheWrite1h,reasoning:u.reasoning,image_output:u.imageOutput,
  total_tokens:u.totalTokens,cost:{
    input:u.cost.input,output:u.cost.output,cache_read:u.cost.cacheRead,
    cache_write:u.cost.cacheWrite,total:u.cost.total,total_from_provider:u.cost.totalFromProvider,
  },
});
const table=records=>Object.fromEntries(Object.entries(records).map(([key,u])=>[key,view(u)]));
const ledger=state=>({models:table(state.models),tools:table(state.tools)});

const samples=Array.from({length:8},(_,i)=>({
  input:i*3,output:i+16,cacheRead:i*2,cacheWrite:10+i,
  cacheWrite1h:i&1 ? i-1:undefined,
  reasoning:i&2 ? i-2:undefined,
  imageOutput:i&4 ? i-4:undefined,
  totalTokens:i*7+26,
  cost:{
    input:i/128,output:(i+4)/64,cacheRead:i/1024,cacheWrite:i/32,
    total:(i+7)/32,totalFromProvider:[undefined,true,false][i%3],
  },
}));
const pairs=[];
for(const [left,a] of samples.entries()) for(const [right,b] of samples.entries()) {
  const total=structuredClone(a);
  pi.addUsage(total,b);
  pairs.push({left,right,expected:view(total)});
}
assert.equal(pairs.length,64);
const sum=pi.UsageDoc.initial(), groups=[];
async function conversation(name,items) {
  const state=pi.UsageDoc.initial();
  // Emulate the draft's own-key writes, including names from
  // harness-inbox.test.ts. Plain JS __proto__ assignment is a setter.
  for (const bucket of Object.values(state))Object.setPrototypeOf(bucket,null);
  const tx={doc:(doc,id)=>{
    assert.equal(doc,pi.UsageDoc);
    assert.equal(id,name);
    return state;
  }};
  const records=[];
  for (const [bucket,key,sample] of items) {
    const input=structuredClone(samples[sample]);
    await pi.recordUsage(tx,name,bucket,key,input);
    assert.ok(Object.hasOwn(state[bucket],key));
    const saved=state[bucket][key];
    assert.notEqual(saved.cost,input.cost);
    for(const field of ['reasoning','imageOutput','cacheWrite1h'])
      if(saved[field]===undefined)assert.ok(!Object.hasOwn(saved,field));
    records.push({bucket,name:key,sample,after:view(saved)});
  }
  pi.addUsageState(sum,state);
  groups.push(JSON.parse(JSON.stringify({name,records,state:ledger(state),sum:ledger(sum)})));
}
const special=['constructor','__proto__','toString'];
await conversation('empty',[]);
await conversation('special tool names',special.flatMap(key=>[['tools',key,0],['tools',key,7]]));
await conversation('model and tool namespaces',[
  ['models','model.local/mini',0],['tools','model.local/mini',4],
  ['models','model.local/mini',3],['models','model.local/mini',7],
  ['models','model.local/owner/Other:4b@v2',2],['tools','map.read',0],
]);
await conversation('fresh fork',[]);
await conversation('same keys after fork',[
  ['models','model.local/mini',1],['tools','map.read',6],
  ['models','model.remote/mini',5],['models','model.remote/mini',4],
  ...special.map((key,i)=>['tools',key,i+2]),
]);
for(let i=0;i<8;i++) {
  await conversation('split '+i,Array.from({length:8},(_,j)=>[
    j%2?'models':'tools',j%2?'local/agent-'+(j%4):'lookup.'+(j%4),(i+j)%8,
  ]));
}
for(const key of special)assert.ok(Object.hasOwn(sum.tools,key));
const path=new URL('../hashish/internal/durable/testdata/pi-usage.json',import.meta.url);
const lines=list=>list.map(item=>JSON.stringify(item)).join(',\n    ');
const content='{\n  "revision":"'+revision+'",\n  "samples":[\n    '+lines(samples.map(view))+
  '\n  ],\n  "pairs":[\n    '+lines(pairs)+'\n  ],\n  "groups":[\n    '+lines(groups)+'\n  ]\n}\n';
if(mode==='--write')writeFileSync(path,content);
else assert.equal(readFileSync(path,'utf8'),content,'Durable usage fixture differs from pinned Pi');
console.log('Durable usage:',pairs.length,'additions,',groups.flatMap(g=>g.records).length,'records,',
  groups.length,'merges',mode);

// Exercise Pi's real assistant writer. Compare only the input and output
// counters available at the V worker boundary, never inferred provider costs.
const traces=[];
for (const [failed,reply,input,output] of [
  ['mini','mini',19,2],['owner/alpha','mini',31,0],['mini','other',0,0],
  ['other','other',10000000,10000000],
]) {
  const state=pi.UsageDoc.initial(), entries=[];
  const tx={
    doc(doc,id){assert.equal(doc,pi.UsageDoc);assert.equal(id,'retry');return state;},
    appendEntry(type,id,{model:[message]}) {
      assert.equal(type,'assistant');
      assert.equal(id,'retry');
      const key=message.provider+'/'+message.model;
      assert.ok(Object.hasOwn(state.models,key));
      entries.push({model:message.model,inputTokens:message.usage.input,outputTokens:message.usage.output});
    }
  };
  for (const [model,stopReason,i,o] of [[failed,'error',input,output],[reply,'stop',103,17]]) {
    await pi.appendAssistant(tx,'retry',{role:'assistant',provider:'local',model,stopReason,usage:{
      input:i,output:o,cacheRead:0,cacheWrite:0,totalTokens:i+o,
      cost:{input:0,output:0,cacheRead:0,cacheWrite:0,total:0}
    }});
  }
  assert.equal(entries.length,2);
  const models=Object.keys(state.models).sort().map(key=>{
    const u=state.models[key], model=key.slice('local/'.length);
    return {provider:'local',model,attempts:entries.filter(e=>e.model===model).length,
      inputTokens:u.input,outputTokens:u.output,totalTokens:u.totalTokens};
  });
  traces.push({entries,models});
}
const attemptsPath=new URL('pi-attempts.json',path);
const attempts=JSON.stringify({revision,traces},null,2)+'\n';
if(mode==='--write')writeFileSync(attemptsPath,attempts);
else assert.equal(readFileSync(attemptsPath,'utf8'),attempts,'Assistant attempt fixture differs from pinned Pi');
console.log('Durable failed usage:',traces.length,'failure and retry traces',mode);
