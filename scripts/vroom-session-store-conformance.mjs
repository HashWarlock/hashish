// Run every store callback against Pi's serveStore. Supply a local table
// adapter, fake time, a private directory and a test runner. All changes to
// agent rows use actual SQLite statements so the SQL observer runs as written.
import assert from 'node:assert/strict';
import {mock} from 'node:test';
import {execFileSync} from 'node:child_process';
import {DatabaseSync,StatementSync} from 'node:sqlite';
import {mkdtemp,stat,rmdir} from 'node:fs/promises';
import {join} from 'node:path';
import {tmpdir} from 'node:os';
import {source,evaluate,revision,save} from './lib-pinned-roam.mjs';

const read=name=>source('plugins/sessions/'+name+'.ts');
const code=read('store'), tables=read('tables'), file=read('test/store.test');
const chord=execFileSync('git',['--no-replace-objects','-C',process.argv[2],'cat-file','blob',
  revision+':packages/chord/src/store/text.ts'],{encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}});
const compareText=evaluate(chord,{},'compareText');
const runnerSource=source('test/sessions-server.ts');
const runnerAt=runnerSource.indexOf('export function testRunner(');
const testRunner=evaluate(runnerSource.slice(runnerAt,runnerSource.indexOf('\n/**',runnerAt)),{},'testRunner');
const {machineOf,providerOf}=evaluate(tables.slice(tables.indexOf('export function machineOf(')),
  {NO_MACHINE:'',NO_PROVIDER:''},'{machineOf,providerOf}');
const context={},AgentStore={},SessionRemoved={},ServerRuntime={},ROOT_CONVERSATION='1';
const ids=new Proxy({},{get:()=>value=>value});
const quote=name=>'"'+name+'"';
function table(name,key,columns){
  const keys=key.split(' ');
  return {name:quote('pi.sessions.'+name),keys,columns:[...keys,...columns.split(' ')]};
}
const Agents=table('agents','agentThing','session createdAt main model provider location machine standIn incarnation seq run busy active pending lastMessageAt answeredAt wakeAt');
const Conversations=table('conversations','agentThing conversation','name model location run lastActivityAt archived subagent forked');
const Settings=table('settings','agentThing conversation','session name model location compaction tools machine provider forkedAt reply');
const Recent=table('recent','person machine folder','usedAt');
const query=()=>({filters:[],order:[],where(fn){this.filters.push(fn);return this;},
  orderBy(read,dir){this.order.push([read,dir==='desc'?-1:1]);return this;}});
