// Normalized SQLite rows keep these checks independent of page layout,
// SQLite build and JSON key order. Only synthetic test databases are used.
import {DatabaseSync} from 'node:sqlite';
import {readFileSync} from 'node:fs';

export const fixturePath=new URL('../../hashish/internal/durable/testdata/pi-sqlite.json',import.meta.url);
export const jsonl=JSON.parse(readFileSync(new URL('pi-jsonl-commit.json',fixturePath),'utf8'));
export const names=['durable_schema','durable_metadata','record_ids','conversations','entries',
  'tasks','submissions','documents','document_revisions'];

export function rows(path,prefix='') {
  const db=new DatabaseSync(path,{readOnly:true});
  try {
    const result={};
    for(const table of names) {
      const order=table==='document_revisions'?'document_id,seq':table.startsWith('durable_')?'singleton':'id';
      result[table]=db.prepare('SELECT * FROM '+prefix+table+' ORDER BY '+order).all().map(row=>{
        const copy={...row};
        for(const key of ['record','content'])if(key in copy)copy[key]=JSON.parse(copy[key]);
        return copy;
      });
    }
    return result;
  }finally{db.close()}
}

// Reuse the initial batches of the pinned commit suite. Fill unused
// sequence numbers with empty commits. None of the seven seeds is compacted.
export function seed(files) {
  const records=Object.values(files).flatMap(text=>text.trim().split('\n').filter(Boolean).map(JSON.parse));
  const batches=[];
  for(const {seq,writes} of records.filter(r=>r.type==='commit')) {
    while(batches.length<seq-1)batches.push([]);
    batches.push(writes.map(({ordinal,...write})=>{
      if(ordinal===undefined)return write;
      const {payload}=records.find(r=>r.type==='record' && r.seq===seq && r.ordinal===ordinal);
      return payload.type==='task'?payload:{...write,content:payload.content};
    }));
  }
  return batches;
}
