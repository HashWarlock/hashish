// Assembled by scripts/vroom-cloudflare-conformance.mjs. Every case gets
// its own local SQLite-backed Durable Object. No fetch handler or listener.
import {DurableObject} from 'cloudflare:workers';
import * as pi from './durable-src-storage-sqlite-cloudflare.mjs';
import * as vroom from './storage.mjs';
import {register,reopening} from './pinned.mjs';
import {harness} from './storage-harness.mjs';

const phase='@PHASE@';
const engines={pi,vroom};
const {expect,assertions}=harness();
const root={type:'conversation',value:{id:1}};
const entry=id=>({type:'entry',value:{id,conversationId:1,kind:'message'}});
const open=(engine,storage,prefix)=>engine.openDurableObjectSqliteStorage(storage,{prefix});

// Two of Chord's tests observe the same underlying database directly.
// Read through the real binding, with an optional cursor observer.
function chordHost(storage) {
  return {
    DatabaseSync:class {
      prepare(query) {return {all:()=>storage.sql.exec(query).toArray()};}
    },
    durableObjectStorage(_db,observe) {
      if (!observe) return storage;
      return {
        transaction:f=>storage.transaction(f),
        sql:{exec(...args) {
          const cursor=storage.sql.exec(...args);
          return {
            next(){observe('next');return cursor.next();},
            toArray(){observe('toArray');return cursor.toArray();},
          };
        }},
      };
    },
  };
}

export class Session extends DurableObject {
  async run(engine,mode,index) {
    const storage=this.ctx.storage,api=engines[engine],other=engine==='pi'?vroom:pi;
    const runner=harness();
    let switches=0;
    register({
      ...runner,...chordHost(storage),env:this.env,
      DurableObjectSqliteDatabase:api.DurableObjectSqliteDatabase,
      runInDurableObject:(_stub,body)=>body(this,this.ctx),
      async openDurableObjectSqliteStorage(binding,{prefix}) {
        const current=await open(api,binding,prefix);
        if (mode==='live') return current;
        const factory={open:name=>{
          switches++;
          return open(mode==='alternate'&&switches%2?other:api,binding,name);
        }};
        return reopening(factory,current,prefix);
      },
    });
    expect(runner.additional.length).toBe(43);
    const test=runner.additional[index];
    try {await test.run();}
    catch (e) {console.error(engine,mode,index,test.name,e.stack);throw e;}
    return switches;
  }

  async persist(engine) {
    const storage=this.ctx.storage;
    const db=await open(engines[engine],storage,'shared_');
    const received=[];
    if (phase==='initial') {
      const result=await db.commit([[root],[entry(7)],[root],[entry(8)]],(i,s)=>received.push([i,s]),{});
      expect(result.kind).toBe('refused');
      expect(received).toEqual([[0,1],[1,2]]);
    } else {
      expect(await db.entry(7,{})).toEqual({entry:entry(7).value,commitSeq:2});
      expect(await db.entry(8,{})).toBeUndefined();
      expect(await db.mintId()).toBe(8);
      await db.commit([[entry(8)]],(i,s)=>received.push([i,s]),{});
      expect(received).toEqual([[0,3]]);
    }
    await db.close({});
    await storage.sync();
  }

  // One sample spans five commits, page reads and close/reopen checks.
  // Measure a complete object RPC externally, including the final sync.
  async measure(engine,first) {
    const storage=this.ctx.storage;
    let calls=0;
    const counted={
      sql:{exec(...args){calls++;return storage.sql.exec(...args);}},
      transaction:body=>storage.transaction(body),
    };
    let db=await open(engines[engine],counted,'bench_');
    if (first===2) await db.commit([[root]],()=>{},{});
    for (let id=first;id<first+5;id++) {
      const write=entry(id);
      write.value.text='x'.repeat(256);
      const result=await db.commit([[write]],()=>{},{});
      expect(result.stored).toBe(1);
      const page=await db.scanEntries({conversationId:1},10,undefined,{});
      expect(page.items.length).toBe(Math.min(id-1,10));
      expect(page.items[0]).toEqual(write.value);
      await db.close({});
      db=await open(engines[engine],counted,'bench_');
      expect((await db.entry(id,{})).entry).toEqual(write.value);
    }
    await db.close({});
    await storage.sync();
    return calls;
  }