function adapter(db){
  const lookup=(t,k)=>t.keys.map(col=>JSON.stringify(k[col]));
  const where=t=>t.keys.map(col=>quote(col)+'=?').join(' AND ');
  const decode=row=>row && Object.fromEntries(Object.entries(row).filter(([,v])=>v!==null).map(([k,v])=>[k,JSON.parse(v)]));
  const read=(t,q)=>{
    let rows=db.prepare('SELECT * FROM '+t.name).all().map(decode);
    for(const predicate of q.filters)rows=rows.filter(predicate);
    return rows.sort((a,b)=>{
      for(const [get,dir] of [...q.order,...t.keys.map(k=>[r=>r[k],1])]){
        const x=get(a),y=get(b);
        if(x!==y)return dir*(typeof x==='string'?compareText(x,y):x-y);
      }
      return 0;
    });
  };
  const cols=(t,row)=>{
    const out=Object.keys(row);
    for(const k of out)assert.ok(t.columns.includes(k),k);
    return out;
  };
  const tx={
    get:(t,k)=>decode(db.prepare('SELECT * FROM '+t.name+' WHERE '+where(t)).get(...lookup(t,k))),
    put(t,row){
      const keys=cols(t,row);
      db.prepare('INSERT OR REPLACE INTO '+t.name+' ('+keys.map(quote)+') VALUES ('+keys.map(()=>'?')+')')
        .run(...keys.map(k=>JSON.stringify(row[k])));
    },
    update(t,key,row){
      const keys=cols(t,row);
      db.prepare('UPDATE '+t.name+' SET '+keys.map(k=>quote(k)+'=?').join(',')+' WHERE '+where(t))
        .run(...keys.map(k=>JSON.stringify(row[k])),...lookup(t,key));
    },
    delete(t,k){db.prepare('DELETE FROM '+t.name+' WHERE '+where(t)).run(...lookup(t,k));},
    deleteWhere(t,predicate){for(const row of read(t,query().where(predicate)))this.delete(t,row);},
    page:(t,q,n)=>({items:read(t,q).slice(0,n)}),rows:read,
  };
  const table=t=>{
    db.exec('CREATE TABLE '+t.name+' ('+t.columns.map(k=>quote(k)+' TEXT').join(',')+
      ', PRIMARY KEY ('+t.keys.map(quote)+')) WITHOUT ROWID');
    return {...t,get:key=>tx.get(t,key)};
  };
  return {table,async tx(run){
    const checks=[];
    db.exec('BEGIN IMMEDIATE');
    try{
      const result=await run({...tx,check:fn=>checks.push(fn)});
      for(const check of checks)check();
      db.exec('COMMIT');
      return result;
    }catch(err){db.exec('ROLLBACK');throw err;}
  },queries:(t,{map},handlers)=>Object.fromEntries(Object.entries(handlers).map(([k,fn])=>
    [k,{page:(args,n)=>({items:read(t,fn(args)).slice(0,n).map(map)})}]))};
}

