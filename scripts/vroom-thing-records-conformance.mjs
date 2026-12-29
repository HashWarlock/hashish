// Run RecordWrites and PendingMakesRun directly from the pinned sources.
// The adapter supplies transaction rows, a make callback and synthetic IDs.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';
import {DatabaseSync} from 'node:sqlite';
import {mock} from 'node:test';
const [repo,mode]=process.argv.slice(2);
assert.ok(repo && ['--check','--write'].includes(mode)&&process.argv.length===4);
const {revision}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.equal(revision,'24110871cb139a4a4cfb77fcec32cc6ceb147708');
const source=(file,head)=>{
  const body=execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',
    revision+':apps/roam/'+file],{encoding:'utf8'});
  const start=body.indexOf(head);assert.ok(start>=0);
  return body.slice(start).replace(/^export /gm,'');
};
const js=stripTypeScriptTypes([
  source('src/things/jobs.ts','export const FIRST_DELAY ='),
  source('src/things/pending-makes.ts','export class PendingMakesRun'),
  source('src/things/thing-records.ts','export class RecordWrites'),
  source('test/things/thing-records.test.ts','function candidate('),
].join('\n'));
const tests=[],context={},ids={thing:value=>value};
const helpers={
  assert,context,ids,setup,BY:{kind:'plugin',plugin:'test.maker'},OWNER:'test.records',
  describe:(_,fn)=>fn(),it:(name,fn)=>tests.push({name,fn}),
  testNames:{thing:name=>({name})},defineFacet:fn=>fn,thingServer:(_,def,methods)=>methods,
  MakingJob:'making',MadeJob:'made',RecordsTable:'records',NOT_ARCHIVED:0,
  invalid:(_,text)=>new Error(text),eq:(a,b)=>a===b,and:(a,b)=>a&&b,
  query:()=>({where:match=>({orderBy:(key,order)=>({match,key,order})})}),
};
const pi=Function(...Object.keys(helpers),'"use strict";\n'+js+
  '\nreturn {RecordWrites,PendingMakesRun,refusedRecordWrite};')(...Object.values(helpers));

