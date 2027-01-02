// Execute all worker/session request callbacks at the source pin. The test
// transport supplies principals, not decisions. Use the same admission,
// permission, store, schema and delivery logic as the upstream test.
import assert from 'node:assert/strict';
import {readFileSync,writeFileSync} from 'node:fs';
import {mock} from 'node:test';
import {setImmediate as tick} from 'node:timers/promises';
import {compile,part,source,mode,revision,world} from './vroom-people-conformance.mjs';
import {file,invalid,forbidden} from './vroom-workspace-rules.mjs';
import {RequestStore,Question,schemas,plugin} from './vroom-request-adapter.mjs';
import {harness,admit,allowed,project,SessionDeliveries} from './vroom-session-delivery-adapter.mjs';

const raw=source('test/things/request-session.test.ts'),cases=[],start=Date.UTC(2025,0,1);
const SessionRequestWrites={},SessionRequests={},Request={},RequestInbox={},Things={};
const id=x=>x,ids=new Proxy({},{get:()=>id}),context={};
const raiseAsServer=compile(part(file('request-server'),'export function raiseAsServer'),{},'raiseAsServer');
const eventually=async(fn,ok=()=>true)=>{
  let last;
  for(let i=0;i<64;i++){
    await tick();
    try{const value=await fn();if(ok(value))return value;}catch(error){last=error;}
  }
  throw last??Error('fixture did not settle');
};
const isChordError=(e,c)=>e.code===c;
const refused=(value,code,key)=>assert.rejects(value,e=>isChordError(e,code)&&(!key||e.details?.message?.key===key));
const noAccess=()=>forbidden('things: the request is not given to this caller');
const byKey=(a,b)=>a.request.localeCompare(b.request)||(a.person??'').localeCompare(b.person??'');
const order=(rows)=>rows.sort(byKey);

