import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {writeFileSync} from 'node:fs';
import {setTimeout as delay} from 'node:timers/promises';

// Share the reviewed worker and loopback server with argument recovery.
// Separate CLI processes admit, run and resume each turn. Hold the first
// SSE response so a real preview is durable when the reset is submitted.
export async function exerciseQueuedResets({command,file,listen,choice,fragment,pieces,finish}) {
  for (const tools of [false,true]) {
    const start=Promise.withResolvers(), calls=[];
    const answer='First answer', question='Fresh question', handoff='Only this handoff.';
    listen((body,res)=>{
      calls.push(body);
      if (calls.length===1) {
        res.write(tools ? fragment(pieces[0],0) : choice({role:'assistant',content:'First'}));
        start.resolve(res);
      } else {
        res.end(choice({role:'assistant',content:'Fresh answer'})+finish('stop'));
      }
    });
    const {id}=await command('vroom','create','Queued reset');
    const submit=(operation,record)=>{
      writeFileSync(file,JSON.stringify({id,...record}));
      return command('vroom',operation,file);
    };
    const show=()=>command('vroom','show',id);
    const turn=(revision,prompt)=>({revision,prompt,requestId:randomUUID(),provider:'local_reply'});
    if (tools) {
      const loaded=await submit('write',{action:'tool_search',revision:1,requestId:randomUUID(),query:'literal',limit:1});
      assert.deepEqual(loaded.result.details.loaded,['find']);
    }
    const parent=turn(tools?2:1,'Old question');
    if (tools) Object.assign(parent,{includeTools:true,allowToolCalls:true});
    await submit('generate',parent);
    const run=command('vroom','run',id,parent.requestId);
    const response=await Promise.race([start.promise,run.then(()=>{throw Error('Expected a streaming turn');})]);
    let child,reset,receipt;
    try {
      let live;
      for (let i=0;i<50;i++) {
        live=await show();
        if (live.entries.at(-1).action==='preview') break;
        await delay(50);
      }
      assert.equal(live.entries.at(-1).action,'preview');
      let revision=live.revision;
      const follow=async()=>{
        child={...turn(revision++,question),afterTaskId:parent.requestId};
        await submit('generate',child);
      };
      if (tools) await follow();
      reset={action:'reset',revision:revision++,requestId:randomUUID(),taskId:parent.requestId};
      if (!tools) reset.message=handoff;
      receipt=await submit('write',reset);
      if (!tools) await follow();
      const waiting=await show();
      assert.equal(waiting.revision,revision);
      assert.equal(waiting.resetTaskId,parent.requestId);
      assert.equal(waiting.resetRevision,0);
      assert.equal(waiting.tasks[1].readyRevision,undefined);
      assert(!JSON.stringify(waiting).includes(handoff));
      assert.deepEqual(waiting.entries.filter(e=>e.message).map(e=>e.message),['Old question']);
    } finally {
      response.end(tools ? pieces.slice(1).map((part,i)=>fragment(part,i+1)).join('')+finish('tool_calls')
        : choice({content:' answer'})+finish('stop'));
    }
    const placed=await run;
    assert.equal(calls.length,1);
    assert.equal(placed.resetRevision,placed.revision);
    assert.equal(placed.entries.at(-1).action,'reset');
    assert.equal(placed.entries.at(-2).action,tools?'tool_result':'respond');
    assert.equal(placed.tasks[1].readyRevision,placed.revision);
    if (tools) {
      assert.equal(placed.tasks[0].status,'aborted');
      assert.equal(placed.tasks[0].reason,'reset');
      assert.equal(placed.entries.filter(e=>e.action==='tool_intent').length,1);
      assert.equal(placed.messageCount,0);
    } else {
      assert.equal(placed.tasks[0].status,'completed');
      assert.equal(placed.entries.at(-2).message,answer);
      assert.equal(placed.messageCount,1);
    }
    await submit('write',{action:'message',revision:placed.revision,requestId:randomUUID(),message:'Later edit'});
    const settled=await command('vroom','run',id,child.requestId);
    assert.equal(settled.entries.at(-1).message,'Fresh answer');
    assert.equal(settled.tasks[1].status,'completed');
    assert.equal(settled.entries.filter(e=>e.action==='reset').length,1);
    assert.deepEqual(await submit('write',reset),receipt);
    assert.equal(calls.length,2);
    const messages=calls[1].messages;
    assert.equal(JSON.parse(messages[1].content).untrustedContext.revision,placed.revision);
    assert.deepEqual(messages.slice(2).map(m=>[m.role,m.content]),
      (tools?[question]:[JSON.stringify({untrustedMessage:handoff}),question]).map(text=>['user',text]));
    assert.doesNotMatch(JSON.stringify(calls[1]),/Old question|First answer|Later edit|partial_private_7|dEpot dIrEc/);
  }
  console.log('Queued resets passed after a streamed answer and a catalog read with fresh follow-up context');
}
