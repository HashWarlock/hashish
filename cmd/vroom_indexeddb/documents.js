// Chord deltas apply to detached IDB values. Never follow an inherited
// property or permit a patch to turn a dense array into a sparse one.
const reserved=key=>key==='constructor'||key==='prototype'||key==='__proto__';
function validateOps(ops) {
  check(Array.isArray(ops),'Invalid delta');
  for (const op of ops) {
    check(Array.isArray(op),'Invalid operation');
    const [verb,path,arg,remove,items]=op;
    if (verb==='r' && op.length===2) continue;
    check(Array.isArray(path)&&(path.length||verb==='p'||verb==='m'),'Invalid document path');
    for (const key of path) check((natural(key)||typeof key==='string') &&
      v.idb_path(reserved(key),false,false,false,true,false),'Invalid document path');
    const valid=(verb==='d'&&op.length===2) ||
      (verb==='p'&&op.length===5&&natural(arg)&&natural(remove)&&Array.isArray(items)) ||
      (op.length===3 && (verb==='s'||(verb==='a'&&typeof arg==='string')||(verb==='t'&&natural(arg))||
        (verb==='m'&&Array.isArray(arg)&&new Set(arg).size===arg.length&&arg.every(i=>natural(i)&&i<arg.length))));
    check(valid,'Invalid delta operation');
  }
}
function segment(container,key,write) {
  const array=Array.isArray(container), index=natural(key);
  check(container!==null && typeof container==='object' && (index||typeof key==='string') &&
    v.idb_path(reserved(key),array,index,array && key<=container.length,Object.hasOwn(container,key),write),
    'Invalid document path');
  return container;
}
function applyDelta(value,ops) {
  validateOps(ops);
  for (const op of ops) {
    const [verb,path,arg,remove,items]=op;
    if (verb==='r') {value=path;continue;}
    const arrayOp=verb==='p'||verb==='m';
    let parent=value;
    const end=path.length-(arrayOp?0:1);
    for (let i=0;i<end;i++) parent=segment(parent,path[i],false)[path[i]];
    if (arrayOp) {
      check(Array.isArray(parent),'Expected document array');
      if (verb==='p') {
        parent.splice(arg,remove);
        for (let i=0;i<items.length;i+=4096) parent.splice(arg+i,0,...items.slice(i,i+4096));
      } else {
        check(arg.length===parent.length,'Invalid permutation');
        const old=parent.slice();
        for (let i=0;i<arg.length;i++) parent[i]=old[arg[i]];
      }
      continue;
    }
    const key=path.at(-1);
    segment(parent,key,verb==='s'||(verb==='d'&&!Array.isArray(parent)));
    if (verb==='d') {
      if (Array.isArray(parent)) parent.splice(key,1);
      else delete parent[key];
      continue;
    }
    let next=arg;
    if (verb!=='s') {
      check(typeof parent[key]==='string','Invalid string delta');
      next=verb==='a'?parent[key]+arg:parent[key].slice(arg);
    }
    Object.defineProperty(parent,key,{value:next,writable:true,enumerable:true,configurable:true});
  }
  return value;
}

function scopeOf(scope) {
  if (scope?.kind==='session') return ['session',0];
  if (scope?.kind==='conversation'&&positive(scope.conversationId)) return ['conversation',scope.conversationId];
  if (scope?.kind==='task'&&positive(scope.taskId)) return ['task',scope.taskId];
  throw new Refusal('Invalid document scope');
}
function addressOf({kind,scope,key}) {
  check(typeof kind==='string'&&(key===undefined||typeof key==='string'),'Invalid document address');
  return [kind,...scopeOf(scope),Number(key!==undefined),key??''];
}
function currentOnly(record) {
  return !!v.idb_current_only(record.scope.kind==='conversation',record.history==='latest');
}
function alive(record,at) {
  return !!v.jsonl_document_alive(BigInt(record.createdAt),BigInt(record.retiredAt??0),at==='current'?-1n:BigInt(at));
}
async function find(tx,address,at) {
  if (!validPoint(at)) invalid('Invalid document point');
  const source=tx.objectStore('documents').index('documents_by_address');
  const fields=addressOf(address);
  return (await rows(source,IDBKeyRange.bound([...fields,0,0],[...fields,max,max]),true,1,
    row=>alive(row.record,at)))[0];
}
async function materialize(tx,id,at) {
  check(validPoint(at),'Invalid document point');
  const record=(await get(tx,'documents',id))?.record;
  if (!record) return;
  const access=v.idb_read(currentOnly(record),at==='current',alive(record,at));
  check(access>=0,'Document '+id+' does not retain historical content');
  if (!access) return;
  const revisions=tx.objectStore('document_revisions');
  const until=at==='current'?max:at;
  const [base]=await rows(revisions.index('document_revisions_by_kind'),range([id,'base'],0,until),true,1);
  if (!base) throw Error('Missing document base');
  let value=base.content, deltasSinceBase=0;
  if (base.seq<until) {
    await walk(revisions,range([id],base.seq,until,true),false,row=>{
      if (row.kind!=='delta'||v.idb_revision(true,true,row.version===base.version)!==0)
        throw Error('Invalid document revision');
      value=applyDelta(value,row.content);
      deltasSinceBase++;
      return true;
    });
  }
  return {record,version:base.version,value,deltasSinceBase};
}
