'use strict';

// Browser-only Durable adapter. Pi's schema is reproduced by the pinned
// comparison (MIT, docs/vroom/PI-LICENSE). Database ownership stays with
// the caller. Opening this module never opens a database or copies a room.
globalThis.VroomIndexedDb = (() => {
  const binary=Uint8Array.from(atob('@WASM@'),c=>c.charCodeAt(0));
  const {exports:v}=new WebAssembly.Instance(new WebAssembly.Module(binary));
  const schema='@SCHEMA@';
  // @primitives@
  const request=req=>new Promise((resolve,reject)=>{
    req.onsuccess=()=>resolve(req.result);
    req.onerror=()=>reject(req.error);
  });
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
  // @methods@
  }

  return Object.freeze({open,delete:(name,options)=>request(factory(name,options).deleteDatabase(name))});
})();
