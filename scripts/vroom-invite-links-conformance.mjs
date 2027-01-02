// Invoke the pinned test callbacks with the original InviteWrites, role,
// group, caller, source-key and cleanup rules. Tables, time, IDs, the
// workspace host and the token provider are local fixtures. A saved trace
// names links by ID only. Native V generates its own random credentials.
import assert from 'node:assert/strict';
import {DatabaseSync as Database} from 'node:sqlite';
import {readFileSync,writeFileSync} from 'node:fs';
import {source,part,compile,world,revision,mode,tables} from './vroom-people-conformance.mjs';

const file=name=>source('src/things/'+name+'.ts');
const test=source('test/things/invites.test.ts'), links=file('invites');
const contract=file('contract'), rules=file('access-rules'), checks=file('checks');
const roles=file('role-rows'),rungs=file('rungs');
const stub=(s,marker)=>part(s,marker,'\n}\n')+'\n}';
const method=(s,marker)=>part(s,'\t'+marker,'\n\t}')+'\n\t}';
const invalid=(_,message,meta)=>Object.assign(Error(message),{code:'invalid',detail:meta?.message});
const cols=new Proxy({},{get:(_,field)=>field});
const query=()=>({where:f=>{
  const filter=f(cols);
  filter.orderBy=key=>Object.assign(filter,{order:key(cols)});
  return filter;
}});
const ordered=(rows,q)=>rows.filter(q).sort((a,b)=>a[q.order]<b[q.order]?-1:a[q.order]>b[q.order]?1:0);
let active,now,serial;
const wire=JSON.stringify;
const hashToken=text=>'synthetic/'+text;
const INVITE_PATH='/_pi-roam/invite/';
const api=compile([
  part(contract,'export const AGENT_KEY_PREFIX','/** The beginning of a thing'),
  part(contract,'export function managedByKey','/** The manager whose key'),
  part(rungs,'export const RUNGS =',';')+';',part(rungs,'export function higherRole'),
  part(file('role-at'),'export const NO_ROLE'),
  part(file('thing-rung'),'export function homeWalkOf'),
  stub(checks,'function sharesThing('),stub(checks,'export function notWorkspaceBelow('),
  stub(file('archive'),'export function archiveRefusal('),stub(file('archive'),'export function restoreRefusal('),
  stub(file('callers'),'export function callerOf('),stub(file('tables'),'export function pathOf('),
  ...['usableAt','outsideSubtree'].map(fn=>stub(roles,'export function '+fn+'(')),
  ...['allOf','shareCheck'].map(fn=>stub(checks,'export function '+fn+'(')),
  part(file('people'),'const ENROLLMENT =','export type PeopleTables'),
  part(file('people'),'export function removableRefusal('),
  part(file('plugin-people'),'export async function syncPluginPeople'),
  stub(checks,'export function ownerCheck('),stub(checks,'export function offerCheck('),
  stub(file('picker'),'export function offers('),
  stub(rules,'export function partyKeysOf('),stub(rules,'function firstUnder('),
  'class Rules { #linesOf(keys){return this.lines(keys)} #partyPresentAt(at,key){return this.roleAt({parties:{own:key,groups:[]}},at).role!=="none"}',
  ...['presentAt(','offering(who: Who, read?: () => void): Offering {','offers({ who',
      'meetings(keys: readonly PartyKey[], partyKey: PartyKey): ReadonlySet<WorkspaceId> {',
      'mayChange(group: GroupId, caller: Caller): boolean {'].map(name=>method(rules,name)),
  method(rules,'manages(managedBy:'),'}',
  part(file('cleanup'),'export class Cleanup'),
  part(links,'const DEFAULT_EXPIRES ='),
].join('\n'),{
  query, PluginPeople:'enrollments',Roles:'roles',GroupMembers:'groupMembers',Groups:'groups',Persons:'persons',Invites:'invites',
  eq:(k,v)=>r=>r[k]===v,lte:(k,v)=>r=>r[k]<=v,prefix:(k,v)=>r=>r[k].startsWith(v),
  and:(...fs)=>r=>fs.every(f=>f(r)),inArray:(k,vs)=>r=>vs.includes(r[k]),
  THINGS_PLUGIN:'pi.things',SERVER:{kind:'server'},participant:'participant',admin:'admin',NO_PARENT:'',NO_TARGET:'',NO_GROUP:'',NO_PERSON:'',NOT_ARCHIVED:0,
  messages:{message:k=>k},invalid,forbidden:msg=>invalid(null,msg),
  holds:(asks,where,tick,caller)=>{assert.equal(tick,'share');return asks.roleAt(asks.who(caller),where).role==='admin';},
  mustBeLive:(c,where)=>assert.ok(c.workspaces.get({workspace:where})),
  epochNow:()=>now,epochPlus:(a,b)=>a+b,uuidv7:()=>active.mint(),
  newToken:()=>('sample-'+(++serial)).padEnd(40,'_'),hashToken,matchesHash:(s,h)=>hashToken(s)===h,
},'{InviteWrites,Rules,Cleanup,ownerCheck,offerCheck,removableRefusal,syncPluginPeople,roleAt,homeWalkOf,thingSideOf,thingRole,archiveRefusal,restoreRefusal,makeCheck,shareCheck,inviteRefusal,revokeRefusal,refusedRedemption,redeemerOf,linkCheck}');
const names=Array.from(test.matchAll(/^\s*it\("(.+)", async /gm),m=>m[1]);
const suite=part(test,'/** A workspace under');
const legacy=part(source('test/things/invites-no-secret.test.ts'),'const INVITES =');
const cleanupSuite=part(source('test/things/cleanup.test.ts'),'describe("the cleanup of a source"');
const ids={session:x=>x,kind:x=>x,person:x=>x,group:x=>x,plugin:x=>x,thing:x=>x};
const Workspace={},context={},traces=[];
export async function inviteWorld(shared,clock=100){
  const fixture=active=shared??await world();
  const {tx,store,record,personOps,roleOps,rows}=fixture;
  now=clock;serial=0;
  const ended=[],byLink=new Map(),outbox=[];
  const workspaces=new Map([['pi',{workspace:'pi',parent:'',pathText:'pi/'}]]);
  // Keep the in-memory tree identical to the V fixture on subtree cuts.
  for(const id of ['family','club','other','home','team','shop','room','notes']){
    const parent=['shop','room','notes'].includes(id)?'family':'pi';
    workspaces.set(id,{workspace:id,parent,pathText:workspaces.get(parent).pathText+id+'/'});
  }
  const initial=[...workspaces.keys()];
  const place=id=>shared?tx.get('workspaces',{workspace:id}):workspaces.get(id);
  const live=id=>!!place(id)&&!place(id).stamp&&!place(id).archivedAt;
  const reads={workspaces:{get:({workspace})=>live(workspace)?place(workspace):undefined}};
  for(const table of ['things','places'])reads[table]={get:key=>{
    const row=tx.get(table,key);
    return row&&live(table==='things'&&shared?tx.get('places',key)?.workspace:row.workspace)?row:undefined;
  }};
  for(const name of ['persons','groups','invites'])reads[name]={get:q=>tx.get(name,q)};
  const asks=new api.Rules();
  asks.reads=reads;
  asks.lines=keys=>rows('roles').filter(r=>keys.includes(r.partyKey)&&live(r.at))
    .map(({at})=>({workspace:at,pathText:'/'+place(at).pathText}));
  asks.who=({person,session})=>session?{entries:{owner:false},parties:{own:'agent/'+session,groups:[]}}:({entries:{owner:tx.get('persons',{person}).owner===1},
    parties:{own:'person/'+person,groups:rows('groupMembers').filter(m=>m.person===person).map(m=>'group/'+m.group)}});
  const walk=at=>reads.workspaces.get({workspace:at}).pathText.split('/').slice(0,-1)
    .reverse().map(at=>({at,private:false}));
  const grants={row:(at,partyKey)=>tx.get('roles',{at,partyKey}),elevated:()=>false};
  asks.roleAt=({parties},at)=>api.roleAt(parties,walk(at),grants);
  asks.available=(at,thing)=>{
    const row=reads.places.get({thing});
    return row&&walk(at).some(s=>s.at===row.workspace)?row:undefined;
  };
  asks.roleOn=(who,at,id,{workspace})=>{
    const {own,groups}=who.parties;
    const home=api.roleAt(who.parties,api.homeWalkOf(id,walk(workspace)),grants);
    return api.thingRole(api.thingSideOf(home,[own,...groups].flatMap(p=>grants.row(id,p)??[])),
      workspace===at?{kind:'home'}:{kind:'below',through:asks.roleAt(who,at)});
  };
  const tree={isLive:live};
  const changes=()=>({retiring:{sources:new Set(),groups:new Set(),things:new Set(),workspaces:new Set()},removedPersons:[]});
  tx.rows=(table,q)=>ordered(rows(table),q);
  tx.page=(table,q,n)=>({items:tx.rows(table,q).slice(0,n)});
  tx.deleteWhere=(table,p)=>{for(const row of rows(table).filter(p(cols)))tx.delete(table,row)};
  const ops=new api.InviteWrites(tables,reads,tree,personOps,roleOps),cleanup=new api.Cleanup(tables);
  function check({permission,structure}){
    if(permission&&!permission.allowed(asks))throw permission.refusal();
    structure?.(asks);
  }
  function text(value){
    if(value!==undefined&&(typeof value!=='string'||![...value].length||[...value].length>200))throw invalid(null,'length');
  }
  if(!shared){
    store.makeWorkspace=async({workspace,name})=>{
      const key=name==='Weekly shop'?'shop':name.toLowerCase();
      const parent=workspaces.get(workspace);
      workspaces.set(key,{workspace:key,parent:workspace,pathText:parent.pathText+key+'/'});
      return key;
    };
    store.makeWorkspaceGroup=({workspace,name})=>store.makeGroup({name,managedBy:{kind:'workspace',workspace}});
    store.make=async args=>{
      const {kind,workspace,name,by}=args,thing=fixture.mint();
      tx.put('things',{thing,kind,workspace,name,by});
      tx.put('places',{thing,kind,workspace,name});
      await roleOps.systemRow(tx,{kind:'maker',at:thing,by});
      return record('make',args,thing);
    };
    // Substitute the tree tables. Use Pi's preconditions and retain the
    // final place states for independent comparison with V's Chord store.
    let stamp=0;
    store.setArchived=async args=>{
      const {workspace,archived,parent}=args;
      const w=workspaces.get(workspace),path=w.pathText.split('/').slice(0,-1);
      const between=path.slice(path.indexOf(parent)+1,-1).map(k=>({workspace:k,value:workspaces.get(k).stamp??0}));
      if(archived)api.archiveRefusal(reads,args,w.stamp?{kind:'archived',parent:w.parent}:{kind:'archive',making:false});
      else api.restoreRefusal(reads,args,w.stamp?{kind:'restore',between}:{kind:'live',path});
      const old=w.stamp;
      ++stamp;
      for(const line of workspaces.values()){
        if(!line.pathText.startsWith(w.pathText))continue;
        if(archived&&!line.stamp)line.stamp=stamp;
        if(!archived&&line.stamp===old)line.stamp=0;
      }
      if(!archived)for(const {workspace} of between)workspaces.get(workspace).stamp=0;
      return record('setArchived',args,{archived});
    };
    store.removeWorkspace=async args=>{
      const path=workspaces.get(args.workspace).pathText;
      for(const [id,line] of workspaces)if(line.pathText.startsWith(path)){
        tx.deleteWhere('invites',r=>row=>row[r.workspace]===id);
        tx.deleteWhere('roles',r=>row=>row[r.at]===id);
        workspaces.delete(id);
      }
      return record('removeWorkspace',args);
    };
  }
  async function perform(method,args,author){
    const a={...args};
    if(author?.kind==='agent')a.worker=author.session;
    else if(author)a.actor=author.person;
    if('link' in a)a.link=byLink.get(a.link)??'invalid';
    const log=value=>record(method,a,value);
    try{
      if(method==='offerRole'){
        check({permission:api.shareCheck(args,author)});
        const party={kind:'person',person:args.person};
        check({permission:api.offerCheck({workspace:args.workspace,caller:author,party})});
        await roleOps.put(tx,{at:args.workspace,party,role:args.role,extras:[],by:author,source:{kind:'manual'}});
        return log(null);
      }
      if(method==='createInvite'){
        text(args.note);
        if(author){
          check({permission:api.shareCheck({...args,thing:args.target},author)});
          check({permission:api.makeCheck(args.group,author)});
        }
        api.inviteRefusal(reads,args);
        const made=await ops.create(tx,author?{...args,by:author}:args);
        byLink.set(made.link,made.invite);log(made.invite);return made;
      }
      if(method==='inviteLink'){
        const shown=await ops.link(tx,args.workspace,args.invite);
        if(author&&shown)check({permission:api.linkCheck(args.workspace,shown,author)});
        log(shown?byLink.get(shown.link):null);
        return shown?.link??null;
      }
      if(method==='redeemInvite'){
        text(args.name);
        try{return log(await ops.redeem(tx,args.link,api.redeemerOf(args.person,args.name),check))}
        catch(error){return log(api.refusedRedemption(error))}
      }
      if(method==='spendInvite')return log(await ops.spend(tx,args.link,args.person));
      const staged=changes();
      if(method==='removePerson'){
        check({permission:api.ownerCheck(author)});
        api.removableRefusal(reads,args);
        await cleanup.removePeople(tx,staged,[args.person]);
      }else if(method==='revokeInvite'){
        if(author)check({permission:api.shareCheck(args,author)});
        api.revokeRefusal(asks,args,author);
        await ops.revoke(tx,staged,args);
      }else{
        assert.equal(method,'deleteEverythingFrom');
        await cleanup.deleteEverythingFrom(tx,staged,args.source);
      }
      await cleanup.settle(tx,staged);
      outbox.push(...staged.removedPersons);
      // The fixture delivers the sign-out list synchronously at commit.
      ended.push(...outbox.splice(0));
      return log(null);
    }catch(e){
      if(e.code!=='invalid')throw e;
      record(method,a,null,true);throw e;
    }
  }
  for(const name of ['createInvite','inviteLink','redeemInvite','spendInvite','revokeInvite','deleteEverythingFrom'])
    store[name]=({caller,...args})=>perform(name,args,caller);
  store.removePerson=({caller,...args})=>perform('removePerson',args,caller);
  store.syncPluginPeople=async args=>record('syncPluginPeople',args,
    await api.syncPluginPeople(tx,changes(),tables,personOps,cleanup,args));
  return {fixture,ended,perform,workspaces,outbox,initial};
}

async function run(index,cleanupCase=false){
  const {fixture,ended,perform,outbox,workspaces,initial}=await inviteWorld();
  const {store,record,rows,minted,steps}=fixture;
  const tests=[];
  // Run the upstream test's manual SQL on a private SQLite mirror, then
  // propagate the resulting mutations into the substituted transaction.
  class DatabaseSync {
    db=new Database(':memory:');
    constructor(){
      this.db.exec('CREATE TABLE "pi.things.store:pi.things.groups" ("group" TEXT,managedBy TEXT,managedByKey TEXT);'+
        'CREATE TABLE "pi.things.store:pi.things.invites" (invite TEXT,secret TEXT);');
      for(const r of rows('groups'))this.db.prepare('INSERT INTO "pi.things.store:pi.things.groups" VALUES(?,?,?)')
        .run(r.group,wire(r.managedBy),r.managedByKey);
      for(const r of rows('invites'))this.db.prepare('INSERT INTO "pi.things.store:pi.things.invites" VALUES(?,?)')
        .run(r.invite,r.secret);
    }
    prepare(sql){return this.db.prepare(sql)}
    exec(sql){this.db.exec(sql)}
    close(){
      for(const {group,managedByKey} of rows('groups')){
        const r=this.db.prepare('SELECT * FROM "pi.things.store:pi.things.groups" WHERE "group"=?').get(group);
        if(r?.managedByKey===managedByKey)continue;
        const manager=r?JSON.parse(r.managedBy):null;
        if(!r)fixture.tx.delete('groups',{group});
        else fixture.tx.update('groups',{group},{managedBy:manager,managedByKey:r.managedByKey});
        record('editedGroup',{group,workspace:manager?.workspace??''});
      }
      for(const {invite,secret} of this.db.prepare('SELECT * FROM "pi.things.store:pi.things.invites"').all()){
        if(secret!=='')continue;
        fixture.tx.update('invites',{invite},{secret});
        record('forgetSecret',{invite});
      }
      this.db.close();
    }
  }
  const ThingsStore={}, THINGS={name:'pi.things'};
  store.workspaces={children:{page:async()=>({items:[{workspace:'pi'}]})}};
  const w={runs:name=>{assert.equal(name,'pi.things.sign-out');return outbox.length},errors:[],path:':memory:',reload:async name=>{
    assert.equal(name,THINGS.name);
    if(index===30&&!cleanupCase)record('reload',{});
  },stop:async()=>{},close:async()=>{},rows:table=>rows(table==='group-members'?'groupMembers':table==='plugin-people'?'enrollments':table).map(row=>
    table==='roles'?{...row,by:wire(row.by)}:row),host:{get:async()=>store,root:(run,_,{principal})=>run({
    async get(kind,{workspace}){
      assert.equal(kind,Workspace);
      const by={kind:'person',person:principal.person};
      if(index===30&&!cleanupCase)record('hold',{workspace,actor:by.person});
      return {state:{},setRole:({party,role})=>perform('offerRole',{workspace,person:party.person,role},by),
        async invite(args){
        const request={...args,workspace};
        if(args.target)request.target=args.target.thing;
        const {link,invite}=await perform('createInvite',request,by);
        return {url:INVITE_PATH+'#'+link,invite};
      },async inviteLink({invite}){
        const link=await perform('inviteLink',{workspace,invite},by);
        return link?{url:INVITE_PATH+'#'+link}:null;
      },revokeInvite:args=>perform('revokeInvite',{...args,workspace},by)};
    }})}};
  const Date={now:()=>now};
  function setClock(time){now=time;record('clock',{now})}
  compile(cleanupCase?cleanupSuite:index===-1?legacy:suite,{w,ended,store,Workspace,DatabaseSync,ThingsStore,THINGS,
    share:{kind:'thing',thing:'share'},directory:{kind:'plugin',plugin:'directory'},
    NO_PARENT:'',world:async()=>w,storedRows:(_,table)=>rows(table),pi:'pi',assert,context,ids,INVITE_PATH,Date,
    uuidv7:()=> '00000000-0000-7000-8000-ffffffffffff',
    ...(index===-1?{}:{BY:{kind:'plugin',plugin:'test.maker'}}),TestArea:{name:'area'},Board:{name:'test.board'},
    until:async(_,pred)=>assert.ok(pred()),within:()=>context,eventually:async(read,test)=>test?assert.ok(test(await read())):read(),
    refused:async(p,code,detail)=>assert.rejects(p,e=>e.code===code&&e.detail===detail),
    describe:(_,cb)=>cb(),it:(title,cb)=>tests.push({title,cb})},'null');
  const {title,cb}=tests[index===-1?0:index];
  if(index!==-1&&!cleanupCase)assert.equal(title,names[index]);
  await cb({mock:{method:(_,name,read)=>{assert.equal(name,'now');setClock(read())},restoreAll:()=>setClock(100)}});
  const facts=[
    ...Array.from(workspaces.values()).filter(r=>r.stamp).map(r=>['archive',r.workspace]),
    ...initial.filter(id=>!workspaces.has(id)).map(id=>['removed',id]),
    ...rows('enrollments').map(r=>['enrollment',r.plugin,r.provider,r.scope,r.subject,r.person]),
    ...rows('things').map(r=>['thing',r.thing,r.workspace,r.kind,r.name]),
    ...rows('persons').map(r=>['person',r.person,r.name,r.madeByKey]),
    ...rows('groups').map(r=>['group',r.group,r.name,r.managedByKey]),
    ...rows('roles').map(r=>['role',r.at,r.partyKey,r.role,r.sourceKey,r.byKey]),
    ...rows('groupMembers').map(r=>['member',r.group,r.person,r.sourceKey]),
    ...rows('invites').map(r=>['invite',r.invite,r.workspace,r.role,r.group,r.note,r.byKey,String(r.used),r.redeemedBy,r.target]),
  ].map(wire).sort();
  traces.push({title,minted,steps,facts,ended});
}
if(import.meta.main){

assert.equal(names.length,34);
for(const i of names.keys()){
  try{await run(i)}catch(error){console.error('Pi invitation case',i,names[i]);throw error}
}
await run(-1);
for(const index of [0,1,2,3,4,5,7,8])await run(index,true);
const out=new URL('../hashish/testing/testdata/pi-invite-links.json',import.meta.url);
const expected=wire({revision,traces})+'\n';
assert.ok(!expected.includes('sample-'));
if(mode==='--write')writeFileSync(out,expected);
else assert.equal(readFileSync(out,'utf8'),expected,'Pinned invitation traces differ');
console.log('Invites |',traces.length,'original tests,',traces.flatMap(t=>t.steps).length,'steps,',
  traces.flatMap(t=>t.facts).length,'final records');
}
