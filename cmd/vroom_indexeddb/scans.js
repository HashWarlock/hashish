function direction(order) {
  if (order===undefined) return -1;
  if (order==='ascending') return 0;
  if (order==='descending') return 1;
  invalid('Invalid storage cursor order');
}
function scanStart(q,limit,cursor,defaultDesc) {
  if (!positive(limit)) invalid('Invalid scan limit');
  if (cursor!==undefined && !integer(cursor?.after)) invalid('Invalid storage cursor');
  const order=v.jsonl_scan_direction(direction(q.order),direction(cursor?.order),cursor!==undefined,defaultDesc);
  if (order<0) invalid('Conflicting storage cursor order');
  return {desc:order===1,after:cursor?.after};
}
function page(items,limit,desc) {
  if (items.length<=limit) return {items};
  items.length=limit;
  return {items,next:{after:items.at(-1).id,order:desc?'descending':'ascending'}};
}
const matches=(wanted,actual)=>wanted===undefined||wanted===actual;
async function scanTable(tx,name,q,limit,cursor) {
  const docs=name==='documents';
  const {desc,after}=scanStart(docs?{}:q,limit,docs&&cursor!==undefined?{after:cursor?.after}:cursor,false);
  const low=desc?0:Math.max(0,after??0),high=desc?Math.min(max,after??max):max;
  if (low>=high) return {items:[]};
  const store=tx.objectStore(name);
  let source=store,prefix;
  if (docs) {
    if (!validPoint(q.at)) invalid('Invalid document point');
    prefix=scopeOf(q.scope);
    if (q.kind!==undefined) prefix.push(q.kind);
    source=store.index(q.kind===undefined?'documents_by_scope':'documents_by_scope_kind');
  } else {
    // Use the first matching compound index in the source-pinned schema.
    for (const [index,[column,last]] of Object.entries(schema.stores[name].indexes)) {
      if (last!=='id'||q[column]===undefined) continue;
      source=store.index(index);
      prefix=[typeof q[column]==='boolean'?Number(q[column]):q[column]];
      break;
    }
  }
  const loOpen=!desc && after===low, hiOpen=desc && after===high;
  const keys=prefix?range(prefix,low,high,loOpen,hiOpen):IDBKeyRange.bound(low,high,loOpen,hiOpen);
  function accepts(row) {
    if (docs) return alive(row.record,q.at);
    if (name==='conversations') return matches(q.ownerTaskId,row.ownerTaskId)&&matches(q.ownerConversationId,row.ownerConversationId);
    return v.idb_match(matches(q.conversationId,row.conversationId),matches(q.kind,row.kind),matches(q.status,row.status),
      matches(q.abortRequested,!!row.abortRequested),matches(q.background,!!row.background));
  }
  const selected=await rows(source,keys,desc,limit+1,accepts);
  return page(selected.map(row=>row.record),limit,desc);
}

// The same ancestry walk serves point lookups, message pages and head
// markers. Each edge narrows the upper bound. Never follow a cycle.
async function lineage(tx,id,low,upper) {
  const segments=[],seen=new Set();
  for (;;) {
    const parent=(await get(tx,'conversations',id))?.record;
    if (!parent) invalid('Unknown conversation: '+id);
    segments.push({id,upper});
    seen.add(id);
    const edge=parent.parent;
    const action=v.idb_parent(edge!==undefined,positive(edge?.conversationId)&&natural(edge?.at),
      seen.has(edge?.conversationId));
    if (action<0) invalid('Invalid conversation ancestry');
    if (!action) break;
    upper=Number(v.jsonl_parent_bound(BigInt(upper),BigInt(edge.at)));
    if (upper<low) break;
    id=edge.conversationId;
  }
  return segments;
}
async function readEntry(tx,first,second) {
  const scoped=typeof second==='number';
  const id=scoped?second:first;
  const ancestors=scoped?await lineage(tx,first,id,max):null;
  const row=await get(tx,'entries',id);
  if (row && (!scoped||ancestors.some(a=>a.id===row.conversationId && id<=a.upper)))
    return {entry:row.record,commitSeq:row.commitSeq};
}
async function entries(tx,q,limit,cursor,heads) {
  const {desc,after}=scanStart(q,limit,cursor,true);
  const min=q.minEntryId??0,high=q.maxEntryId??max;
  if (!natural(min)||!natural(high)) invalid('Invalid entry range');
  const low=desc||after===undefined?min:Math.max(min,after+1);
  const bound=!desc||after===undefined?high:Math.min(high,after-1);
  const segments=await lineage(tx,q.conversationId,low,bound);
  if (!desc) segments.reverse();
  const index=tx.objectStore('entries').index(heads?'entry_heads_by_conversation':'entries_by_conversation');
  const items=[],count=heads?1:limit+1;
  for (const {id,upper} of segments) {
    if (low>upper) continue;
    const tail=await rows(index,range([id],low,upper),desc,count-items.length);
    for (const row of tail) items.push(row.record);
    if (items.length===count) break;
  }
  return page(items,limit,desc);
}
