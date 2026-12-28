// Split the transaction into read-only planning and publication per batch.
// All copies read the state left by earlier batches in this transaction.
const types=['','conversation','entry','task','submission','document'];
function commands(writes) {
  const actions=new Map();
  for (const w of writes) {
    if (!['document.create','document.copy','document.change','document.retire'].includes(w?.type)) continue;
    const create=w.type==='document.create'||w.type==='document.copy';
    const retire=w.type==='document.retire';
    const id=create?w.record?.id:w.id;
    check(positive(id),'Invalid document ID');
    const a=actions.get(id)??{id,retire:false};
    check(v.idb_command(!!(a.content||a.copy),a.retire,retire),
      'Document '+id+(retire?' is retired more than once':' has more than one content command'));
    if (retire) a.retire=true;
    else {
      if (create) a.create=w.record;
      if (w.type==='document.copy') {
        check(positive(w.source?.id)&&validPoint(w.source.at),'Invalid copy source');
        a.copy=w.source;
      } else {
        check(['base','delta'].includes(w.content?.kind)&&natural(w.content.version),'Invalid content');
        if (w.content.kind==='delta') validateOps(w.content.ops);
        a.content=w.content;
      }
    }
    actions.set(id,a);
  }
  return actions;
}

function tableRow(type,record,seq) {
  const {id,conversationId,owner}=record;
  const row={id,record};
  if (type==='conversation') {
    if (owner!==undefined) Object.assign(row,{ownerConversationId:owner.conversationId,ownerTaskId:owner.taskId});
    return row;
  }
  check(positive(conversationId),'Invalid conversation ID');
  row.conversationId=conversationId;
  if (type==='entry') {
    row.commitSeq=seq;
    if (record.head!==undefined) row.headConversationId=conversationId;
  } else if (type==='task') {
    check(typeof record.state?.status==='string','Invalid task state');
    Object.assign(row,{kind:record.kind,status:record.state.status,
      abortRequested:Number(!!record.abortRequested),background:Number(!!record.background)});
  } else {
    row.status=record.status;
    if (record.requestId!==undefined) row.requestId=record.requestId;
  }
  return row;
}

async function plan(tx,writes,seq,watermark) {
  check(Array.isArray(writes)&&positive(seq),'Invalid batch or exhausted sequence');
  const actions=commands(writes);
  const claims=new Map(),tables=[];
  for (const w of writes) {
    if (w?.type==='document.retire'||w?.type==='document.change') continue;
    const doc=w?.type==='document.copy'||w?.type==='document.create';
    const type=doc?'document':w?.type;
    const id=doc?w.record.id:w?.value?.id;
    check(positive(id)&&types.indexOf(type)>0&&(doc||type!=='document'),'Invalid record');
    const saved=(await get(tx,'record_ids',id))?.recordType;
    const verdict=v.idb_claim(types.indexOf(type),types.indexOf(saved??''),types.indexOf(claims.get(id)??''));
    check(verdict!==-1,'ID '+id+' already belongs to '+saved);
    check(verdict===0,'ID '+id+' is written more than once');
    claims.set(id,type);
    watermark=Number(v.memory_next_id(BigInt(watermark),BigInt(id)));
    if (!doc) tables.push([type==='entry'?'entries':type+'s',tableRow(type,w.value,seq)]);
  }
  const counts=new Map();
  for (const a of actions.values()) {
    const {id,create,copy,content,retire}=a;
    const old=await get(tx,'documents',id);
    const verdict=v.idb_document(!!create,!!old,old?.retiredAt!==undefined,!!copy&&actions.has(copy.id));
    check(verdict!==-3,'Document copy '+id+' source is changed in the copy batch');
    check(verdict!==-2,create?'Document '+id+' already exists':'Unknown document: '+id);
    check(verdict===0,'Document '+id+' is retired');
    if (content?.kind==='delta') {
      const [last]=await rows(tx.objectStore('document_revisions'),range([id]),true,1);
      const revision=v.idb_revision(true,!!last,last?.version===content.version);
      check(revision!==-2,'Document '+id+' delta has no base');
      check(revision===0,'Document '+id+' version transition requires a base');
    }
    const record=create?{...create,createdAt:seq}:old.record;
    if (retire) record.retiredAt=seq;
    const address=addressOf(record);
    const [kind,scopeKind,ownerId,family,keyValue]=address;
    a.row={id,kind,scopeKind,ownerId,family,keyValue,createdAt:record.createdAt,record};
    if (retire) a.row.retiredAt=seq;
    const key=JSON.stringify(address);
    const live=counts.get(key)??Number(!!await find(tx,record,'current'));
    counts.set(key,live+v.idb_live_change(!!create,retire));
  }
  for (const count of counts.values()) check(v.idb_unique(count),'Document address already has a current incarnation');
  for (const a of actions.values()) if (a.copy) {
    const message='Document copy '+a.id+' was rejected';
    let src;
    try { src=await materialize(tx,a.copy.id,a.copy.at); }
    catch (e) {
      if (e instanceof Refusal) throw new Refusal(message);
      throw e;
    }
    const s=src?.record, d=a.create;
    check(s && v.idb_copy(s.scope.kind==='conversation',d.scope.kind==='conversation',s.kind===d.kind,
      s.key===d.key,s.history===d.history,s.fork===d.fork),message);
    a.content={kind:'base',version:src.version,value:src.value};
  }
  return {actions,claims,tables,watermark};
}

async function publish(tx,batch,seq) {
  for (const [id,recordType] of batch.claims) await request(tx.objectStore('record_ids').put({id,recordType}));
  for (const [table,row] of batch.tables) {
    const replace=table==='tasks'||table==='submissions';
    await request(tx.objectStore(table)[replace?'put':'add'](row));
  }
  const revisions=tx.objectStore('document_revisions');
  for (const {id,row,retire,content,create} of batch.actions.values()) {
    if (create||retire) await request(tx.objectStore('documents')[create?'add':'put'](row));
    const base=content?.kind==='base';
    const cleanup=v.idb_cleanup(currentOnly(row.record),base,retire);
    if (cleanup===1) await request(revisions.delete(range([id])));
    if (content) await request(revisions.add({documentId:id,seq,kind:content.kind,version:content.version,
      content:base?content.value:content.ops}));
    if (cleanup===2) await request(revisions.delete(range([id])));
  }
}
async function commit(tx,batches) {
  const state=await metadata(tx);
  const start=state.nextSeq;
  let refused;
  for (const candidate of batches) {
    if (Object.hasOwn(candidate,'error')) throw candidate.error;
    let writing=false;
    try {
      const batch=await plan(tx,candidate.writes,state.nextSeq,state.nextId);
      writing=true;
      await publish(tx,batch,state.nextSeq);
      state.nextSeq++;
      state.nextId=batch.watermark;
    } catch (e) {
      if (!v.idb_refuse(e instanceof Refusal,writing,e instanceof DOMException)) throw e;
      refused=e;
      break;
    }
  }
  if (state.nextSeq>start) await request(tx.objectStore('meta').put(state));
  return {start,stored:state.nextSeq-start,refused};
}
