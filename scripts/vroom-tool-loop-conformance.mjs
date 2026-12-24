// Node 24. Execute synthetic sequential reads through pinned Pi tool tasks.
import assert from 'node:assert/strict';
import {readFileSync,writeFileSync} from 'node:fs';
import {toolReference,runToolTurns} from './vroom-tool-loop-reference.mjs';

const [repo,mode]=process.argv.slice(2);
if (!repo||!['--check','--write'].includes(mode)||process.argv.length!==4)
  throw Error('Usage: node scripts/vroom-tool-loop-conformance.mjs <pi-repository> --check|--write');
const {pi,revision}=await toolReference(repo);
const data=new URL('../hashish/internal/durable/testdata/',import.meta.url);
const catalog=JSON.parse(readFileSync(new URL('pi-tool-call.json',data)));
assert.equal(catalog.revision,revision);

async function trace(limit,count,recoverAt=0,capped=false) {
  const executed=[];
  const tools=catalog.schemas.map(({name,parameters})=>({
    name,parameters,description:name,replay:'safe',
    execute(args,api) {
      const turn=executed.push(api.callId);
      return {output:[{type:'text',text:JSON.stringify({name,...args,turn})}]};
    },
  }));
  const calls=Array.from({length:count},(_,i)=>{
    const turn=i+1;
    const {name,step}=catalog.schemas[(turn+limit-2)%catalog.schemas.length];
    const args=step==='context.get'?{id:'component:demo-'+turn}:{query:'inventory '+turn,limit:turn};
    return {name,args};
  });
  const {entries,reason,settlements,totals}=await runToolTurns(pi,{tools,calls,limit,recoverAt,capped});
  const responses=entries.filter(entry=>entry.kind==='pi.assistant');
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
