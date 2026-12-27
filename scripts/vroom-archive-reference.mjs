// Typed entries and the authoritative store, export and import all come
// from Pi. Calls below are synthetic data. No provider or tool is invoked.
import assert from 'node:assert/strict';

export function transcript(entries,make,change) {
  const {UserEntry,AssistantEntry,SystemEntry,ToolResultEntry,CompactionEntry,ResetEntry}=entries;
  const text=text=>({type:'text',text});
  const call=(id,name,args)=>({type:'toolCall',id,name,arguments:args});
  const assistant=(content,stopReason)=>({role:'assistant',api:'openai-responses',model:'fixture',
    provider:'test',content,stopReason,usage:{input:8,output:4,totalTokens:12,cacheRead:0,cacheWrite:0,
      cost:{input:0.001,output:0.002,cacheRead:0,cacheWrite:0,total:0.003}}});
  const entry=(id,token,message,extra={})=>{
    const value={id,conversationId:1,kind:token.kind,model:[{...message,timestamp:1000+id}],...extra};
    assert.ok(token.is(value));
    return {type:'entry',value};
  };
  const user=(id,content)=>entry(id,UserEntry,{role:'user',content});
  const answer=(id,message)=>entry(id,AssistantEntry,assistant([text(message)],'stop'));
  const result=(id,toolCallId,toolName,value)=>entry(id,ToolResultEntry,
    {role:'toolResult',toolCallId,toolName,content:[text(value)],isError:false},
    {byTaskId:3,data:{diagnostics:[]}});
  const writes=[
    [{type:'conversation',value:{id:1}},make(2,'release','rewindable'),
      {type:'task',value:{id:3,conversationId:1,kind:'review',state:{status:'terminal',result:'ok'}}}],
    [entry(4,SystemEntry,{role:'system',content:'',sections:{scope:'Read the release plan.'}}),user(5,'Review Café ☕')],
    [entry(6,AssistantEntry,assistant([text('Checking.'),call('plan','lookup',{key:'release'}),
      call('team','owner',{region:'EU'})],'toolUse'),{byTaskId:3})],
    [result(7,'team','owner','Design'),result(8,'plan','lookup','Approved'),change(2,1)],
    [answer(9,'Design approved the release.')],
    [entry(10,CompactionEntry,{role:'user',content:'<summary>Release approved.</summary>'},
      {head:5,data:{reason:'manual'}})],
    [{type:'conversation',value:{id:11,parent:{conversationId:1,at:10}}}],
    [entry(12,ResetEntry,{role:'user',content:'Prepare handoff.'},{head:12})],
  ];
  return {writes,append:(a,b)=>[[user(a,'Who approved?')],[answer(b,'Design.'),change(2,2)]]};
}

