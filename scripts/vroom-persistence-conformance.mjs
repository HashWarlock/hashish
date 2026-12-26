// Exercise both SQLite adapters from pinned Chord. The local Durable Object
// binding below implements only the SQL cursor and transaction boundary.
import assert from 'node:assert/strict';
import {mkdtempSync,readFileSync,rmSync,writeFileSync} from 'node:fs';
import {join} from 'node:path';
import {tmpdir} from 'node:os';
import {DatabaseSync} from 'node:sqlite';
import {execFileSync} from 'node:child_process';
import {storeReference} from './vroom-store-reference.mjs';

const [repo,mode,driver]=process.argv.slice(2);
assert.ok(repo && ['--check','--write'].includes(mode) && process.argv.length<=5);
if(driver)assert.equal(mode,'--check');
const {revision,sqliteBackend,openStore,openNodeSqliteDatabase,context,defineDocument,
  obj,int,str,Persistence,storedAfter,track,DurableObjectSqliteDatabase}=
    await storeReference(repo,{persistence:true});
const owner='app.store',name='notes.note';
const definition=defineDocument(name,{schema:obj({title:str(),n:int()}),version:1,
  initial:()=>({title:'',n:0}),persist:true,keyed:true,checkpointWhen:(_v,_ops,info)=>info.deltasSinceBase>=2});
const declarations=[{name,schema:definition.schema,version:1,initial:definition.initial(context),persist:true,keyed:true}];
const tmp=mkdtempSync(join(tmpdir(),'vroom-persistence-'));

function binding(database){
  return {
    sql:{exec(text,...args){
      const rows=database.prepare(text).all(...args);
      const cursor=rows.values();
      return {next:()=>cursor.next(),toArray:()=>Array.from(cursor)};
    }},
    async transaction(fn){
      database.exec('BEGIN IMMEDIATE');
      try{const result=await fn();database.exec('COMMIT');return result}
      catch(e){database.exec('ROLLBACK');throw e}
    }
  };
}
async function open(file,host){
  const local=host==='object'?new DatabaseSync(file):undefined;
  const db=local?new DurableObjectSqliteDatabase(binding(local)):await openNodeSqliteDatabase(file);
  const store=await openStore(sqliteBackend(db),context,{outbox:true});
  const notes=new Persistence(store,owner,'chord',name);
  async function load(key){
    const row=await notes.read(key,context);
    return row?notes.decode(row,definition,context):null;
  }
  async function commit(changes){
    const writes=[],edits=[];
    for(const input of changes){
      const {key,id,revision,retire=false,value}=input;
      const old=await load(key);
      assert.equal(id,old?.stored.id??0);
      assert.equal(revision,old?.stored.revision??0);
      let prepared;
      if(value){
        const tracker=track(!retire && old?old.value:definition.initial(context));
        const draft=tracker.beginChange();
        draft.state.n=value.n;
        if(draft.state.title!==value.title)draft.state.title=value.title;
        prepared=draft.prepare();
      }
      edits.push(notes.stage(key,definition,old?.stored,{prepared,retires:retire},writes));
    }
    await store.commit(writes,{admit:()=>true,adopt:()=>{}},context);
    for(let i=0;i<edits.length;i++)
      assert.deepEqual(storedAfter(edits[i]),(await load(changes[i].key))?.stored);
  }
  async function inspect(){
    const keys=[];
    for(;;){
      const page=await notes.keys(keys.at(-1),2,context);
      if(page.length===0)break;
      keys.push(...page);
    }
    const rows=await Promise.all(keys.map(load));
    const commits=await store.outbox.read(0,100,context);
    return {frame:{sequence:store.lastSeq,keys,rows},commits};
  }
  return {commit,inspect,close:async()=>{await store.close(context);local?.close()}};
}
const put=(key,id,revision,n,retire=false)=>({name,key,id,revision,value:{title:'',n},...(retire?{retire}:{})});
const drop=(key,id,revision)=>({name,key,id,revision,retire:true});
const batches=[
  [put('a',0,0,1)],
  [put('a',2,1,2)],
  [put('a',2,2,3)],
  [put('a',2,3,4)],
  [put('b',0,0,2),put('a',2,4,3,true),drop('c',0,0)],
  [put('👍',0,0,8),put('\ue000',0,0,7),put('é',0,0,5),put('a',4,1,6)],
  [drop('a',4,2),drop('b',3,1)],
  [put('a',0,0,11)]
];
function schema(file){
  const db=new DatabaseSync(file,{readOnly:true});
  try{
    const sql=db.prepare("SELECT sql FROM sqlite_schema WHERE sql IS NOT NULL ORDER BY type DESC,name").all();
    return sql.map(row=>row.sql+';\n').join('');
  }finally{db.close()}
}
async function run(host,file){
  let state=await open(file,host);
  const frames=[(await state.inspect()).frame];
  let commits=[];
  for(const batch of batches){
    await state.commit(batch);
    await state.close();
    state=await open(file,host);
    const result=await state.inspect();
    frames.push(result.frame);
    commits=result.commits;
  }
  await state.close();
  return {frames,commits};
}
function check(path,text){
  const url=new URL('../hashish/internal/durable/'+path,import.meta.url);
  if(mode==='--write')writeFileSync(url,text);
  else assert.equal(readFileSync(url,'utf8').replaceAll('\r\n','\n'),text);
}
try{
  const file=join(tmp,'node.sqlite');
  const result=await run('node',file);
  const ddl=schema(file);
  const other=join(tmp,'object.sqlite');
  assert.deepEqual(await run('object',other),result);
  assert.equal(schema(other),ddl);
  const fixture={revision,owner,declarations,checkpoint:2,batches,...result};
  check('testdata/pi-persistence.json',JSON.stringify(fixture,null,2)+'\n');
  check('pi_documents.sql',ddl);
  console.log('Pinned Node and Durable Object SQL adapters agree on eight commits and nine snapshots');
  if(driver){
    // Alternate writers on a fresh private file for each host and starting
    // implementation. Reopen independently after every commit.
    for(const host of ['node','object']){
      for(const first of ['pi','v']){
        const name=host+'-'+first+'.sqlite';
        const path=join(tmp,name);
        for(const [i,batch] of batches.entries()){
          if((i%2===0)===(first==='pi')){
            const state=await open(path,host);
            await state.commit(batch);
            await state.close();
          }else{
            execFileSync(driver,[tmp,name,'commit',String(i)],{stdio:'inherit'});
          }
          const state=await open(path,host);
          const got=await state.inspect();
          await state.close();
          assert.deepEqual(got.frame,result.frames[i+1]);
          assert.deepEqual(got.commits,result.commits.slice(0,i+1));
          execFileSync(driver,[tmp,name,'read',String(i+1)],{stdio:'inherit'});
        }
      }
    }
    console.log('32 alternating file commits and 64 independent reads agree');
  }
}finally{rmSync(tmp,{recursive:true,force:true})}
