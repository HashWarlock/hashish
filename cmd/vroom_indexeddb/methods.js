  const one=(name,id)=>run(name,async tx=>(await get(tx,name,id))?.record);
  const scan=(name,q,n,c)=>run(name,tx=>scanTable(tx,name,q,n,c));
  const history=['conversations','entries'];
  // Allow storage instrumentation proxies to bind methods as on a class.
  const methods=Object.freeze({
    close,
    mintId:()=>run('meta',async tx=>{
      const meta=await metadata(tx);
      if (!v.memory_can_mint(false,BigInt(meta.nextId))) throw Error('ID space is exhausted');
      const id=meta.nextId++;
      await request(tx.objectStore('meta').put(meta));
      return id;
    },true),
    async commit(batches,receive) {
      if (!Array.isArray(batches)||batches.length>2147483647||typeof receive!=='function')
        throw TypeError('Invalid commit');
      // Detach caller data before yielding. Clone failures only affect
      // reached batches, never the suffix after a logical refusal.
      const snapshot=Array.from(batches,writes=>{
        try {return {writes:structuredClone(writes)};}
        catch (error) {return {error};}
      });
      const count=snapshot.length;
      const result=await run(names,tx=>commit(tx,snapshot),true);
      // Only a successful transaction resolves run. Report that durable prefix before
      // resolving commit, so a callback may immediately start another read.
      const stored=v.idb_receipts(true,false,result.stored,count);
      for (let i=0;i<stored;i++) receive(i,result.start+i);
      return result.refused ? {kind:'refused',stored,refused:result.refused} : {kind:'stored',stored};
    },
    conversation:id=>one('conversations',id),
    task:id=>one('tasks',id),
    submission:id=>one('submissions',id),
    submissionByRequest:(conversation,id)=>run('submissions',async tx=>
      (await request(tx.objectStore('submissions').index('submissions_by_request').get([conversation,id])))?.record),
    scanConversations:(q,n,c)=>scan('conversations',q,n,c),
    scanSubmissions:(q,n,c)=>scan('submissions',q,n,c),
    scanTasks:(q,n,c)=>scan('tasks',q,n,c),
    scanDocuments:(q,n,c)=>scan('documents',q,n,c),
    entry:(first,second)=>run(history,tx=>readEntry(tx,first,second)),
    scanEntries:(q,n,c)=>run(history,tx=>entries(tx,q,n,c,false)),
    findLatestHeadMarker:(conversationId,maxEntryId)=>run(history,async tx=>
      (await entries(tx,{conversationId,maxEntryId},1,undefined,true)).items[0]),
    findDocument:(address,at)=>run('documents',async tx=>(await find(tx,address,at))?.record),
    document:(id,at)=>run(['documents','document_revisions'],tx=>materialize(tx,id,at)),
  });
  return Object.freeze(Object.create(methods));
