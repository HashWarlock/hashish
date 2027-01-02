// Exercise pinned Pi code over local conversation and task adapters.
// No script text, endpoint, model or plugin installation is evaluated.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {source,evaluate,save,revision} from './lib-pinned-roam.mjs';
import {sessionReference} from './vroom-session-reference.mjs';

const git=(...args)=>execFileSync('git',['--no-replace-objects','-C',process.argv[2],...args],
  {encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}});
const {creation:{compile}}=await sessionReference(git,revision,'export {compile} from "@earendil-works/pi-schema";');
const sub=name=>source('plugins/subagents/'+name+'.ts');
const slice=(text,from,to)=>{
  const i=text.indexOf(from),j=text.indexOf(to,i+from.length);
  assert.ok(i>=0&&j>i,from);
  return text.slice(i,j);
};
const fn=(text,name)=>{
  const head='function '+name+'(';
  const prefix=text.includes('async '+head)?'async ':'';
  return prefix+slice(text,head,'\n}')+'\n}';
};
const identity=x=>x;
const tool=sub('tool'),tasks=sub('tasks'),outcomes=sub('outcome');
const api=source('plugins/harness/reply.ts');
const {replyExtension,ReplyGiven,REPLY_TOOL}=evaluate(api.slice(api.indexOf('export const REPLY_TOOL')),{
  defineTask:identity,defineTool:identity,defineExtension:identity,harnessPlugin:{id:identity},
  hook:(_,body)=>body,hookTask:(task,input)=>({task,input}),GenerationTask:{}
},'{replyExtension,ReplyGiven,REPLY_TOOL}');
const {waitFor,answerOf}=evaluate([fn(tool,'waitFor'),fn(tool,'answerOf')].join('\n'),{},'{waitFor,answerOf}');
const {outcomeOf}=evaluate(outcomes.slice(outcomes.indexOf('const NO_CLOSING =')),{
  REPLY_TOOL,AssistantEntry:'assistant'
},'{outcomeOf}');
const admit=evaluate('function admit(args){'+slice(tool,'const { name, task, location, tools, wait, once, schema }','// `main` names')+
  'return waits;}',{invalid:(_,why)=>Error(why)},'admit');
