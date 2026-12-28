'use strict';

// Browser-only Durable adapter. Pi's schema is reproduced by the pinned
// comparison (MIT, docs/vroom/PI-LICENSE). Database ownership stays with
// the caller. Opening this module never opens a database or copies a room.
globalThis.VroomIndexedDb = (() => {
  const binary=Uint8Array.from(atob('@WASM@'),c=>c.charCodeAt(0));
  const {exports:v}=new WebAssembly.Instance(new WebAssembly.Module(binary));
  const schema='@SCHEMA@';
  const names=Object.keys(schema.stores);
  const max=Number.MAX_SAFE_INTEGER;
  const integer=Number.isSafeInteger;
  const natural=n=>integer(n) && n>=0;
  const positive=n=>integer(n) && n>0;
  const validPoint=n=>n==='current'||natural(n);
  const range=(prefix,low=0,high=max,loOpen=false,hiOpen=false)=>
    IDBKeyRange.bound([...prefix,low],[...prefix,high],loOpen,hiOpen);
  const request=req=>new Promise((resolve,reject)=>{
    req.onsuccess=()=>resolve(req.result);
    req.onerror=()=>reject(req.error);
  });
  const get=(tx,name,key)=>request(tx.objectStore(name).get(key));
  // Only this adapter can signal a pre-write logical refusal. DOM errors,
  // failed reads and unexpected exceptions must always abort the transaction.
  class Refusal extends Error {}
  function check(condition,message) { if (!condition) throw new Refusal(message); }
  function invalid(message) {
    const e=new Error(message);
    e.name='StorageRequestError';
    throw e;
  }

  // Visit just one record at a time, even when replaying a long tail.
  function walk(source,keys,descending,visit) {
    return new Promise((resolve,reject)=>{
      const req=source.openCursor(keys,descending?'prev':'next');
      req.onerror=()=>reject(req.error);
      req.onsuccess=()=>{
        try {
          const cursor=req.result;
          if (!cursor||!visit(cursor.value)) return resolve();
          cursor.continue();
        } catch (e) { reject(e); }
      };
    });
  }
  async function rows(source,keys,descending,count,accept=()=>true) {
    const found=[];
    await walk(source,keys,descending,row=>{
      if (accept(row)) found.push(row);
      return found.length<count;
    });
    return found;
  }
  async function metadata(tx) {
    const state=await get(tx,'meta','state');
    const valid=n=>integer(n)||n===max+1;
    if (!state || !valid(state.nextId) || !valid(state.nextSeq) ||
        !v.idb_metadata(BigInt(state.nextId),BigInt(state.nextSeq))) {
      throw Error('Missing or invalid IndexedDB metadata');
    }
    return state;
  }
  async function transaction(db,stores,mode,body) {
    const tx=db.transaction(stores,mode);
    // Install both handlers before issuing requests. Settle even if the
    // request failed before the body reached its next await.
    const finished=new Promise(resolve=>{
      tx.oncomplete=()=>resolve(true);
      tx.onabort=()=>resolve(false);
    });
    try {
      const result=await body(tx);
      if (!await finished) throw tx.error??Error('IndexedDB transaction aborted');
      return result;
    } catch (error) {
      try { tx.abort(); } catch {}
      await finished;
      throw error;
    }
  }

  // @documents@
  // @writes@
  // @scans@

  function factory(name,options) {
    if (typeof name!=='string'||!name) throw Error('A database name is required');
    const source=options?.indexedDB??globalThis.indexedDB;
    if (!source) throw Error('IndexedDB is not available');
    return source;
  }
  async function open(name,options) {
    const pending=factory(name,options).open(name,schema.version);
    pending.onupgradeneeded=event=>{
      if (event.oldVersion!==0) { pending.transaction.abort(); return; }
      for (const [name,{keyPath,indexes}] of Object.entries(schema.stores)) {
        const store=pending.result.createObjectStore(name,{keyPath});
        for (const [index,path] of Object.entries(indexes)) store.createIndex(index,path);
        if (name==='meta') store.add(schema.initial);
      }
    };
    const db=await request(pending);
    let closed=false, closing;
    const active=new Set();
    function close() {
      if (!closed) {
        closed=true;
        closing=Promise.allSettled([...active]).then(()=>db.close());
      }
      return closing;
    }
    db.onversionchange=close;
    db.onclose=close;
    try {
      await transaction(db,names,'readonly',async tx=>{
        for (const [table,definition] of Object.entries(schema.stores)) {
          const store=tx.objectStore(table);
          if (JSON.stringify(store.keyPath)!==JSON.stringify(definition.keyPath))
            throw Error('Incompatible IndexedDB store');
          for (const [index,path] of Object.entries(definition.indexes)) {
            const actual=store.index(index);
            if (actual.unique || actual.multiEntry || JSON.stringify(actual.keyPath)!==JSON.stringify(path))
              throw Error('Incompatible IndexedDB index');
          }
        }
        await metadata(tx);
      });
    } catch (e) { await close(); throw e; }

    function run(tables,body,write=false) {
      if (closed) return Promise.reject(Error('IndexedDbStorage is closed'));
      const work=transaction(db,tables,write?'readwrite':'readonly',body);
      active.add(work);
      const release=()=>active.delete(work);
      work.then(release,release);
      return work;
    }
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
        // Only oncomplete resolves run. Report that durable prefix before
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
  }

  return Object.freeze({open,delete:(name,options)=>request(factory(name,options).deleteDatabase(name))});
})();