function makeWorld(){
  const db=new DatabaseSync(':memory:');
  db.exec('CREATE TABLE records(token TEXT PRIMARY KEY,thing TEXT,owner TEXT,committed INTEGER);');
  const phases=new Map([['card','live']]);
  const rows=()=>db.prepare('SELECT * FROM records ORDER BY token').all()
    .map(r=>({...r,committed:!!r.committed}));
  const making=new pi.PendingMakesRun({job:()=>({start:async()=>{}})},{retire:async()=>{}});
  const writes=new pi.RecordWrites({things:'things',records:'records'},id=>making.makingThingKind(id));
  async function call(method,args,intervene){
    const checks=[];
    const tx={
      check:fn=>checks.push(fn),
      get(table,row){
        if(table==='records')return rows().find(r=>r.token===row.token);
        const phase=phases.get(row.thing);
        if(phase)return {archivedAt:phase==='live'?0:1};
      },
      put:(_,r)=>db.prepare('INSERT INTO records VALUES(?,?,?,?)').run(r.token,r.thing,r.owner,+r.committed),
      update:(_,r,value)=>db.prepare('UPDATE records SET committed=? WHERE token=?').run(+value.committed,r.token),
      delete:(_,r)=>db.prepare('DELETE FROM records WHERE token=?').run(r.token),
      rows:(_,{match,key,order})=>{
        assert.equal(order,'asc');
        return rows().filter(match).sort((a,b)=>key(a)<key(b)?-1:key(a)>key(b)?1:0);
      },
    };
    db.exec('BEGIN');
    try{
      const result=await writes[method](tx,args);
      if(intervene)await intervene();
      for(const check of checks)check();
      db.exec('COMMIT');
      return result;
    }catch(e){
      db.exec('ROLLBACK');
      return pi.refusedRecordWrite(e);
    }
  }
  return {call,rows,phases,making,close:()=>db.close()};
}
async function setup(t,more=[]){
  const world=makeWorld();
  t.after(world.close);
  const {call,phases,rows,making}=world;
  const thingRecords={};
  for(const name of ['reserve','commit','cancelPending','remove','isBound','pending','checkThing']){
    thingRecords[name]=row=>call(name,name==='pending'?row.owner:name==='checkThing'?row.thing:row);
  }
  const page=async(filter,limit)=>({items:rows().filter(r=>r.committed&&
    Object.entries(filter).every(([key,value])=>r[key]===value)).slice(0,limit)
    .map(({owner,thing,token})=>({owner,thing,token}))});
  thingRecords.records={one:{page},ofThing:{page}};
  const things={
    setArchived:async({archived})=>phases.set('card',archived?'archived':'live'),
    remove:async({thing})=>phases.delete(thing),
    async make(args){
      const request={...args,thing:'building',makes:'thing'};
      await making.begin(request,context);
      try{await more[0].facet({}).making(request)}catch(e){await making.undo(request);throw e}
    },
  };
  return {thing:'card',workspace:'board',pi:'root',thingRecords,things,running:{rows}};
}
assert.equal(tests.length,4);
for(const {fn} of tests){
  const close=[];
  try{await fn({mock,after:cleanup=>close.push(cleanup)})}
  finally{mock.restoreAll();for(const cleanup of close)cleanup()}
}
const data={revision,suites:tests.map(t=>t.name),steps:[]};
const world=makeWorld();
const invoke=async(method,thing='card',owner='demo.records',token='token',intervene=false)=>{
  let result;
  const row={owner,thing,token};
  if(method==='live'||method==='archived'){world.phases.set(thing,method);result='ok'}
  else if(method==='absent'){world.phases.delete(thing);result='ok'}
  else if(method==='making'){
    await world.making.begin({thing,makes:'thing',kind:'card',workspace:'board'},context);result='ok';
  }else{
    const key=method==='owners'?thing:method==='pending'?owner:row;
    const actual=await world.call(method,key,intervene?()=>world.making.undo({thing,kind:'card'}):null);
    result=Array.isArray(actual)?actual.join(','):actual?.kind??actual?.token??String(actual);
  }
  data.steps.push({method,thing,owner,token,intervene,result});
};
await invoke('live');
for(const name of ['reserve','pending','owners','isBound','remove','reserve','commit','cancelPending','isBound','pending','commit'])await invoke(name);
for(const name of ['isBound','remove','commit'])await invoke(name,'card','demo.notes');
await invoke('live','alpha');
await invoke('reserve','alpha','demo.records','first');
await invoke('reserve','card','demo.notes','late');
await invoke('reserve','card','demo.records','last');
await invoke('owners');
await invoke('pending');
await invoke('cancelPending','card','demo.records','first');
await invoke('pending');
await invoke('cancelPending','alpha','demo.records','first');
await invoke('pending');
await invoke('archived');
await invoke('commit','card','demo.records','last');
await invoke('reserve','card','demo.notes','archived');
await invoke('absent');
await invoke('owners');
await invoke('remove');
await invoke('cancelPending','card','demo.records','last');
await invoke('owners');
await invoke('making','building');
await invoke('reserve','building','demo.notes','race');
await invoke('commit','building','demo.notes','race',true);
await invoke('isBound','building','demo.notes','race');
await invoke('pending','building','demo.notes','race');
await invoke('cancelPending','building','demo.notes','race');
await invoke('owners','building');
world.close();
const fixture=new URL('../hashish/testing/testdata/pi-thing-records.json',import.meta.url);
const text=JSON.stringify(data,null,2)+'\n';
if(mode==='--write')writeFileSync(fixture,text);
else assert.equal(readFileSync(fixture,'utf8'),text);
console.log('Pi Things ran '+tests.length+' record cases and '+data.steps.length+' operations.');