const storeSource=code.slice(code.indexOf('export function serveStore('));
let clock=1000;
const {serveStore,fence}=evaluate(storeSource,{
  AgentStore,SessionRemoved,ServerRuntime,Agents,Settings,Conversations,Recent,
  ROOT_MAIN:ROOT_CONVERSATION,MAIN_NAME:'main',NO_MACHINE:'',NO_PROVIDER:'',NO_TIME:0,RECENT_FOLDERS:5,
  and:(...terms)=>terms.every(Boolean),eq:(a,b)=>a===b,inArray:(a,all)=>all.includes(a),
  invalid:(_,message)=>new Error(message),messages:{message:key=>key},
  epochNow:()=>clock,compareText,query,machineOf,providerOf,
},'{serveStore,fence}');
const directory=await mkdtemp(join(tmpdir(),'session-store-'));
const cases=[], entries=[];
let running, trace;
// Normalize only the test directory after Pi has used the native path.
// Preserve every other spelling, including non-BMP text and backslashes.
const json=value=>JSON.stringify(value,(_key,v)=>{
  if(v===join(directory,'not-made'))return '/private-test/not-made';
  return v===directory?'/private-test':v;
});
function server(){
  const db=new DatabaseSync(':memory:'),runner=testRunner(),current=new Map(),identity=new Map();
  let raw,again;
  const reads=[];
  const runtime={value:{runner:async()=>runner,currentWorker:key=>{
    const value=current.get(key)??'';
    reads.push(value);
    return value;
  }}};
  serveStore({serve(type,factory){
    if(type===AgentStore)raw=factory({},{...adapter(db),registry:key=>key===ServerRuntime?runtime:{value:[]}});
  }});
  const store={...raw};
  const items=(q,args)=>q.page(args,100).items;
  function snapshot(agentThing){
    const a={agentThing};
    const row=items(raw.agents.one,a)[0];
    if(!row)return null;
    const {createdAt,session,main,model,location,standIn,incarnation,seq,run,busy,wakeAt,lastMessageAt,answeredAt}=row;
    return {agentThing,createdAt,session,main,model,location,standIn,
      work:{incarnation,seq,run:run.kind,busy,wakeAt,lastMessageAt,answeredAt,
        pending:items(raw.agents.pending,{}).some(r=>r.agentThing===agentThing)},
      settings:items(raw.settings.ofAgentThing,a),conversations:items(raw.conversations.ofAgentThing,a),
      subagents:items(raw.subagents.of,{...a,archived:false}),archived:items(raw.archivedKeys.of,a),
      archivedAgents:items(raw.subagents.of,{...a,archived:true})};
  }
  for(const [method,fn] of Object.entries(raw)){
    if(typeof fn==='function'){
      store[method]=async(args,ctx)=>{
        if(method==='insert')identity.set(args.agentThing,args.session);
        const agent=args.agentThing??[...identity.keys()].find(k=>identity.get(k)===args.session);
        reads.length=0;
        let answer='ok',seq=0;
        try{
          const reply=await fn(args,ctx);
          if(method==='report'){answer=reply.kind;seq=reply.seq??0;}
          return reply;
        }catch(e){
          answer='rejected';
          throw e;
        }finally{
          const row={method,args:json(args),at:clock,session:identity.get(agent)??'',current:[...reads],
            answer,seq,blocked:method==='remove' && runner.failing.has(identity.get(agent)),view:json(snapshot(agent))};
          trace.steps.push(row);
        }
      };
    } else if(['recent','agentChoices','settingChoices'].includes(method)){
      store[method]=Object.fromEntries(Object.entries(fn).map(([k,h])=>[k,{page:(args,n)=>{
        const page=h.page(args,n);
        trace.steps.push({method:method+'.'+k,args:json(args),view:json(page.items)});
        return page;
      }}]));
    }
  }
  return {store,current,home:directory,agentOf:id=>id,runners:[runner],removed:()=>runner.removed,
    async session(name,opts={}){
      const id=name.toLowerCase();
      await store.insert({session:id,agentThing:id,model:null,location:null,standIn:'',...opts},context);
      return id;
    },n:{world:{reload:async()=>{trace.steps.push({method:'reload'});}},
      things:{removeWorkspace:async({workspace})=>{
        again=async()=>{try{await store.remove({agentThing:workspace},context);again=undefined;}catch{}};
        await again();
      }}},retry:async()=>again?.(),close:()=>db.close()};
}
const hooks={before:[],after:[]};
function describe(_name,body){
  const n=hooks.before.length,m=hooks.after.length;
  body();
  hooks.before.length=n;
  hooks.after.length=m;
}
const environment={
  context,ids,ROOT_CONVERSATION,join,stat,StatementSync,Machine:{},AgentKind:{},ModelProvider:{},assert,
  sessionsServer:()=>running,
  eventually:async(read,ok)=>{
    for(let i=0;i<10;i++){if(ok(await read()))return;await running.retry();}
    assert.fail('retry did not settle');
  },
  it:(title,fn)=>entries.push({title,fn,before:[...hooks.before],after:[...hooks.after].reverse()}),describe,
  mock:{timers:{enable:opts=>{clock=opts.now;},tick:n=>{clock+=n;},reset(){}}},
  beforeEach:fn=>hooks.before.push(fn),afterEach:fn=>hooks.after.push(fn),
  fence:(row,worker,value,current)=>{
    const answer=fence(row,worker,value,current);
    trace.steps.push({method:'fence',args:json({row,worker,value,current}),answer});
    return answer;
  },
};
try{
  evaluate(file,environment);
  assert.equal(entries.length,43);
  for(const entry of entries){
    clock=1000;
    running=server();
    trace={title:entry.title,steps:[]};
    try{
      for(const setup of entry.before)await setup();
      await entry.fn({mock});
      assert.ok(trace.steps.length);
      cases.push(trace);
    }finally{
      mock.restoreAll();
      for(const cleanup of entry.after)await cleanup();
    }
  }
}finally{await rmdir(directory);}
const all=cases.flatMap(c=>c.steps);
save('internal/roomplugins/testdata/pi-session-store.json',{cases});
console.log('Pi session store',cases.length,'callbacks',all.length,'steps',
  all.filter(x=>x.answer==='rejected').length,'refusals',all.filter(x=>x.method==='report').length,'reports');
