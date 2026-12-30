// Run original Pi callbacks against its signed-reader projections. The
// host is synchronous and in memory. Native replay measures cache traffic
// and checks the signed identity on every read against committed Chord.
import assert from 'node:assert/strict';
import {mock} from 'node:test';
import {readFileSync,writeFileSync} from 'node:fs';
import {source,compile,part,mode,revision,tables} from './vroom-people-conformance.mjs';
import {api as pi} from './vroom-workspace-rules.mjs';
import {inviteWorld} from './vroom-invite-links-conformance.mjs';
import {fixtures} from './vroom-creation-rules.mjs';
import {start} from './vroom-workspace-archive-adapter.mjs';
import {api,original,path,Kit,ThingsStore,ids,identity,listWorld} from './vroom-list-world.mjs';

const probeSource=source('test/things/world-probe.ts');
const ShareList={},PartyInherited={},PrivatePreview={},GroupAccess={},Locate={};
const InviteLink={},PersonRoles={},InviteAgents={};
const notAsked={thing:'',under:'',group:'',person:''};
const lines=[472,503,548,586,621,652,688,879,896,922,935,957,978,1077,1118,1176,1196,1217,1243,1269,1304,
  1468,1638,1803,1821,1842,1859,1934,2029,2069,521,1002,1033,1667,1694,1920,1954,2011,2089,2124,2150,708,732,1372,1420,1492].sort((a,b)=>a-b);
const cases=[],sourceLines=original.split('\n');
function callback(line){
  assert.ok(sourceLines[line-1].startsWith('\tit("'));
  const end=sourceLines.indexOf('\t});',line);
  assert.ok(end>line);
  return sourceLines.slice(line-1,end+1).join('\n');
}
const callbacks=[
  part(original,'const BY:',"describe(\"a workspace's things\""),
  part(original,'\tconst people = async','\tit("lists every party'),
  part(original,'\tconst listed = async','\tit("lists every owner'),
  part(original,'\tasync function locating(','\n\t// A Locate value'),
  part(original,'\tconst shareRowOf = async','\tit("marks a thing'),
  part(original,'function holdingRows<R>(', '\n// Page audit round 2'),
  ...lines.map(callback),
].join('\n');
const byKey=(a,b)=>a.partyKey<b.partyKey?-1:a.partyKey>b.partyKey?1:0;

// Four cache probes deliberately bypass store validation in Pi. Retain
// those exact workspace, role and person rows as isolated projection inputs.
// They never go through a credential, file, import or network endpoint.
function makeProbe(world){
  const {c,tx,rows,listRead,record,asks}=world;
  const owner=rows('persons')[0];
  tx.delete('persons',owner);
  tx.delete('roles',{at:'pi',partyKey:'person/'+owner.person});
  const originalWho=asks.who,ownAnswer=asks.ownAnswer,present=asks.presentAt;
  asks.who=p=>p.kind==='server'?{server:true}:originalWho(p);
  asks.ownAnswer=(at,own,p)=>p.server?{ticks:['share']}:ownAnswer(at,own,p);
  asks.presentAt=(at,p)=>p.server||present(at,p);
  const probeIds={...ids,epochMs:identity,view:identity};
  const put=compile(part(probeSource,'\tconst by = { kind: "plugin", plugin: ids.plugin("test.maker") }',
    '\t\televation: (tx: Tx,')+'\n};',
    {ids:probeIds,TestArea:fixtures.TestArea,tables,NO_PARENT:'',NO_FACTS:{},caches:c,
     foldName:api.foldName,sourceKey:identity,partyKey:pi.partyKey,pathOf:text=>text.split('/').filter(Boolean)},'put');
  const docs=()=>{
    const result={};
    for(const row of rows('workspaces'))result['workspace/'+row.workspace]=row;
    for(const row of rows('persons'))result['person/'+row.person]={...row,owner:row.owner===1};
    for(const row of rows('roles'))result['role/'+row.at+'/'+row.partyKey]=row;
    return result;
  };
  let id=0,asked=0;
  const live=new Map();
  const engine=fresh=>({c,listReads:()=>listRead,close(){},attachList:async(source,sink)=>{
    const n=++id;
    const render=()=>api.shareList(listRead,source.workspace,source.asker,'');
    let built=render(),value=built.rows;
    if(!fresh)asked++;
    const tell=patch=>{
      const data=[...value].sort(byKey);
      record('probeList',{id:n,source,docs:docs(),patch},data);
    };
    tell(false);
    live.set(n,changed=>{
      const patch=changed.every(k=>k.startsWith('person/'));
      if(patch){
        for(const key of changed){
          const next=built.rowOf(key);
          value=value.filter(r=>r.partyKey!==key);
          if(next)value.push(next);
        }
      }else{
        built=render();value=built.rows;if(!fresh)asked++;
      }
      tell(patch);
      sink.advance({kind:'value',value});
    });
    return {value,detach:()=>live.delete(n)};
  }});
  return {world:engine(false),fresh:()=>engine(true),count:()=>asked,put,
    write:async fn=>{
      const prior=docs();
      const mapped={};
      for(const op of ['put','delete','update'])mapped[op]=(table,...args)=>tx[op](typeof table==='string'?table:'workspaces',...args);
      await fn(mapped);
      const after=docs();
      const changed=[...new Set([...Object.keys(prior),...Object.keys(after)])]
        .filter(key=>JSON.stringify(prior[key])!==JSON.stringify(after[key]));
      for(const update of live.values())update(changed);
    },
    tables:{...tables,workspaces:{get:q=>tx.get('workspaces',q)}},docs};
}