const rules=[
  {type:'object',properties:{n:{type:'number'}},required:['n']},
  {type:'object',properties:{decision:{type:'string',enum:['hold','release']},
    issues:{type:'array',items:{type:'integer',minimum:0},maxItems:3}},required:['decision','issues'],additionalProperties:false}
];
const admissions=[];
for(const once of [false,true])for(const wait of [false,true])for(const rule of [undefined,rules[0],{type:'array'}]){
  let ok=true;
  try{admit({wait,once,schema:rule});}catch(e){assert.match(e.message,/schema/);ok=false;}
  admissions.push({wait,once,rule:rule?JSON.stringify(rule):'',ok});
}
const {carrier,ASK_REPLY}=evaluate([slice(tasks,'export const ASK_REPLY =','/** The carrier task'),
  ...['carrier','done','settledKey','sleepOn','messageDraft','requestOf'].map(n=>fn(tasks,n))].join('\n'),{
  defineTask:identity,subagentsPlugin:{id:identity},SubmissionSettled:{key:identity},
  outcomeOf,inputDraft:(author,text)=>({author,text}),settlement:rt=>rt.settled,
  senderKey:()=>1,markDelivered:async tx=>{tx.read=true;},archived:async s=>{s.archived=true;}
},'{carrier,ASK_REPLY}');
const worker=sub('test/worker.test');
assert.ok(worker.includes('fauxToolCall("reply", { n: 9 }), fauxToolCall("codemode", { code: script("list", {}) })'));
const suite=[
  ['plain',['Counted','No number'],0,true],
  ['ask',['About three, I think.',[{n:3}]],0,true],
  ['mixed',[[{n:9},null]],0,true],
  ['other-first',[[null,{n:4.25}]],0,false],
  ['first-valid',[[{n:'x'},{n:2},{n:7}]],0,false],
  ['retry-invalid',[[{n:'3'}],[{n:0}]],0,false],
  ['retry-missing',[[{}],'About one.',[{n:1}]],0,true],
  ['two-misses',['Maybe.','No.'],0,false],
  ['typed',[[{decision:'hold',issues:[-1]}],[{decision:'release',issues:[]}]],1,true],
  ['extra',[[{decision:'release',issues:[],extra:true}],[{decision:'hold',issues:[1,2]}]],1,false],
  ['enum',[[{decision:'maybe',issues:[1]}],[{decision:'release',issues:[0]}]],1,true]
];
const cases=[];
for(const [label,rounds,index,once] of suite){
  const rule=rules[index],source={},extension=replyExtension('1',rule);
  const declaration=extension.tools[0],validator=compile(declaration.parameters);
  const phases=carrier(source).phases,inputs=[],generated=[],invalid=[];
  const task={input:{to:1,waits:{reply:true,archive:once}},state:{checkpoint:{attempt:1}}};
  const tx={};
  const runtime={taskId:1,conversation:async()=>({admit:(_,draft)=>inputs.push(draft.text)}),commit:f=>f(tx)};
  let settled;
  for(const round of rounds){
    const results=[];
    const blocks=[];
    let answer;
    if(typeof round==='string'){
      blocks.push({type:'text',text:round});
      generated.push(JSON.stringify({answer:round}));
      answer=true;
    }else{
      const calls=[];
      for(const args of round){
        const id='id'+calls.length;
        const name=args!==null?'reply':label==='mixed'?'codemode':'read';
        const input=name==='codemode'?{code:'return await tools.pi__subagents__tools__list({});'}:args??{};
        calls.push({id,name,arguments:input});
        blocks.push({type:'toolCall',...calls.at(-1)});
        const entry={role:'toolResult',toolName:name,isError:false};
        if(name==='reply'){
          if(validator.check(args))entry.details=(await declaration.execute(args)).details;
          else{entry.isError=true;invalid.push(generated.length);}
        }
        results.push({model:[entry]});
      }
      generated.push(JSON.stringify({calls}));
      const decision=await extension.hooks[0].afterTools({},results.map((_,i)=>i),{entry:i=>results[i]},{});
      if(decision){
        assert.equal(decision.tasks[0].task,ReplyGiven);
        answer=(await ReplyGiven.phases.done({},runtime,{})).outcome.result.terminate;
      }
    }
    if(!answer)continue;
    const assistant={model:[{role:'assistant',content:blocks}]};
    tx.entry=async()=>assistant;
    tx.scanEntries=async(_,count)=>({items:[assistant,...results].slice(0,count)});
    runtime.settled={type:'input',status:'done',answer:1};
    let phase=await phases.settled(task,runtime,{});
    assert.ok(tx.read);
    if(phase.checkpoint?.phase==='ask'){
      phase=await phases.ask(task,runtime,{});
      task.state=phase;
      assert.equal(phase.checkpoint.attempt,2);
      continue;
    }
    if(phase.checkpoint?.phase==='archive')phase=await phases.archive({...task,state:phase},runtime,{});
    settled=phase;
    break;
  }
  assert.equal(settled.status,'terminal');
  assert.equal(generated.length,rounds.length);
  assert.ok(inputs.length<=1);
  const waited=await waitFor({api:{waitForTask:async()=>({state:settled})},context:{}},1,true);
  const latest=answerOf(settled.outcome.result);
  cases.push({label,rule:JSON.stringify(rule),once,generated,invalid,reminders:inputs.length,
    waited:JSON.stringify(waited),latest:JSON.stringify(latest),archived:!!source.archived});
}
save('internal/durable/testdata/pi-subagent-replies.json',{ask:ASK_REPLY,admissions,cases});
console.log('Pi structured subagent replies',admissions.length,'admissions,',cases.length,'turns,',
  cases.reduce((n,row)=>n+row.generated.length,0),'model responses');
