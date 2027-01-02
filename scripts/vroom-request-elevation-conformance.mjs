// Run each original elevation callback in a fresh synthetic workspace.
// Pi owns request decisions, grant writes, projections and end selection.
// The fixture supplies the transport, commit clock and lifecycle boundaries.
import assert from 'node:assert/strict';
import {readFileSync,writeFileSync} from 'node:fs';
import {mock} from 'node:test';
import {compile,part,source,mode,revision,world} from './vroom-people-conformance.mjs';
import {file,invalid,forbidden,api as pi} from './vroom-workspace-rules.mjs';
import {reference,AskRole,AskElevation} from './vroom-request-adapter.mjs';
import {admit,allowed,project,SessionDeliveries} from './vroom-session-delivery-adapter.mjs';
import {elevationTables} from './vroom-elevation-end-adapter.mjs';

const raw=source('test/things/request-elevation.test.ts');
const start=1735689600000,cases=[];
const SessionRequests={},SessionRequestWrites={},Request={},RequestInbox={},People={},Things={},ThingsStore={};
const context={},id=x=>x,ids=new Proxy({},{get:()=>id});
const raiseAsServer=compile(part(file('request-server'),'export function raiseAsServer'),{},'raiseAsServer');
const noAccess=()=>forbidden('not given');
const refusalKey=e=>e.details?.message?.key;
const isChordError=(e,code)=>e.code===code;
const byId=(a,b)=>JSON.stringify(a).localeCompare(JSON.stringify(b));

// Feed the pin's actual invalidation observer a commit diff. In particular
// changing only an elevation's deadline must leave the access revision alone.
let watch,changed;
compile(
  part(file('store'),'// After the World has applied the commit','// Set by `open`'),
  {caches:new Proxy({},{get:(_,k)=>k}),uuidv7:()=>0,self:{subscribeCommit(fn){watch=fn;}},
    requestAccess:{set(){changed=true;}}},'undefined');
const observeAccess=commit=>{changed=false;watch(commit);return changed;};

