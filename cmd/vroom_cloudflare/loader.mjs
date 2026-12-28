// Build with scripts/build-vroom-canvas.v --cloudflare <output-dir>.
// The caller owns the Durable Object and authorization. No network entrypoint.
import binary from './storage.wasm';
const {exports:v}=new WebAssembly.Instance(binary);
const schema='@SCHEMA@';
const stores='@STORES@';
const migrations='@MIGRATIONS@';

// @driver@

function prefixFor(value) {
  const identifier=typeof value==='string'&&/^[A-Za-z_][A-Za-z0-9_]*$/.test(value);
  const reserved=identifier&&value.toLowerCase().startsWith('sqlite_');
  if (!v.cf_prefix(value===undefined,identifier,reserved)) throw Error('Invalid or reserved SQLite schema prefix');
  return value??'';
}

function migrate(sql,prefix) {
  const table=prefix+'durable_schema';
  const run=n=>{for (const ddl of migrations[n]) sql.exec(ddl.replaceAll('PiPrefix_',prefix));};
  const exists=!sql.exec("SELECT name FROM sqlite_master WHERE type='table' AND name=? COLLATE NOCASE",table).next().done;
  const state=exists?sql.exec('SELECT singleton,version FROM '+table+' LIMIT 2').toArray():[];
  const saved=state[0]?.version;
  let version=v.cf_version(exists,state.length===1&&state[0].singleton===1,saved===(saved|0),saved??0);
  if (version===-1) {run(0);version=0;}
  for (;;) {
    const step=v.pi_schema_step(version,version>=0,true);
    if (step<0) throw Error('Unsupported or corrupt Durable SQLite schema');
    if (!step) return;
    run(step);
    sql.exec('UPDATE '+table+' SET version=? WHERE singleton=1 AND version=?',step,version);
    if (!v.cf_advanced(version,step,changed(sql)===1)) throw Error('Durable SQLite migration lost its version');
    version=step;
  }
}

// Adapt the shared bounded cursor operations to synchronous SQL. Identifiers
// come from the generated plan. Point keys and range edges are bound values.
const IDBKeyRange={bound:(lower,upper,lowerOpen=false,upperOpen=false)=>({lower,upper,lowerOpen,upperOpen})};
const request=value=>Promise.resolve(value);
const list=value=>Array.isArray(value)?value:[value];
function indexed(value) {
  if (typeof value==='string'&&!v.cf_index_text(value.includes('\0'),value.isWellFormed()))
    throw Error('Invalid indexed text');
  return value;
}
function decode(raw) {
  if (!raw) return;
  const row={};
  for (const [name,value] of Object.entries(raw)) {
    if (value===null) continue;
    if (name==='record'||name==='content') row[name]=JSON.parse(value);
    else if (name==='next_id') {
      if (!/^[1-9][0-9]*$/.test(value)||String(Number(value))!==value) throw Error('Invalid next ID');
      row.nextId=Number(value);
    } else row[name.replace(/_([a-z])/g,(_,ch)=>ch.toUpperCase())]=value;
  }
  return row;
}
function encode(row,field) {
  switch (field) {
    case 'singleton':return 1;
    case 'nextId':return String(row.nextId);
    case 'head':return row.record.head??null;
    case 'record':
    case 'content':return JSON.stringify(row[field]);
    default:return indexed(row[field]??null);
  }
}
function objectStores(sql,prefix) {
  function objectStore(name,index) {
    const plan=stores[name],table=prefix+plan.table;
    const keys=index?plan.indexes[index]:plan.keys;
    const save=(row,verb)=>{sql.exec(verb+table+plan.insert,...plan.fields.map(field=>encode(row,field)));};
    return {
      index:key=>objectStore(name,key),
      get(key) {
        const args=name==='meta'?[1]:list(key);
        if (args.length!==keys.length) throw Error('Invalid point key');
        const order=index==='submissions_by_request'?' ORDER BY id':'';
        const match=keys.map(k=>k+'=?').join(' AND ');
        return decode(sql.exec('SELECT * FROM '+table+' WHERE '+match+order+' LIMIT 1',...args.map(indexed)).next().value);
      },
      add:row=>save(row,'INSERT INTO '),
      put:row=>save(row,'INSERT OR REPLACE INTO '),
      delete(bounds) {
        if (name!=='document_revisions'||bounds.lower[0]!==bounds.upper[0])
          throw Error('Expected a single revision history');
        sql.exec('DELETE FROM '+table+' WHERE document_id=?',bounds.lower[0]);
      },
      cursor(bounds,desc) {
        const low=list(bounds.lower),high=list(bounds.upper);
        const n=v.cf_range_width(keys.length,low.length,high.length,index==='documents_by_address');
        if (!n) throw Error('Invalid index range');
        const fixed=keys.slice(0,-n),tail=keys.slice(-n);
        const clauses=fixed.map((key,i)=>{
          if (low[i]!==high[i]) throw Error('Mismatched index bounds');
          return key+'=?';
        });
        if (index==='entry_heads_by_conversation') clauses.push('head IS NOT NULL');
        const edge='('+tail.join(',')+')',marks='('+tail.map(()=>'?').join(',')+')';
        clauses.push(edge+(bounds.lowerOpen?'>':'>=')+marks,edge+(bounds.upperOpen?'<':'<=')+marks);
        const order=tail.map(key=>key+(desc?' DESC':' ASC')).join(',');
        const query='SELECT * FROM '+table+' WHERE '+clauses.join(' AND ')+' ORDER BY '+order;
        return sql.exec(query,...low.map(indexed),...high.slice(-n).map(indexed));
      },
    };
  }
  return {objectStore};
}
function walk(source,keys,descending,visit) {
  const cursor=source.cursor(keys,descending);
  for (;;) {
    const {value,done}=cursor.next();
    if (done||!visit(decode(value))) return;
  }
}

  // @primitives@
  // @documents@
  // @writes@
  // @scans@

export async function openDurableObjectSqliteStorage(storage,{prefix:option}={}) {
  const prefix=prefixFor(option);
  const tx=objectStores(storage.sql,prefix);
  let closing;
  function close() {
    return closing??=dispatch(storage,false,()=>{});
  }
  function run(_tables,body,write=false) {
    if (!v.cf_admit(!!closing,false,false)) return Promise.reject(Error('SqliteStorage is closed'));
    return dispatch(storage,true,()=>write?storage.transaction(()=>body(tx)):body(tx));
  }
  await run(names,async tx=>{
    migrate(storage.sql,prefix);
    const state=await metadata(tx);
    const greatest=storage.sql.exec('SELECT coalesce(max(id),0) AS id FROM '+prefix+'record_ids').one().id;
    if (!Number.isSafeInteger(greatest)||greatest<0||
        !v.pi_metadata(BigInt(state.nextId),BigInt(greatest),BigInt(state.nextSeq),0n))
      throw Error('Invalid Durable SQLite watermarks');
  },true);
  // @methods@
}