export async function exchange({entries,make,change,create,restore,context,StoreStorage,archive,run,cli}) {
  const owner='harness',name='rich-session';
  const {writes,append}=transcript(entries,make,change);
  const store=await create();
  const source=await StoreStorage.open(store,owner,context);
  const commit=async (storage,batches)=>{
    const receipts=[];
    const {kind,stored}=await storage.commit(batches,(i,n)=>receipts.push([i,n]),context);
    assert.equal(kind,'stored');
    assert.equal(stored,batches.length);
    return {kind,stored,receipts};
  };
  const initial={op:'commit',expectedSequence:store.lastSeq,batches:writes};
  const reserved=[];
  for(let i=0;i<13;i++)reserved.push(await source.mintId());
  const accepted=await commit(source,writes);
  // Uncommitted allocations must not change the exported watermark.
  const unused=await source.mintId();
  const parts=await archive(store);
  const {lastSeq,nextId}=parts[0];
  assert.ok(nextId>13 && nextId===unused);
  const reads=[];
  const check=async(request,value)=>reads.push([request,(await value)??null]);
  for(const conversationId of [1,11]){
    const query={conversationId,order:'ascending'};
    await check({op:'scanEntries',query,limit:100},source.scanEntries(query,100,undefined,context));
    for(const atOrBeforeEntryId of [9,10,12]){
      await check({op:'findLatestHeadMarker',conversationId,atOrBeforeEntryId},
        source.findLatestHeadMarker(conversationId,atOrBeforeEntryId,context));
    }
    for(const id of [4,5,6,7,8,9,10,12]){
      await check({op:'entry',conversationId,id},source.entry(conversationId,id,context));
    }
  }
  for(const at of [2,5,lastSeq])await check({op:'document',id:2,at},source.document(2,at,context));
  const items=reads[0][1].items;
  assert.deepEqual(items.map(e=>e.id),[4,5,6,7,8,9,10,12]);
  const calls=items[2].model[0].content.filter(c=>c.type==='toolCall');
  assert.deepEqual(items.slice(3,5).map(e=>e.model[0].toolCallId),calls.map(c=>c.id).reverse());
  assert.equal(items[6].head,items[1].id);
  await source.close(context);
  await store.close(context);

  const copy=await restore(parts);
  const resumed=await StoreStorage.open(copy,owner,context);
  assert.equal(copy.lastSeq,lastSeq);
  await assert.rejects(copy.outbox.read(lastSeq-1,10,context));
  const ids=[await resumed.mintId(),await resumed.mintId()];
  assert.deepEqual(ids,[nextId,nextId+1]);
  const batches=append(...ids);
  const request={op:'commit',expectedSequence:lastSeq,batches};
  const outcome=await commit(resumed,batches);
  const suffix=await copy.outbox.read(lastSeq,10,context);
  assert.deepEqual(suffix.map(c=>c.seq),[lastSeq+1,lastSeq+2]);
  const updated=await archive(copy);
  const after=[];
  for(const id of ids)after.push([{op:'entry',id},await resumed.entry(id,context)]);
  after.push([{op:'document',id:2,at:'current'},await resumed.document(2,'current',context)]);
  await resumed.close(context);
  await copy.close(context);
  if(cli){
    const exported={op:'export'},mint={op:'mintId'};
    const frames=r=>r.map(([q])=>q),values=r=>r.map(([,v])=>v);
    const created=run('create',name,owner,[...reserved.map(()=>mint),initial,mint,exported]);
    assert.deepEqual(created.slice(0,reserved.length),reserved);
    const [receipt,gap,original]=created.slice(reserved.length);
    assert.deepEqual(receipt,accepted);
    assert.equal(gap,unused);
    assert.deepEqual(original,parts);
    const target=name+'-restored';
    const [status]=run('import',target,owner,[{result:parts}]);
    assert.deepEqual(status,{owner,readOnly:false,replica:false,lastSequence:lastSeq,nextId,outboxFloor:lastSeq});
    assert.deepEqual(run('read',target,owner,[...frames(reads),exported]),[...values(reads),parts]);
    assert.deepEqual(run('write',target,owner,[mint,mint,request]),[...ids,outcome]);
    const history=reads.filter(([q])=>q.op!=='scanEntries');
    const all=[...history,...after];
    const actual=run('read',target,owner,[...frames(all),{op:'outbox',after:lastSeq,limit:10},exported]);
    assert.deepEqual(actual,[...values(all),suffix,updated]);
    const roundTrip=await restore(actual.at(-1));
    const reader=await StoreStorage.open(roundTrip,owner,context);
    assert.deepEqual(await archive(roundTrip),updated);
    for(const id of [...items.map(e=>e.id),...ids]){
      const stored=await reader.entry(1,id,context);
      const row=updated.find(part=>part.table==='harness:entries'&&part.row?.id===id).row;
      assert.deepEqual(stored,{entry:row.record,commitSeq:row.commit_seq});
    }
    await reader.close(context);
    await roundTrip.close(context);
  }
  console.log(name,items.length,'typed entries',reads.length,'reads',suffix.length,'resumed commits',cli?'Pi and V':'Pi');
  return {owner,reserved,initial,accepted,unused,parts,reads,ids,request,outcome,suffix,after,updated};
}