async function run(index){
  const f=await world(),{record,tx,store,rows}=f;
  let now=start,clock=()=>now,tail=Promise.resolve(),stopped=false,access=0,prior;
  const ledger=elevationTables(f,()=>clock());
  const api=reference(f,()=>clock(),undefined,{start:()=>{}},ledger.grants);
  const {requests,tx:db}=api;
  const placeRow=workspace=>tx.get('workspaces',{workspace});
  const tick=()=>{if(now!==clock()){now=clock();record('clock',{now});}};
  function turn(method,args,fn){
    const next=tail.then(async()=>{
      tick();
      const before=api.checkpoint(),grants=[...rows('elevations')],spaces=[...rows('workspaces')];
      ledger.checks.length=0;
      try{
        const result=await fn();
        for(const check of ledger.checks)check.structure(api.roles);
        const changes=(list,table,key)=>{
          const before=new Map(list.map(r=>[key(r),r]));
          const after=new Map(rows(table).map(r=>[key(r),r]));
          return [...new Set([...before.keys(),...after.keys()])]
            .filter(k=>before.get(k)!==after.get(k))
            .map(k=>({before:before.get(k),after:after.get(k)}));
        };
        const delta={elevations:changes(grants,'elevations',r=>JSON.stringify([r.at,r.partyKey])),
          workspaces:changes(spaces,'workspaces',r=>r.workspace)};
        if(observeAccess({changes:table=>delta[table]??[]}))access++;
        return record(method,args,result);
      }catch(e){
        if(!['invalid','forbidden'].includes(e.code))throw e;
        api.restore(before);
        for(const [k,list] of [['elevations',grants],['workspaces',spaces]]){
          for(const r of rows(k))tx.delete(k,r);
          for(const r of list)tx.put(k,r);
        }
        const key=refusalKey(e);
        const meta=clock()===now?args:{...args,commitAt:clock()};
        record(method,meta,e.code+'/'+(key??''),true);
        throw e;
      }
    });
    tail=next.catch(()=>{});
    return next;
  }
  store.pi='pi';
  tx.put('workspaces',{workspace:'pi',name:'Root',kind:'pi.things.pi',parent:'',path:['pi'],pathText:'pi/',private:false,archivedAt:0});
  store.makeWorkspace=async args=>{
    tick();
    const workspace=f.mint(),parent=placeRow(args.workspace);
    tx.put('workspaces',{workspace,kind:args.kind,name:args.name,parent:args.workspace,
      path:[...parent.path,workspace],pathText:parent.pathText+workspace+'/',private:false,archivedAt:0});
    if(args.kind==='test.session')await f.roleOps.systemRow(tx,{kind:'own-agents',session:workspace});
    return record('makeWorkspace',args,workspace);
  };
  const set=store.setRole;
  store.setRole=async args=>{
    tick();
    await set(args);
    if(args.party.kind==='agent'&&args.workspace!==args.party.session)
      tx.update('workspaces',{workspace:args.party.session},{private:true});
  };
  store.workspace=async workspace=>record('workspacePrivacy',{workspace},{private:placeRow(workspace)?.private});
  store.rolesOf=async party=>record('roles',{party},rows('roles').filter(r=>r.partyKey===pi.partyKey(party)).map(({at,role})=>({at,role})).sort(byId));
  store.moveWorkspace=args=>turn('moveWorkspace',args,async()=>{
    const parent=placeRow(args.to),workspace=args.workspace;
    tx.update('workspaces',{workspace},{parent:args.to,path:[...parent.path,workspace],pathText:parent.pathText+workspace+'/'});
  });
  const grantsOf=match=>rows('elevations').filter(match).map(({at,party,by,until,request})=>({at,party,by,until,request})).sort(byId);
  store.elevationsOf=async party=>record('grants',{party},grantsOf(r=>r.partyKey===pi.partyKey(party)));
  store.elevationsAt=async workspace=>record('grants',{workspace},grantsOf(r=>r.at===workspace));
  store.elevate=args=>turn('elevate',args,async()=>{
    const {workspace:at,party,by,until}=args;
    await ledger.ops.put(ledger.db,{at,party,by,until,request:''});
  });
  store.takeBack=args=>turn('takeBack',args,async()=>{await ledger.back(args);});
  Object.defineProperty(store,'requestAccessRevision',{get:()=>{
    record('accessChanged',{},prior===undefined||access!==prior);prior=access;
    return {value:access};
  }});
  store.setArchived=args=>turn('setArchived',args,async()=>{
    if(!args.archived)await ledger.expire();
    const places=rows('workspaces').filter(r=>r.path.includes(args.workspace)).map(r=>r.workspace);
    if(args.archived)await requests.departing(db,new Set(places),[]);
    for(const workspace of places)tx.update('workspaces',{workspace},{archivedAt:args.archived?now:0});
    return {archived:args.archived};
  });
  store.removeWorkspace=args=>turn('removeWorkspace',args,async()=>{
    const places=rows('workspaces').filter(r=>r.path.includes(args.workspace)).map(r=>r.workspace);
    // A root cut reads its grants once. The subsequent sweep reads them
    // again. The upstream crash callbacks hook exactly those reads.
    await ledger.ops.at(ledger.db,args.workspace);
    for(const workspace of places)tx.update('workspaces',{workspace},{archivedAt:now});
    for(const workspace of places){
      await ledger.burn(workspace);
      await requests.clearWorkspace(db,workspace);
      tx.delete('workspaces',{workspace});
    }
    for(const r of rows('elevations'))if(places.includes(r.party.session))tx.delete('elevations',r);
  });
  db.page=async(table,q,n)=>({items:db.rows(table,q).slice(0,n)});
  function observe(table){
    let seen;
    switch(table){
      case 'request-addressees':seen=api.list(table).map(({request,person,respondedAt})=>({request,person,respondedAt:respondedAt??null}));break;
      case 'request-conversations':seen=api.list('conversations');break;
      case 'requests':seen=api.list(table).map(({request})=>({request}));break;
      case 'elevation-approvals':seen=api.list('approvals');break;
      case 'elevation-ends':seen=[...ledger.map.values()].map(({session,at,place,end})=>({session,at,place,why:end.kind}));break;
      case 'elevations':seen=grantsOf(()=>true);break;
      case 'workspaces':seen=rows(table).filter(r=>r.workspace!=='pi').map(({workspace})=>({workspace}));break;
      default:assert.fail(table);
    }
    return record('observe',{table},seen.sort(byId));
  }
  function ctx(principal){
    return {get:async(ref,params)=>{
      if(ref===ThingsStore)return store;
      if(ref===Things)return {
        archivedOf:async({workspaces})=>workspaces.map(w=>({archived:placeRow(w)?.archivedAt!==0})),
        raise:args=>turn('raiseAsServer',args,()=>api.raise(args)),
      };
      if(ref===People)return {owner:async()=>f.allPeople().find(x=>x.owner)};
      if(ref===RequestInbox)return {page:args=>turn('page',{person:principal.person,args},async()=>{
        const page=await requests.page(db,principal.person,args);
        return {...page,rows:await Promise.all(page.rows.map(r=>project(r,async()=>false)))};
      })};
      if(ref===Request){
        const {request}=params,{person}=principal;
        await turn('holdRequest',{principal,request},async()=>{
          if(principal.kind!=='person')throw noAccess();
          await requests.read(db,request,person);
          return true;
        });
        const can=()=>api.allowed(request,person).respond;
        const call=method=>args=>turn(method,{person,request,args},async()=>{
          if(method==='read')return project(await requests.read(db,request,person),async()=>false);
          if(method==='answer')return (await requests.answer(db,request,person,args.answer)).outcome;
          return requests.decline(db,request,person,args.why);
        });
        return {read:call('read'),get answer(){return can()?call('answer'):undefined;},decline:call('decline'),
          state:{kind:'live'},get granted(){
            const yes=can();
            record('respondRight',{request,person},yes);
            return new Set(yes?['view','respond']:['view']);
          }};
      }
      assert.ok(ref===SessionRequests||ref===SessionRequestWrites);
      const {session}=params;
      if(!admit(params,principal)){
        record('hold',{principal,session},'forbidden/notGiven',true);
        throw noAccess();
      }
      if(ref===SessionRequests)return {read:args=>turn('readWorker',{session,args},()=>requests.readSession(db,session,args.request))};
      return {raise:args=>turn('raiseWorker',{session,args},async()=>{
        if(!allowed(api.roles,session,args))throw noAccess();
        return api.raiseSession(session,args);
      })};
    }};
  }

  const server=ctx({kind:'server'});
  const host={get:server.get,root:(fn,_,opts)=>fn(ctx(opts?.principal??{kind:'server'}))};
  async function settle(){
    await tail;
    if(!stopped)await ledger.flush();
  }
  async function eventually(fn,ok=x=>x){
    for(let i=0;i<8;i++){
      await settle();
      const value=await fn();if(ok(value))return value;
      if(i===0&&!stopped){
        const due=rows('elevations').map(r=>r.until).filter(x=>x>now);
        if(due.length){
          now=Math.min(...due);
          record('clock',{now});
          record('expire',{},await ledger.expire());
        }
      }
    }
    throw Error('condition did not settle');
  }
  class DatabaseSync{
    prepare(sql){
      if(sql.startsWith('VACUUM'))return {run:()=>{snapshot=true;}};
      assert.match(sql,/INSERT INTO .*elevation-ends/);
      return {run:(id,session,at,place,end)=>{
        ledger.map.set(id,{id,session,at,place,end:JSON.parse(end)});
        record('storedEnd',{id,session,at,place});
      }};
    }
    close(){}
  }
  let snapshot=false;
  async function open(_,facets,{at}={}){
    if(at){
      assert.ok(stopped);
      if(at.endsWith('.snapshot'))assert.ok(snapshot);
      tick();
      // The adapter models a cut and its cleanup together. Check the
      // same surviving rows on cold start. V uses a real Chord restart.
      record('reopen',{cut:at.endsWith('.snapshot')});
      await ledger.expire();
      stopped=false;
    }
    await ledger.connect(facets);
    return {host,path:'fixture',rows:observe,stop:async()=>{stopped=true;},close:async()=>{},runs:()=>0};
  }
  const callbacks=[],after=[];
  compile(part(raw,'const BY ='),{
    assert,context,ids,world:open,thingsStore:async()=>store,TestArea:{name:'test.area'},TestSession:{name:'test.session'},
    epochNow:()=>clock(),epochPlus:(a,b)=>a+b,NO_TIME:0,AskRole,AskElevation,Request,RequestInbox,
    SessionRequests,SessionRequestWrites,SessionDeliveries,People,Things,ThingsStore,raiseAsServer,sessionOf:id,
    isChordError,refusalKey,defineFacet:id,ElevationWrites:ledger.ElevationWrites,DatabaseSync,eventually,
    withTicks:(held,...ticks)=>ticks.every(tick=>held.granted.has(tick))?held:undefined,
    within:id,until:async(state,fn)=>assert.ok(fn(state)),
    test:(title,action)=>callbacks.push({title,action}),
  },'null');
  assert.equal(callbacks.length,33);
  const {title,action}=callbacks[index];
  const line=raw.split('\n').findIndex(s=>s.includes(title))+1;
  assert.ok(line);
  try{
    await action({after:fn=>after.push(fn),mock:{method:(o,k,fn)=>{
      if(o!==Date)return mock.method(o,k,fn);
      assert.equal(k,'now');clock=fn;
    }}});
    await settle();
    for(const fn of after)await fn();
  }catch(e){
    console.error('callback',index+1,'line',line,title);
    console.error('last steps',f.steps.slice(-3).map(s=>s.method+' '+s.answer?.slice(0,94)));
    throw e;
  }finally{mock.restoreAll();}
  // Revisions can also consume UUIDs. Bind only actual new entity IDs.
  const minted=[f.minted[0]];
  for(const s of f.steps){
    if(!s.refused&&['createPerson','makeWorkspace','raiseWorker'].includes(s.method)){
      const result=JSON.parse(s.answer),value=result.request??result;
      if(!minted.includes(value))minted.push(value);
    }
    s.minted=minted.length;
  }
  cases.push({line,title,minted,steps:f.steps});
}
for(let i=0;i<33;i++)await run(i);
const target=new URL('../hashish/testing/testdata/request_elevation.json',import.meta.url);
const data=JSON.stringify({revision,start,cases},null,2)+'\n';
if(mode==='--write')writeFileSync(target,data);
else assert.equal(readFileSync(target,'utf8'),data);
const steps=cases.flatMap(c=>c.steps);
console.log('Elevation requests',revision,cases.length,'callbacks',steps.length,'steps',steps.filter(s=>s.refused).length,'refusals');