async function run(index){
  const {f,tx,store,rows,record,c,listRead,asks,at,who,roleAt}=await listWorld();
  const line=lines[index];
  let raw;
  const probe=async()=>raw=makeProbe({c,tx,rows,listRead,record,asks});
  const shareRow=(r,here,key,on)=>{
    const row=api.shareRow(r,here,key,on);
    record('probeRow',{workspace:here.workspace,key,docs:raw.docs()},row);
    return row;
  };
  await inviteWorld(f,start);
  // Keep the descendant line until the sweep in the removal probe.
  store.removeWorkspace=async args=>{tx.delete('workspaces',args);record('removeWorkspace',args);};
  const elevations=new api.ElevationWrites(tables);
  store.makeWorkspaceGroup=({workspace,name})=>store.makeGroup({name,managedBy:{kind:'workspace',workspace}});
  store.elevate=async args=>{
    const {workspace,party,until,by}=args;
    pi.roleRowRefusal(c,{kind:'workspace',workspace},party);
    await elevations.put(tx,{at:workspace,party,until,by,request:''});
    record('elevate',args);
  };
  store.setPrivate=async args=>{
    assert.equal(args.private,true);
    tx.update('workspaces',args,{private:true});record('setPrivate',args);
  };
  store.renameWorkspace=async args=>{
    tx.update('workspaces',args,{name:args.name});record('renameWorkspace',args);
  };
  store.setArchived=async args=>{
    const path=at(args.workspace).pathText;
    for(const row of rows('workspaces'))if(row.pathText.startsWith(path))
      tx.update('workspaces',row,{archivedAt:args.archived?start:0});
    for(const table of ['roles','elevations'])for(const row of rows(table)){
      const live=c.workspaces.get({workspace:row.at})&&(row.party.kind!=='agent'||c.workspaces.get({workspace:row.party.session}));
      tx.put(table,{...row,archivedAt:live?0:start});
    }
    record('setArchived',args,{archived:args.archived});
  };
  let next=0,full=0,patch=0,groups=0;
  const held=new Map();
  function listen(source,sink){
    const id=++next;
    function read(){
      const {row,through,placement}=api.locatedOf(listRead,source).value;
      assert.equal(placement,'people');
      record('locatePerson',source,{row,through});
      return {kind:'ready',placement,row,through};
    }
    held.set(id,{read,sink});
    return {value:read(),detach:()=>held.delete(id)};
  }
  const detailReaders={links:api.inviteLinks,linkPeople:api.linkPeople,personRoles:api.personRoles,agents:api.inviteAgents};
  function details(source,sink){
    const {list,workspace='pi',asker}=source;
    function read(){
      if(list==='personRoles'?!who(asker).owner:roleAt(who(asker),workspace).role!=='admin'){
        record('shareDetails',source,'denied',true);throw Error('nothing given here');
      }
      const answer=detailReaders[list](listRead,source).rows;
      const key=({person,invite,at,thing})=>person??invite??at??thing;
      const ordered=answer.slice().sort((a,b)=>key(a)<key(b)?-1:key(a)>key(b)?1:0);
      record('shareDetails',source,ordered);
      return ordered;
    }
    const id=++next,value=read();
    held.set(id,{read,sink});
    return {value,detach:()=>held.delete(id)};
  }
  const engine={c,attachList:async(source,sink)=>{
    if(source.list==='things'){
      record('keepItems',source);
      return {detach:()=>record('dropItems',{})};
    }
    if(source.list!=='share')return details(source,sink);
    const close=[];
    const result=open(ShareList,source,source.asker,close);
    held.get(next).sink=sink;
    return {value:result.list.value.rows,detach:close[0]};
  },rules:asks,listReads:()=>listRead,attachValue:async(source,sink)=>listen(source,sink)};
  const observer=value=>({value,watch:async()=>({start(){}})});
  function listing(h,route,reads){
    const answer={value:h.inherited?h.view.value:null,rows:[],page:[],route,reads};
    if(!h.inherited){
      const rows=h.view.value.rows;
      answer.rows=rows.slice().sort(byKey);
      answer.page=rows.slice().sort(pageOrder).map(r=>r.partyKey);
    }
    return answer;
  }
  function open(type,params,caller,close){
    if([InviteLink,PersonRoles,InviteAgents].includes(type)){
      const list=type===InviteLink?'linkPeople':type===PersonRoles?'personRoles':'agents';
      const view=observer(undefined);
      const watch=details({...params,list,asker:caller},{advance:({value})=>{view.value={rows:value};}});
      view.value={rows:watch.value};
      close.push(watch.detach);
      return {people:view,roles:view,agents:view};
    }
    if(type===Locate){
      const view=observer(undefined);
      const held=listen({...params,asker:caller},{advance:c=>{view.value=c.value;}});
      view.value=held.value;
      close.push(held.detach);
      return {located:view};
    }
    assert.ok([ShareList,PrivatePreview,PartyInherited].includes(type));
    const id=++next,{workspace,thing='',party=''}=params;
    const inherited=type===PartyInherited,leaving=type===PrivatePreview;
    const args={id,workspace,thing,caller,party,leaving};
    const here=api.hereOf(listRead,workspace,caller);
    if(!here||((leaving||inherited)&&!here.own.ticks.includes('share'))){
      record('watchShare',args,'denied',true);throw Error('denied: nothing given here');
    }
    const source={workspace,thing,asker:caller,party};
    const make=()=>inherited?api.partyInherited(listRead,source):leaving?api.privateLeaving(listRead,source):
      api.shareList(listRead,workspace,caller,thing);
    const built=make(),view=observer(inherited?built.value:{rows:built.rows});
    const h={make,built,view,inherited,leaving};
    held.set(id,h);
    full++;
    record('watchShare',args,listing(h,'full',-1));
    close.push(()=>{held.delete(id);record('release',{id});});
    return {list:view,leaving:view,inherited:view};
  }
  // A watcher sees the commit, including a setter change whose rendered
  // label is still "removed". Ask the reference rowOf only for identities
  // and setters named in the currently held rows on a rename.
  for(const method of ['make','setRole','unsetRole','addToGroup','setOwner','setArchived',
      'renamePerson','renameGroup','createPerson','revokeInvite','redeemInvite','removeFromGroup','removeWorkspace','renameWorkspace']){
    const write=store[method];
    store[method]=async args=>{
      const value=await write(args);
      for(const [id,h] of held){
        if(h.read){h.sink.advance({kind:'value',value:h.read()});continue;}
        let route='full',reads=-1;
        if(method==='make'||method==='createPerson'){
          route='cached';reads=0;
        }else if(method.startsWith('rename')&&!h.inherited&&!h.leaving){
          const key=args.person?'person/'+args.person:args.workspace?'agent/'+args.workspace:'group/'+args.group;
          const current=h.view.value.rows;
          const keys=current.map(r=>r.partyKey).filter(k=>k===key||h.built.namedOf(k).includes(key));
          reads=keys.length;
          route=reads?'patch':'cached';
          if(reads)patch++;
          h.view.value={rows:current.map(r=>keys.includes(r.partyKey)?h.built.rowOf(r.partyKey):r).filter(Boolean)};
        }else{
          full++;h.built=h.make();h.view.value=h.inherited?h.built.value:{rows:h.built.rows};
        }
        record('readShare',{id},listing(h,route,reads));
        if(route!=='cached')h.sink?.advance({kind:'value',value:h.view.value.rows});
      }
      return value;
    };
  }
  const host={
    get:async(type,params)=>{
      if(type===ThingsStore)return store;
      assert.equal(type,GroupAccess);
      const {group,callerKey:caller}=params;
      groups++;
      const result=asks.groupAccess(group,who(caller),{kind:'none'});
      record('groupView',{group,caller},result);
      return {access:observer(result),release:()=>record('dropGroup',{})};
    },
    root:async(fn,_,{principal})=>{
      const close=[];
      try{return await fn({get:async(type,params)=>open(type,params,pi.actorOfPrincipal(principal),close)});}
      finally{for(const release of close)release();}
    }};
  const w={host,rows:table=>{
    const values=rows(table==='group-members'?'groupMembers':table);
    const result=table==='persons'?values.map(v=>v.person):values.map(v=>[v.group,v.person]);
    record('afterRevoke',{table},result);
    return values;
  },count:key=>({'world-lists':full,'world-patches':patch,'world-group-asks':groups})[key],
    close:async()=>assert.equal(held.size,0)};
  const shareList=(r,workspace,caller,thing)=>{
    const built=api.shareList(r,workspace,caller,thing);
    const close=[];
    open(ShareList,{workspace,thing},caller,close);
    record('absent',{id:next,keys:Array.from({length:20},(_,i)=>'person/absent-'+i)});
    close[0]();
    return built;
  };
  let setup,finish;
  const tests=[];
  const pageOrder=compile(callbacks,{...fixtures,Kit,ThingsStore,InviteLink,PersonRoles,InviteAgents,holdSweeps:()=>{},ShareList,PartyInherited,PrivatePreview,GroupAccess,Locate,
    NO_PARENT:'',NO_KIND:'',NO_TIME:0,NOT_ASKED:notAsked,callerKeyOf:identity,sessionOf:identity,shareList,
    probe,hereOf:api.hereOf,shareRow,context:{},ids:{...ids,session:identity},within:identity,thingsPlugin:{id:identity},compareNames:api.compareNames,
    sourceKey:identity,partyKey:pi.partyKey,assert,it:(title,fn)=>tests.push({title,fn}),
    beforeEach:fn=>setup=fn,afterEach:fn=>finish=fn,
    until:async(obs,check)=>{assert.ok(check(obs.value));return obs.value;},
    worldWithEngine:async()=>({w,engine})},'pageOrder');
  assert.equal(tests.length,lines.length);
  const {title,fn}=tests[index];
  assert.ok(sourceLines[line-1].includes(JSON.stringify(title)));
  try{await setup();await fn({mock});}
  catch(e){console.error('Callback',line,title);throw e;}
  finally{mock.restoreAll();await finish();}
  cases.push({file:path,line,title,minted:f.minted,steps:f.steps});
}
for(let i=0;i<lines.length;i++)await run(i);
const out=new URL('../hashish/testing/testdata/sharing.json',import.meta.url);
const expected=JSON.stringify({revision,cases},null,2)+'\n';
assert.ok(!expected.includes('sample-'));
if(mode==='--write')writeFileSync(out,expected);
else assert.equal(readFileSync(out,'utf8'),expected,'Sharing trace changed');
const steps=cases.flatMap(c=>c.steps);
console.log('Sharing',cases.length,'callbacks',steps.length,'steps',steps.filter(s=>s.refused).length,'refusals');