async function run(index){
  const f=await world(),{record,tx,store}=f;
  let now=start,clock=()=>start,tail=Promise.resolve();
  const fixture=harness(f,()=>now),{api,db,dispatch,check}=fixture;
  const requests=api.requests;
  const callbacks=[],after=[];
  function turn(method,args,job,advance=false){
    const work=tail.then(async()=>{
      if(now!==clock()){now=clock();record('clock',{now});}
      let value;
      try{value=await job();}
      catch(error){
        if(!['forbidden','invalid'].includes(error.code))throw error;
        record(method,args,error.code+'/'+(error.details?.message?.key??''),true);
        throw error;
      }
      record(method,args,value);
      if(advance)await api.expire();
      dispatch();
      await tick();
      return value;
    });
    tail=work.catch(()=>{});
    return work;
  }
  const home='pi';
  store.pi=home;
  tx.put('workspaces',{workspace:home,name:'Root',kind:'pi.things.pi',parent:'',path:[home],archivedAt:0,private:false});
  store.makeWorkspace=async args=>{
    const workspace=f.mint(),parent=tx.get('workspaces',{workspace:args.workspace});
    tx.put('workspaces',{workspace,name:args.name,kind:args.kind,parent:args.workspace,path:[...parent.path,workspace],
      archivedAt:0,private:false});
    if(args.kind==='test.session')await f.roleOps.systemRow(tx,{kind:'own-agents',session:workspace});
    return record('makeWorkspace',args,workspace);
  };
  const setRole=store.setRole;
  store.setRole=async args=>{
    await setRole(args);
    if(args.party.kind==='agent'&&args.party.session!==args.workspace)tx.update('workspaces',{workspace:args.party.session},{private:true});
  };
  store.setArchived=args=>turn('setArchived',args,async()=>{
    if(args.archived)await requests.departing(db,new Set([args.workspace]),[]);
    tx.update('workspaces',args,{archivedAt:args.archived?now:0});
    return {archived:args.archived};
  });
  store.removeWorkspace=args=>turn('removeWorkspace',args,async()=>{
    tx.delete('workspaces',args);
    for(const row of api.list('requests')){
      if(row.session!==args.workspace&&row.workspace!==args.workspace)continue;
      for(const table of ['request-addressees','conversations','requests'])
        for(const r of api.list(table))if(r.request===row.request)db.delete(table,r);
    }
  });
  db.page=async(table,query,limit,{after})=>{
    if(limit<1||limit>100)throw invalid('args','limit');
    const rows=db.rows(table,query).sort((a,b)=>query.compare(a,b)||b.request.localeCompare(a.request));
    const cursor=r=>(r.closedAt?'c.'+r.closedAt:'o.1')+'.'+r.request;
    const offset=after===undefined?0:rows.findIndex(r=>cursor(r)===after)+1;
    if(after!==undefined&&!offset)throw invalid('args','cursor');
    const items=rows.slice(offset,offset+limit);
    return {items,next:rows.length>offset+limit?cursor(items.at(-1)):undefined};
  };
  function rows(table){
    if(table==='request-conversations'){
      const values=order(api.list('conversations').map(r=>({...r})));
      record('destinations',{},values);return values;
    }
    if(table==='request-addressees'){
      const values=order(api.list(table).map(({request,person})=>({request,person})));
      record('members',{},values);return values;
    }
    assert.equal(table,'requests');
    const values=order(api.list(table).map(r=>({request:r.request,workspace:r.workspace,by:r.by,
      origin:r.origin??null,entry:r.entry??null,delivery:r.delivery??null,closedAt:r.closedAt})));
    record('stored',{},values);
    return values.map(r=>({...r,by:JSON.stringify(r.by),origin:r.origin?JSON.stringify(r.origin):null}));
  }
  function ctx(principal){
    return {get:async(ref,params)=>{
      if(ref===Things){
        assert.equal(principal.kind,'server');
        return {raise:args=>turn('raiseAsServer',args,()=>api.raise(args))};
      }
      if(ref===RequestInbox){
        assert.equal(principal.kind,'person');
        const person=principal.person;
        return {
          revision:{value:'synthetic',watch:async()=>({stop:async()=>{}})},
          page:args=>turn('page',{person,args},async()=>{
            const page=await requests.page(db,person,args);
            return {...page,rows:await Promise.all(page.rows.map(row=>project(row,async()=>false)))};
          }),
        };
      }
      if(ref===Request){
        assert.equal(principal.kind,'person');
        const {person}=principal,{request}=params;
        const call=method=>args=>turn(method,{person,request,args},async()=>{
          if(method==='read')return project(await requests.read(db,request,person),async()=>false);
          if(method==='answer')return (await requests.answer(db,request,person,args.answer)).outcome;
          return requests.decline(db,request,person,args.why);
        });
        return {read:call('read'),answer:call('answer'),decline:call('decline')};
      }
      assert.ok(ref===SessionRequests||ref===SessionRequestWrites);
      const {session}=params;
      if(!admit(params,principal)){
        record('hold',{principal,session,write:ref===SessionRequestWrites},'forbidden/notGiven',true);
        throw noAccess();
      }
      const invoke=method=>args=>turn(method,{session,args},async()=>{
        if(method==='raiseWorker'){
          if(!allowed(api.roles,session,args))throw noAccess();
          return api.raiseSession(session,args);
        }
        if(method==='withdrawWorker')return requests.withdrawSession(db,session,args.request);
        if(method==='readWorker')return requests.readSession(db,session,args.request);
        return requests.pageSession(db,session,args);
      },method==='raiseWorker'||method==='withdrawWorker');
      return ref===SessionRequests?{read:invoke('readWorker'),page:invoke('pageWorker')}:
        {raise:invoke('raiseWorker'),withdraw:invoke('withdrawWorker')};
    }};
  }
  const memoryLinkPair=()=>{const link={};return [link,link];};
  function createHost(){
    let link;
    return {connect:l=>{link=l;},load:async()=>{},close:async()=>{},root:fn=>fn(ctx(link.principal))};
  }
  const host={accept:(link,{principal})=>{link.principal=principal;},
    root:(fn,_,options)=>fn(ctx(options?.principal??{kind:'server'}))};
  async function reload(name,_,facet){
    if(name==='test.session-deliveries')return fixture.bridge(facet);
    assert.equal(name,'test.request-session');
    for(const key of api.forms.keys())if(key.startsWith(name+'.'))api.forms.delete(key);
    await facet({},api.forms);record('reviews',{active:api.forms.size>1});
  }
  async function setup(_,facets){
    for(const {name,facet} of facets)await reload(name,context,facet);
    return {path:'memory',host,close:async()=>{},reload,rows,runs:()=>check().length};
  }
  class DatabaseSync{
    prepare(){return {all:()=>check().map(job=>({content:JSON.stringify(job)}))};}
    [Symbol.dispose](){}
  }
  compile(part(raw,'const requestSessionPlugin'),{
    ...schemas,assert,context,ids,plugin:name=>({name,...plugin(name)}),defineFacet:id,sessionOf:id,epochNow:()=>clock(),epochPlus:(a,b)=>a+b,
    serveRequestTypes:(map,types)=>types.forEach(value=>map.set(value.name,{value})),raiseAsServer,Question,RequestStore,
    SessionRequests,SessionRequestWrites,Request,RequestInbox,Things,SessionDeliveries,DatabaseSync,world:setup,thingsStore:async()=>store,
    TestArea:{name:'test.area'},TestSession:{name:'test.session'},memoryLinkPair,createHost,eventually,refused,isChordError,
    withAbortSignal:()=>context,awaitWithContext:async p=>Promise.race([p,new Promise((_,reject)=>{
      const timeout=setTimeout(()=>reject(Error('missing delivery check')),2000);timeout.unref();
    })]),within:id,until:async()=>assert.fail('unexpected stale page'),
    test:(title,...rest)=>callbacks.push({title,action:rest.at(-1)}),
  },'null');
  assert.equal(callbacks.length,16);
  const {title,action}=callbacks[index];
  const line=raw.split('\n').findIndex(text=>text.includes(title)||title.startsWith('a Question bridge')&&text.includes('a Question bridge that $'))+1;
  assert.ok(line);
  try{
    await action({after:fn=>after.push(fn),mock:{method:(object,key,fn)=>{
      if(object!==Date)return mock.method(object,key,fn);
      assert.equal(key,'now');clock=fn;
    }}});
    await tail;await tick();check();
    for(const fn of after)await fn();
  }catch(e){console.error('line',line,title);throw e;}
  finally{mock.restoreAll();}
  cases.push({line,title,minted:f.minted,steps:f.steps});
}
for(let i=0;i<16;i++)await run(i);
const target=new URL('../hashish/testing/testdata/session_requests.json',import.meta.url);
const data=JSON.stringify({revision,start,cases},null,2)+'\n';
if(mode==='--write')writeFileSync(target,data);
else assert.equal(readFileSync(target,'utf8'),data);
const steps=cases.flatMap(c=>c.steps);
console.log('Session requests',revision,cases.length,'callbacks',steps.length,'steps',steps.filter(s=>s.refused).length,'refusals');
