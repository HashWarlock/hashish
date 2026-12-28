// One queue per storage binding, including raw Chord adapters and Durable
// stores using other prefixes. A rejected transaction cannot poison the tail.
const queues=new WeakMap();
function dispatch(storage,hold,operation) {
  const tail=queues.get(storage);
  if (!v.cf_enqueue(!!tail,hold)) {
    try {return Promise.resolve(operation());}
    catch (error) {return Promise.reject(error);}
  }
  const result=(tail??Promise.resolve()).then(operation);
  const release=()=>{if (queues.get(storage)===next) queues.delete(storage);};
  const next=result.then(release,release);
  queues.set(storage,next);
  return result;
}

function bind(value) {
  if (value instanceof Uint8Array) return new Uint8Array(value).buffer;
  if (typeof value!=='bigint') return value;
  if (!v.cf_bind_integer(BigInt.asIntN(64,value)===value,value))
    throw new RangeError('Durable Object SQL cannot bind '+value+' without losing precision');
  return Number(value);
}
function blobs(row) {
  if (row) for (const [key,value] of Object.entries(row))
    if (value instanceof ArrayBuffer) row[key]=new Uint8Array(value);
  return row;
}
const changed=sql=>sql.exec('SELECT changes() AS n').next().value?.n??0;

function executor(storage,active) {
  function invoke(operation) {
    if (!active) return dispatch(storage,false,operation);
    if (!v.cf_admit(false,true,active())) return Promise.reject(Error('SQLite transaction handle is no longer active'));
    try {return Promise.resolve(operation());}
    catch (error) {return Promise.reject(error);}
  }
  const query=(sql,args)=>storage.sql.exec(sql,...args.map(bind));
  return {
    exec:sql=>invoke(()=>{storage.sql.exec(sql);}),
    run:(sql,...args)=>invoke(()=>{query(sql,args);}),
    runCounted:(sql,...args)=>invoke(()=>{query(sql,args);return changed(storage.sql);}),
    get:(sql,...args)=>invoke(()=>blobs(query(sql,args).next().value)),
    all:(sql,...args)=>invoke(()=>query(sql,args).toArray().map(blobs)),
  };
}

// Only give this low-level SQL facade to trusted code inside the object.
export class DurableObjectSqliteDatabase {
  constructor(storage) {
    Object.assign(this,executor(storage));
    this.transaction=callback=>dispatch(storage,true,()=>storage.transaction(async ()=>{
      let active=true;
      const scoped=Object.freeze(executor(storage,()=>active));
      try {return await callback(scoped);}
      finally {active=false;}
    }));
    // The runtime owns the binding. Close drains all admitted work.
    this.close=()=>dispatch(storage,false,()=>{});
  }
}
