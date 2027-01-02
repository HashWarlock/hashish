// Run both elevation test suites with Pi's grant, role,
// privacy, inheritance, Share, move and expiry logic. The adapter supplies
// tables, transactions, time, workspace lifecycle and synchronous reads.
// Compare row values and list selection here. Native tests count actual
// refreshes and role walks. Wire delivery is outside these fixtures.
import assert from 'node:assert/strict';
import {mock} from 'node:test';
import {DatabaseSync} from 'node:sqlite';
import {readFileSync,writeFileSync} from 'node:fs';
import {source,part,compile,world,revision,mode,tables} from './vroom-people-conformance.mjs';

const file=name=>source('src/things/'+name+'.ts');
const access=file('access-rules'),rowCode=file('list-rows'),lists=file('world'),tree=file('tree'),roles=file('role-rows'),contract=file('contract'),rungs=file('rungs');
const stub=(s,marker)=>part(s,marker,'\n}\n')+'\n}';
const method=(s,marker)=>part(s,'\t'+marker,'\n\t}')+'\n\t}';
const cols=new Proxy({},{get:(_,key)=>key});
const query=()=>({where:f=>{
  const filter=f(cols);
  filter.orderBy=key=>Object.assign(filter,{order:key(cols)});
  return filter;
}});
const invalid=(_,message)=>Object.assign(Error(message),{code:'invalid'});
const forbidden=message=>Object.assign(Error(message),{code:'forbidden'});
const identity=x=>x;
const start=1700000000000;
let now;
function hereAs({rules},workspace,who){
  if(!rules.presentAt(workspace,who))return;
  return {who,workspace,depths:new Map(rules.walkOf(workspace).map((line,i)=>[line.at,i]))};
}
const api=compile([
  part(contract,'export const AGENT_KEY_PREFIX','/** The beginning of a thing'),
  part(contract,'export function managedByKey','/** The manager whose key'),
  part(rungs,'export const RUNGS =',';')+';',part(rungs,'export function higherRole'),
  part(file('role-at'),'export const NO_ROLE'),
  stub(roles,'export async function closeOutside('),stub(roles,'function staysPrivate('),
  ...['usableAt','outsideSubtree','roleRowRefusal','openRefusal'].map(fn=>stub(roles,'export function '+fn+'(')),
  stub(file('checks'),'export function shareCheck('),stub(file('tables'),'export function pathOf('),
  stub(tree,'export function liveRefusal('),stub(tree,'export function usesCount('),
  part(file('elevations'),'export class ElevationWrites'),part(file('session-elevations'),'const NOTHING:'),
  stub(file('move-report'),'export function moveLosses('),
  part(file('labels'),'export function labelOf('),stub(rowCode,'function fromOf('),stub(rowCode,'export function shareList('),
  part(rowCode,'const NO_EXTRAS:', 'export function opensHere('),
  'function locate(r,source){const pathOf=(r,at)=>r.rules.walkOf(at).reverse().map(step=>({workspace:step.at}));',
  stub(file('located'),'export function locatedOf('),'return locatedOf(r,source)}',
  'class Access {#w;constructor(c){this.c=c;this.#w={isOwner:id=>c.persons.get({person:id})?.owner===1}}',
  method(file('world-views'),'ownAccess('),'}',
  stub(access,'export function partyKeysOf('),
  'class Pick {#lineKey={};constructor(reads){this.reads=reads}',
  ...['#line(workspace:','*#linesOf(','elevated(at: ThingOrWorkspaceId, key: PartyKey): boolean {',
    'offering(who: Who, read?: () => void): Offering {'].map(fn=>method(access,fn)),'}',
  'class WatchIndex {#docks=new Map();#dockOf=new Map();#listsOf=new Map();',
  'constructor(c){this.c=c} hold(list,key,session){addTo(this.#docks,session,list);this.#dockOf.set(list,session);addTo(this.#listsOf,key,list)}',
  'asked(pending){const asked=new Set();this.#askDocks(pending,asked);return asked.size}',
  method(lists,'#askDocks('),method(lists,'#readersIn<V>('),'}',
  'class Tree {#t;#c;constructor(t,c){this.#t=t;this.#c=c;}',
  ...['async moving(','moveWorkspace(','async #outsideUses(','async #placeOf('].map(m=>method(tree,m)),'}',
].join('\n'),{
  addTo:(map,k,v)=>{if(!map.has(k))map.set(k,new Set());map.get(k).add(v);},NO_READERS:new Set(),
  query,NO_PARENT:'',NO_TIME:0,NOT_ARCHIVED:0,THINGS_PLUGIN:'pi.things',
  sessionOf:identity,asThing:identity,asWorkspace:identity,epochNow:()=>now,
  Elevations:'elevations',Roles:'roles',Invites:'invites',NO_USES:{roles:0,invites:0},
  gt:(k,v)=>r=>r[k]>v,lte:(k,v)=>r=>r[k]<=v,eq:(k,v)=>r=>r[k]===v,
  and:(...fs)=>r=>fs.every(f=>f(r)),prefix:(k,v)=>r=>r[k].startsWith(v),
  replacePrefix:(k,from,into)=>r=>into+r[k].slice(from.length),
  invalid,forbidden,messages:{message:x=>x},
  mustBeLive:(c,id)=>{if(!c.workspaces.get({workspace:id}))throw invalid(null,'workspace unavailable');},
  holds:(rules,where,tick,caller)=>{assert.equal(tick,'share');return rules.roleAt(rules.who(caller),where).role==='admin';},
  hereOf:(r,where,caller)=>hereAs(r,where,r.rules.who(caller)),hereAs,admin:'admin',

},'{ElevationWrites,Pick,Access,locate,shareList,WatchIndex,Tree,roleAt,pathOf,managedByKey,partyKey,closeOutside,roleRowRefusal,openRefusal,liveRefusal,elevationRefusal,shareCheck,sessionElevations,moveLosses}');

