// Run the pinned generation branches with real Inbox preparation and
// placement. Synthetic transaction methods record writes and run changes.
import assert from 'node:assert/strict';
import {stripTypeScriptTypes} from 'node:module';

export async function queuedResets(git, revision, api, appendRecord) {
  const source=git('cat-file','blob',revision+':packages/durable/src/harness/generation.ts');
  function section(begin,end='\n}') {
    const a=source.indexOf(begin), b=source.indexOf(end,a);
    assert.ok(a>=0 && b>a,begin);
    return source.slice(a,b)+(end==='\n}' ? '\n}' : '');
  }
  const post=section('const tail = hasQueuedReset(boundary.inbox.items)', '\n\t\t}\n\t\treturn { status: "terminal"');
  const runtime=stripTypeScriptTypes([
    section('async function concludeAnswer('),
    section('function takesContinuation('),
    section('export function plainAnswer(').replace('export ',''),
    'async function postTools(tx,runtime,live,boundary) {',
    'const conversationId=runtime.conversationId, now=runtime.now();',post,'}',
  ].join('\n'));
  assert.doesNotMatch(runtime,/\bimport\b|^\s*export\b/m);
  const bindings={
    applyBoundary:api.applyBoundary,hasQueuedReset:api.hasQueuedReset,
    conversationTail:async tx=>tx.last,
    endRun:async(tx,live,id,task,outcome)=>tx.settled.push(outcome),
    startRun:async(tx,id,live,turn)=>tx.started.push(turn),
  };
  const ops=new Function(...Object.keys(bindings),'"use strict";\n'+runtime+
    '\nreturn {final:concludeAnswer,postTools};')(...Object.values(bindings));
  const cases=[];
  for(const at of ['final','postTools']) for(const handoff of ['', 'Handoff · Δ']) {
    for(const follow of ['none','before','after']) {
      const queue={items:[]}, records=[], ids=[], time=124;
      const reset={kind:'pi.reset',head:'self'};
      if(handoff)reset.model=[{role:'user',content:handoff,timestamp:123}];
      const question=()=>queue.items.push({mode:'followUp',id:queue.items.length+1,content:'Fresh question'});
      if(follow==='before')question();
      queue.items.push({mode:'write',id:queue.items.length+1,entry:reset});
      if(follow==='after')question();
      const tx={last:90,settled:[],started:[],
        doc:async token=>{assert.equal(token,api.InboxDoc);return queue;},
        latestHeadMarker:async()=>({head:2}),
        appendEntry:appendRecord(11,records,ids,()=>91+ids.length),
        placeSubmission(){},
      };
      const plan=await api.prepareBoundary(tx,11,{followUpMode:'one-at-a-time',steeringMode:'one-at-a-time'});
      await ops[at](tx,{now:()=>time,conversationId:11,taskId:7},{run:{taskId:7}},plan,90,undefined,false);
      assert.equal(tx.settled.length,1);
      const outcome=tx.settled[0];
      assert.equal(outcome.status,at==='final'?'done':'unanswered');
      if(at==='postTools')assert.deepEqual([outcome.reason,outcome.last],['reset',90]);
      assert.equal(records[0].kind,'pi.reset');
      assert.equal(records[0].id,records[0].head);
      assert.equal(tx.started.length,Number(follow!=='none'));
      if(tx.started.length)assert.deepEqual(tx.started[0].inputs,[follow==='before'?1:2]);
      assert.deepEqual(queue.items,[]);
      const active=records.flatMap(entry=>entry.model??[]).map(m=>m.content);
      cases.push({at,handoff,follow,outcome:outcome.status,reason:outcome.reason??'',active});
    }
  }
  return {revision,cases};
}
