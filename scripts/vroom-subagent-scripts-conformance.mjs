// Pi's pinned messenger script runs with its actual send and report
// functions. Conversation admission is local and records only the drafts.
import assert from 'node:assert/strict';
import {source,evaluate,save} from './lib-pinned-roam.mjs';
const sub=name=>source('plugins/subagents/'+name+'.ts');
const body=(name,fn)=>{
  const text=sub(name),start=text.search(new RegExp('^(?:export )?(?:async )?function '+fn+'\\(','m'));
  const end=text.indexOf('\n}',start);
  assert.ok(start>=0&&end>start,fn);
  return text.slice(start,end+2);
};
const worker=sub('test/worker.test');
const start=worker.indexOf('const code =',worker.indexOf('it("a script\'s sends reach the main agent'));
const end=worker.indexOf('routed([',start);
assert.ok(start>=0&&end>start);
const code=evaluate(worker.slice(start,end),{},'code');
// Never execute a changed script without reviewing it against the local adapter.
assert.equal(code,"for (const message of ['Part one.', 'Part two.']) await tools.pi__subagents__tools__send({ to: 'main', message }); return 'sent both';");
const name='messenger',messages=[],settings={main:1,conversations:new Map([[2,{name}]])};
const invalid=(_,s)=>Error(s);
const {send,report}=evaluate([body('tool','send'),body('tool','caller'),body('tasks','messageDraft'),
  body('tasks','report'),body('outcome','reportAuthor')].join('\n'),{
    MAIN_NAME:'main',settingsOf:async()=>settings,conversationKey:x=>x,conversationId:x=>x,
    inputDraft:(author,text)=>({author,text}),invalid
  },'{send,report}');
const api={conversationId:2,taskId:0,conversation:async id=>{
  assert.equal(id,settings.main);
  return {submit:async draft=>{messages.push(draft);}};
}};
const tools={pi__subagents__tools__send:async input=>{
  api.taskId++;
  const reply=await send({api,context:{}},input);
  assert.equal(reply.conversation,settings.main);
  return reply.value;
}};
const run=evaluate('async function run(){'+code+'}',{tools},'run');
const response=await run();
assert.equal(response,'sent both');
assert.equal(messages.length,2);
assert.notEqual(messages[0].requestId,messages[1].requestId);
for(const row of messages){
  assert.equal(row.whenBusy,'steer');
  assert.deepEqual(row.author,{kind:'conversation',conversation:2,name});
}
await assert.rejects(send({api,context:{}},{to:'main',message:'bad',wait:true}),/wait is for a subagent/);
assert.equal(messages.length,2);
const answer=report(2,name,{state:'answered',text:'Part two.'});
assert.equal(answer.author.kind,'subagent');
assert.equal(answer.whenBusy,'steer');
assert.deepEqual(messages.map(r=>r.text),['Part one.','Part two.']);
save('internal/durable/testdata/pi-subagent-scripts.json',{
  code,name,response,updates:messages.map(row=>row.text),answer:answer.text
});
console.log('Pi messenger script, two separate updates, refused wait, one final report');