const fixtures=source('test/things/elevations.test.ts'), dock=source('test/things/session-elevations.test.ts');
const tests={world:part(fixtures,'function counting()', 'describe("an elevation through the store"'),store:part(fixtures,'describe("an elevation through the store"'),
  dock:part(dock,'let w: World;')};
const cases=[];
const agentsOf=session=>({kind:'agent',session});
const byKey=(a,b)=>a.at<b.at?-1:a.at>b.at?1:0;
async function run(suite,index) {
  now=start;
  class Clock {static now(){return now;}}
  const f=await world(), {tx,store,rows,record}=f;
  const put=tx.put;
  tx.put=(table,row)=>put(table,table==='elevations'?{archivedAt:0,...row}:row);
  tx.deleteWhere=(table,p)=>{for(const row of rows(table).filter(p(cols)))tx.delete(table,row);};
  tx.updateWhere=(table,p,values)=>{
    for(const row of rows(table).filter(p(cols))) {
      const change=Object.fromEntries(Object.entries(values(cols)).map(([k,v])=>[k,v(row)]));
      tx.update(table,row,change);
    }
  };
  tx.page=(table,q,n)=>({items:tx.rows(table,q).sort((a,b)=>a[q.order]-b[q.order]).slice(0,n)});
  tx.put('workspaces',{workspace:'pi',name:'Pi',parent:'',pathText:'pi/',archivedAt:0,private:false});
  const ops=new api.ElevationWrites(tables);
  let cleanup;
  const live=r=>r&&r.archivedAt===0;
  const c={};
  for(const table of ['workspaces','elevations','roles','persons','groups','places']){
    const visible=row=>row&&!row.archivedAt;
    c[table]={get:key=>{const row=tx.get(table,key);if(visible(row))return row;},
      index:name=>({get:k=>new Set(rows(table).filter(row=>visible(row)&&k===(name==='here'?row.at:
        name==='byParty'?row.partyKey:api.managedByKey(row.managedBy))))})};
  }
  c.groupMembers={index:()=>({get:key=>rows('groupMembers').filter(r=>r.group===key)})};
  const moving=new api.Tree(tables,c);
  // Pi's #askDocks and #readersIn select the lists for the two cost tests.
  // The adapter supplies the affected parties for their four writes.
  const watches=new api.WatchIndex(c);
  let count=0;
  function changed({party,person,renewed}){
    count+=watches.asked({parties:party?[api.partyKey(party)]:[],persons:person?[person]:[],
      elevatedSessions:renewed?[renewed]:[],docksAll:false});
  }
  for(const method of ['setRole','addToGroup']){
    const original=store[method];
    store[method]=async args=>{const result=await original(args);changed(args);return result;};
  }
  store.make=async args=>record('make',args,f.mint());
  store.setSwitch=async args=>{record('setSwitch',args);changed({});};
  const partiesOfKey=own=>({own,groups:rows('groupMembers').filter(m=>'person/'+m.person===own).map(m=>'group/'+m.group)});
  const grants={row:(at,partyKey)=>c.roles.get({at,partyKey}),elevated:(at,partyKey)=>!!c.elevations.get({at,partyKey})};
  const rules={partiesOfKey,who:party=>partiesOfKey(api.partyKey(party)),elevatedStep:grants.elevated,
    walkOf:workspace=>api.pathOf(c.workspaces.get({workspace}).pathText).reverse()
      .map(at=>({at,private:c.workspaces.get({workspace:at}).private})),
    roleAt:(parties,at)=>api.pathOf(c.workspaces.get({workspace:at}).pathText)
      .every(workspace=>c.workspaces.get({workspace}))?api.roleAt(parties,rules.walkOf(at),grants):{role:'none'},
    presentAt:(at,who)=>rules.roleAt(who,at).role!=='none',accessOf:()=>({things:new Map()})};
  rules.who=party=>{const p=partiesOfKey(api.partyKey(party));return {...p,entries:{groups:p.groups}};};
  rules.shareRole=rules.roleAt;
  rules.grantedRole=(parties,at)=>api.roleAt(parties,rules.walkOf(at),{...grants,elevated:()=>false});
  // The sole memberThrough case has a shared meeting at this live place.
  rules.groupAccess=(_,__,met)=>{assert.equal(met.kind,'met');return 'view';};
  const read={c,rules,kinds:()=>({}),pi:()=>store.pi};
  const sweep=()=>ops.expire(tx,now,{archivedUnder:new Set()});
  const expireNext=async()=>{
    const end=await ops.nextEnd(tx);assert.ok(end>now);now=end;
    record('expire',{now},(await sweep()).length);
  };
  let waiting;
  const until=async(o,p)=>{
    if(p(o.value))return;
    if(rows('elevations').length){await expireNext();assert.ok(p(o.value));return;}
    return new Promise(resolve=>{waiting=async()=>{
      assert.equal(p(o.value),false);await expireNext();assert.ok(p(o.value));resolve();
    };});
  };
  function check(method,args,fn) {
    try {fn();} catch(error) {
      if(!['invalid','forbidden'].includes(error.code))throw error;
      record(method,args,null,true);throw error;
    }
  }
  store.pi='pi';
  store.makeWorkspaceGroup=({workspace,name})=>store.makeGroup({name,managedBy:{kind:'workspace',workspace}});
  store.makeWorkspace=async args=>{
    const workspace=f.mint(),parent=args.workspace;
    tx.put('workspaces',{workspace,parent,name:args.name,archivedAt:0,private:false,
      pathText:c.workspaces.get({workspace:parent}).pathText+workspace+'/'});
    return record('makeWorkspace',args,workspace);
  };
  store.elevate=async args=>{
    const {workspace:at,party,until,by}=args;
    check('elevate',args,()=>{
      api.liveRefusal(c,at);api.roleRowRefusal(c,{kind:'workspace',workspace:at},party);
      api.elevationRefusal(c,party,until,now);
    });
    await ops.put(tx,{at,party,until,by,request:''});record('elevate',args);changed({party,renewed:party.session});
    if(waiting){await waiting();waiting=undefined;}
  };
  store.takeBack=async({caller,...args})=>{
    const input=caller?{...args,...(caller.kind==='agent'?{worker:caller.session}:{actor:caller.person})}:args;
    check('takeBack',input,()=>{
      if(!caller)return;
      const permission=api.shareCheck(args,caller);
      if(!permission.allowed(rules))throw permission.refusal();
    });
    await ops.remove(tx,args.workspace,args.party);record('takeBack',input);
  };
  const elevations=(method,args,p)=>record(method,args,rows('elevations').filter(r=>live(r)&&p(r))
    .map(({at,until,by,party,grantedAt,request})=>({at,until,by,party,grantedAt,request})));
  store.elevationsAt=at=>elevations('elevationsAt',{at},r=>r.at===at);
  store.elevationsOf=party=>elevations('elevationsOf',{party},r=>r.partyKey===api.partyKey(party));
  store.rolesAt=at=>record('rolesAt',{at},rows('roles').filter(r=>r.at===at).map(({role})=>({role})));
  store.workspace=workspace=>record('workspace',{workspace},{private:c.workspaces.get({workspace}).private});
  store.setPrivate=async args=>{
    if(!args.private)check('setPrivate',args,()=>api.openRefusal(c,args.workspace));
    tx.update('workspaces',args,{private:args.private});record('setPrivate',args);
  };
  store.renameWorkspace=async args=>{
    tx.update('workspaces',args,{name:args.name});record('renameWorkspace',args);
  };
  store.moveWorkspace=async args=>record('moveWorkspace',args,moving.moveWorkspace(tx,args,await moving.moving(tx,args)));
  store.moveReport=async args=>{
    const losses=api.moveLosses(read,args);
    return record('moveReport',args,{parties:losses.parties.map(partyKey=>({partyKey,
      role:rules.roleAt(partiesOfKey(partyKey),args.workspace).role}))});
  };
  store.setArchived=async args=>{
    if(now!==Clock.now()){now=Clock.now();record('clock',{now});}
    const path=tx.get('workspaces',args).pathText;
    for(const line of rows('workspaces'))if(line.pathText.startsWith(path))
      tx.update('workspaces',line,{archivedAt:args.archived?now:0});
    if(!args.archived)await sweep();
    for(const table of ['roles','elevations'])for(const r of rows(table)){
      const agent=r.party.kind==='agent',session=r.party.session;
      const held=c.workspaces.get({workspace:r.at})&&(!agent||c.workspaces.get({workspace:session}));
      tx.put(table,{...r,archivedAt:held?0:now});
      if(held&&agent&&r.role!=='none')await api.closeOutside(tx,tables,session,r.at);
    }
    record('setArchived',args,{archived:args.archived});
  };
  for(const [name,key] of [['removeWorkspace','workspace'],['removePerson','person'],['removeGroup','group']]){
    store[name]=async args=>{
      const id=args[key];
      if(name==='removeWorkspace'&&suite==='dock'){
        // Drop the ancestor immediately. The original test holds
        // ElevationWrites.at until the dock has observed the cut.
        const children=rows('workspaces').filter(line=>line.parent===id);
        tx.delete('workspaces',args);record('cutWorkspace',args);
        cleanup=Promise.all(children.map(async line=>{
          const detached=await ops.at(tx,line.workspace);
          ops.removeRows(tx,detached);tx.delete('workspaces',line);
          return detached.length;
        })).then(sizes=>record('sweepCuts',{},sizes.reduce((a,b)=>a+b,0)));
        return;
      }
      tx.delete(key+'s',args);
      for(const table of ['roles','elevations'])for(const r of rows(table))
        if(key==='workspace'?(r.at===id||r.party.session===id):r.party[key]===id)tx.delete(table,r);
      record(name,args);
    };
  }

  const Workspace={},SessionElevations={},ThingsStore={},ShareList={},Locate={};
  const host={get:async kind=>{assert.equal(kind,ThingsStore);return store;},
    root:(fn,_,{principal})=>fn({get:async(kind,{workspace,person})=>{
      const watch=async()=>({start(){}});
      const query={workspace,actor:principal.person};
      if(kind===ShareList)return {list:{watch,get value(){
        const result=api.shareList(read,workspace,principal,'').rows.sort((a,b)=>a.partyKey<b.partyKey?-1:1);
        record('shareRows',query,result);
        return {rows:result};
      }}};
      if(kind===Locate)return {located:{watch,get value(){
        const {value}=api.locate(read,{workspace,person,asker:principal,group:'',thing:'',under:''});
        record('locatePerson',{...query,person},{row:value.row,through:value.through});
        return value;
      }}};
      if(kind===Workspace&&principal.kind==='person')return {children:{watch,get value(){
        const adapter=new api.Access(c),who=rules.who(principal);
        const children=rows('workspaces').filter(line=>line.parent===workspace&&live(line)&&rules.presentAt(line.workspace,who));
        const result=children.map(line=>({workspace:line.workspace,presence:{kind:'present',access:adapter.ownAccess({key:who.own},line)}}));
        record('childCounts',query,Object.fromEntries(result.map(r=>[r.workspace,r.presence.access.elevated])));
        return {rows:result};
      }}};
      if(kind===Workspace){
        const worker=principal.session,who=rules.who(agentsOf(worker));
        function readRole(){
          const role=rules.roleAt(who,workspace).role;
          return record('scope',{worker,workspace},{present:role!=='none',role});
        }
        return {info:{get value(){return readRole();}},makes:{get value(){return readRole().role==='admin';}}};
      }
      assert.equal(kind,SessionElevations);
      const key={session:workspace,actor:principal.person};
      if(!rules.presentAt(workspace,rules.who(principal))){
        record('dock',key,null,true);
        throw forbidden('absent reader');
      }
      return {elevations:{watch:async()=>({start(){
        watches.hold(key,api.partyKey(principal),workspace);
        record('hold',key);
      }}),get value(){
        const result=api.sessionElevations(read,{workspace,asker:principal}).rows.sort(byKey);
        record('dock',key,result.map(({takeBack,...rest})=>({...rest,take_back:takeBack})));
        return {rows:result};
      }},takeBack:({workspace:at})=>store.takeBack({workspace:at,party:agentsOf(workspace),caller:principal})};
    }})};
  // The original offline test rewrites one SQLite end. V advances the
  // stopped host clock past the original deadline without editing its data.
  const table='"pi.things.store:pi.things.elevations"';
  class Stopped {
    constructor(){
      this.db=new DatabaseSync(':memory:');
      this.db.exec('CREATE TABLE '+table+' ("until" INTEGER)');
      for(const row of rows('elevations'))this.db.prepare('INSERT INTO '+table+' VALUES (?)').run(row.until);
    }
    exec(sql){this.db.exec(sql);}
    close(){
      const line=this.db.prepare('SELECT * FROM '+table).get();this.db.close();
      assert.equal(line.until,1);
      const [grant]=rows('elevations');now=grant.until+1;
      tx.update('elevations',grant,{until:line.until});
    }
  }
  const w={host,rows,count:()=>record('asks',{},count),path:':memory:',errors:[],stop(){},close(){}};
  const parents={};
  // The World probe builds bare cache lines. Seed those exact paths in V,
  // translating its synthetic Ada to a real signed-in directory person.
  const ada=suite==='world'&&[0,3].includes(index)
    ?await store.createPerson({name:'Ada',madeBy:{kind:'plugin',plugin:'test.maker'}}):undefined;
  const probe=async()=>{
    const holders=[],writes=[],by={kind:'plugin',plugin:'test.maker'};
    const picker=new api.Pick(c);
    picker.presentAt=(at,who)=>rules.presentAt(at,who.parties);
    let walks=0;
    const put={
      line(_,workspace,parent){
        if(workspace==='pi')return;
        parents[workspace]=parent;
        tx.put('workspaces',{workspace,parent,name:workspace,private:false,archivedAt:0,
          pathText:c.workspaces.get({workspace:parent}).pathText+workspace+'/'});
      },
      role:(_,workspace,party,role)=>writes.push(()=>store.setRole({workspace,party,role,source:by,by})),
      elevation:(_,workspace,party)=>writes.push(()=>store.elevate({workspace,party,by,until:0})),
    };
    const write=async fn=>{
      fn({delete:(table,{at,partyKey})=>{
        assert.equal(table,tables.elevations);
        writes.push(()=>store.takeBack({workspace:at,party:tx.get(table,{at,partyKey}).party}));
      }});
      for(const op of writes.splice(0))await op();
      if(holders.length){
        // Observe every endpoint independently for expected values. The
        // number of native walks must stay within the upstream budget.
        const updates=[];
        for(const held of holders){
          const role=rules.roleAt(held.who,held.workspace).role;
          if(role!==held.role){
            held.observer.advance({kind:'value'});updates.push({workspace:held.workspace,role});held.role=role;
          }
        }
        walks+=updates.length;
        record('changedScopes',{maxWalks:updates.length+1},updates);
      }
    };
    const world={attach:async(workspace,party,observer)=>{
      const who=rules.who(party),role=rules.roleAt(who,workspace).role;
      holders.push({workspace,who,observer,role});
      record('holdScope',{actor:party.person,workspace},role);
    },rules:{
      who:party=>({parties:rules.who(party)}),
      roleAt:({parties},workspace)=>{
        const answer=rules.roleAt(parties,workspace);
        record('scope',{worker:parties.own.slice('agent/'.length),workspace},{present:answer.role!=='none',role:answer.role});
        return answer;
      },
      elevated:(at,key)=>record('elevated',{at,party:agentsOf(key.slice('agent/'.length))},picker.elevated(at,key)),
      offering:who=>{
        const result=picker.offering(who);
        record('offered',{actor:who.parties.own.slice('person/'.length)},result.places.map(r=>r.workspace));
        return result;
      },
    }};
    return {world,write,put,count:()=>walks,tables,archive:(parent,workspace,archived)=>store.setArchived({parent,workspace,archived})};
  };
  const callbacks=[];
  let before=()=>{},after=()=>{};
  compile(tests[suite],{
    probe,WORLD_ROLE_WALKS:'world-role-walks',world:async(_,__,opts)=>{
      if(opts?.at){await sweep();record('restart',{now},rows('elevations'));}
      return w;
    },thingsStore:async()=>store,Workspace,SessionElevations,ThingsStore,Date:Clock,DatabaseSync:Stopped,
    assert,context:{},TestArea:{name:'test.area'},ids:{epochMs:identity,workspace:identity,person:x=>x==='ada'?ada:x,group:identity},
    BY:{kind:'plugin',plugin:suite==='dock'?'test.elevations-seen':'test.maker'},MARIO:{kind:'person',person:'mario'},
    partyKey:api.partyKey,agentsOf,sessionOf:identity,NO_TIME:0,epochNow:()=>now,epochPlus:(t,n)=>t+n,
    ShareList,Locate,NOT_ASKED:{},Board:{name:'test.board'},WORLD_LISTS:'world-lists',Defaults:{},mayMake:identity,within:identity,until,invalidError:e=>e.code==='invalid',
    isChordError:(e,code)=>e.code===code,ElevationWrites:api.ElevationWrites,eventually:async(fn,p)=>assert.ok(p(await fn())),
    beforeEach:fn=>before=fn,afterEach:fn=>after=fn,describe:(_,fn)=>fn(),it:(title,fn)=>callbacks.push({title,fn}),
  },'null');
  assert.equal(callbacks.length,suite==='world'?4:suite==='store'?16:15);
  const {title,fn}=callbacks[index];
  await before();
  try {await fn({mock});await cleanup;cases.push({parents,suite:suite!=='dock'?suite:index===8?'rail':index>8?'share':suite,title,minted:f.minted,steps:f.steps});}
  catch(error){console.error(title);throw error;}
  finally {mock.restoreAll();await after();}
}
for(let i=0;i<4;i++)await run('world',i);
for(let i=0;i<16;i++)await run('store',i);
for(const i of Array.from({length:15},(_,i)=>i))await run('dock',i);
const out=new URL('../hashish/testing/testdata/session_grants.json',import.meta.url);
const expected=JSON.stringify({revision,start,cases},null,2)+'\n';
if(mode==='--write')writeFileSync(out,expected);
else assert.ok(readFileSync(out,'utf8')===expected,'Pinned session grant reference differs');
const steps=cases.flatMap(c=>c.steps);
console.log('Session grants |',cases.length,'original cases (4 World, 16 store, 8 dock, 1 rail, 6 Share and Locate),',steps.length,
  'steps,',steps.filter(s=>s.refused).length,'refusals');