  async failures() {
    const storage=this.ctx.storage,sql=storage.sql;
    // Inject a failure after writes in a later batch, then a rollback
    // after all SQL has run but before the host transaction resolves.
    for (const point of ['write','commit']) {
      const prefix=point+'_';
      let armed=false;
      const fault={
        sql:{exec(query,...args) {
          const cursor=sql.exec(query,...args);
          if (armed&&point==='write'&&query.startsWith('INSERT INTO write_entries')) throw Error('write fault');
          return cursor;
        }},
        transaction:body=>storage.transaction(async ()=>{
          const result=await body();
          if (armed&&point==='commit') throw Error('commit fault');
          return result;
        }),
      };
      const db=await open(vroom,fault,prefix),receipts=[];
      armed=true;
      await expect(db.commit([[root],[entry(2)]],(i,s)=>receipts.push([i,s]))).rejects.toThrow(point+' fault');
      expect(receipts).toEqual([]);
      await db.close();
      const recovered=await open(pi,storage,prefix);
      expect(await recovered.conversation(1,{})).toBeUndefined();
      expect(await recovered.entry(2,{})).toBeUndefined();
      expect(await recovered.mintId()).toBe(2);
      await recovered.commit([[root]],(i,s)=>receipts.push([i,s]),{});
      expect(receipts).toEqual([[0,1]]);
      await recovered.close({});
    }
    for (const prefix of ['','1a','table-','SQLitE_internal','x\0','a\n',null])
      await expect(open(vroom,storage,prefix)).rejects.toThrow('prefix');
    const adapter=new vroom.DurableObjectSqliteDatabase(storage);
    for (const n of [9007199254740992n,-9007199254740992n,(1n<<64n)+1n])
      await expect(adapter.get('SELECT ? AS n',n)).rejects.toThrow(RangeError);
    const bytes=new Uint8Array([0,12,34,56]).subarray(1,3);
    expect(await adapter.get('SELECT ? AS b',bytes)).toEqual({b:new Uint8Array([12,34])});
    const one=await open(vroom,storage),two=await open(vroom,storage),isolated=await open(vroom,storage,'private_');
    expect(await Promise.all([one.mintId(),two.mintId(),isolated.mintId()])).toEqual([2,3,2]);
    const ok=one.commit([[root]],()=>{});
    const closed=one.close();
    await expect(one.conversation(1)).rejects.toThrow('closed');
    await Promise.all([ok,closed]);
    expect(await two.conversation(1)).toEqual(root.value);
    expect(await isolated.conversation(1)).toBeUndefined();
    await two.close();
    await isolated.close();
    // Roll back a 2 → 3 migration that cannot preserve a legacy index.
    sql.exec('UPDATE private_durable_schema SET version=2');
    const legacy=JSON.stringify('task\0kind');
    sql.exec("INSERT INTO private_tasks VALUES(4,1,?,'waiting',0,0,'{}')",legacy);
    await expect(open(vroom,storage,'private_')).rejects.toThrow();
    expect(sql.exec('SELECT version FROM private_durable_schema').one().version).toBe(2);
    expect(sql.exec('SELECT kind FROM private_tasks').one().kind).toBe(legacy);
    sql.exec('UPDATE private_tasks SET kind=?',JSON.stringify('task.kind'));
    await (await open(vroom,storage,'private_')).close();
    expect(sql.exec('SELECT kind FROM private_tasks').one().kind).toBe('task.kind');
    sql.exec('UPDATE private_durable_schema SET version=4294967299');
    await expect(open(vroom,storage,'private_')).rejects.toThrow('schema');
    expect(sql.exec('SELECT version FROM private_durable_schema').one().version).toBe(4294967299);
    sql.exec('DELETE FROM private_durable_schema');
    await expect(open(vroom,storage,'private_')).rejects.toThrow('schema');
    const typed=await open(vroom,storage,'typed_');
    for (const requestId of ['bad\0id','bad\ud800']) {
      const submission={type:'submission',value:{id:2,conversationId:1,status:'queued',requestId}};
      await expect(typed.commit([[root],[submission]],()=>{})).rejects.toThrow('indexed text');
      expect(await typed.conversation(1)).toBeUndefined();
    }
    await typed.close();
    sql.exec("UPDATE durable_metadata SET next_id='00'");
    await expect(open(vroom,storage)).rejects.toThrow('ID');
    sql.exec("UPDATE durable_metadata SET next_id='2'");
    sql.exec("INSERT INTO record_ids VALUES(3,'entry')");
    await expect(open(vroom,storage)).rejects.toThrow('watermarks');
  }
}

export default {
  async test(_controller,env) {
    const sessions=env.SESSIONS;
    const fresh=()=>sessions.get(sessions.newUniqueId());
    if (phase==='initial') {
      for (const engine of Object.keys(engines)) {
        for (const mode of ['live','reopen','alternate']) {
          const count=mode==='live'?43:32;
          let switches=0;
          for (let i=0;i<count;i++) switches+=await fresh().run(engine,mode,i);
          if (mode!=='live') expect(switches).toBe(162);
          console.log(engine,mode,count,'passed, reopens',switches);
        }
      }
      const perf={pi:fresh(),vroom:fresh()};
      const samples={pi:[],vroom:[]};
      for (let i=0;i<32;i++) {
        for (const engine of (i%2?['pi','vroom']:['vroom','pi'])) {
          const start=performance.now();
          const statements=await perf[engine].measure(engine,2+5*i);
          const elapsed=performance.now()-start;
          if (i>=2) samples[engine].push([elapsed,statements]);
        }
      }
      console.log('RPC samples',JSON.stringify(samples));
      await fresh().failures();
      console.log('Rollback, receipt, queue, prefix, corruption, integer and BLOB checks passed');
    }
    for (const name of ['pi','vroom']) {
      const writer=phase==='initial'?name:(name==='pi'?'vroom':'pi');
      await sessions.get(sessions.idFromName(name)).persist(writer);
      console.log(phase,name,'storage opened by',writer);
    }
  },
};
