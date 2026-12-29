// Run original Group object tests with the pinned store writes, admission,
// role, picker, cleanup and presentation rules. Keyed tables, watch delivery,
// identity setup and the two-level workspace tree are local test adapters.
import assert from 'node:assert/strict';
import {readFileSync,writeFileSync} from 'node:fs';
import {inviteWorld} from './vroom-invite-links-conformance.mjs';
import {source,part,compile,revision,mode,peopleApi} from './vroom-people-conformance.mjs';

const things=file=>source('src/things/'+file+'.ts');
const rules=things('access-rules'),levels=things('rungs'),contract=things('contract');
const caller=things('callers'),checks=things('checks'),cleanup=things('cleanup');
const groupSource=things('group-object'),test=source('test/things/group-object.test.ts');
const ids={person:x=>x,group:x=>x,plugin:x=>x};
const Group={},GroupAccess={},ThingsStore={},Workspace={},context={};
const stub=(text,start)=>part(text,start,'\n}\n')+'\n}';
const method=(text,start)=>part(text,'\t'+start,'\n\t}')+'\n\t}';
const failure=(code,message)=>Object.assign(Error(message),{code});
const roleApi=compile([
  part(contract,'export const AGENT_KEY_PREFIX','/** The party whose key'),
  part(levels,'export const RUNGS =',';')+';',
  part(levels,'export function higherRole'),
  part(things('role-at'),'export const NO_ROLE'),
  stub(rules,'export function partyKeysOf('),stub(rules,'function firstUnder('),
  part(caller,'export function callerOfPrincipal','export function actsAs'),
  stub(things('picker'),'export function offers('),
  ...['managerCheck','offerCheck','shareCheck'].map(name=>stub(checks,'export function '+name+'(')),
  'class Rules { #linesOf(keys){return this.lines(keys)} #partyPresentAt(at,key){return this.roleAt({parties:{own:key,groups:[]}},at).role!=="none"}',
  ...['presentAt(','offering(who: Who, read?: () => void): Offering {','offers({ who','mayChange(group: GroupId, caller: Caller): boolean {',
      'meetings(keys: readonly PartyKey[], partyKey: PartyKey): ReadonlySet<WorkspaceId> {',
      'manages(managedBy:', 'groupAccess(group:'].map(s=>method(rules,s)),
  '}',
  'class Clean { #t={roles:"roles",groups:"groups",groupMembers:"groupMembers",elevations:"elevations",invites:"invites"};',
  method(cleanup,'async removeGroup('),method(cleanup,'async #unname('),'}',
  part(groupSource,'const DENIED:'),
].join('\n'),{
  Group,GroupAccess,ThingsStore,THINGS_PLUGIN:'pi.things',admin:'admin',
  callerKey:p=>'person:'+p.person,deny:()=>null,allow:value=>value,messages:{message:key=>key},
  eq:(key,val)=>row=>row[key]===val,
  holds:(asks,at,tick,c)=>{assert.equal(tick,'share');return asks.roleAt(asks.who(c),at).role==='admin';},
  forbidden:(_,o)=>failure('forbidden',o.message),invalid:(_,msg,o)=>failure('invalid',o?.message??msg),
},'{Rules,Clean,partyKey,roleAt,managerCheck,offerCheck,shareCheck,serveGroup}');
const providers=new Map();
roleApi.serveGroup({serve:(kind,create,options)=>providers.set(kind,{create,...options})});
const media=providers.get(Group);
const observed=read=>({get value(){return read();},async watch(){return {start(){}};}});
const refused=async(promise,code,message)=>assert.rejects(promise,error=>
  error.code===code && (message===undefined||error.message===message));
const suite=part(test,'/** A workspace under','describe("what a group view costs"');
const traces=[];

async function runTest(index){
  const {fixture,workspaces}=await inviteWorld();
  const {tx,record,personOps,allMemberships,allPeople,allGroups}=fixture;
  const store={...fixture.store},live=new Set(['pi']);
  const page=read=>({page:async q=>({items:read(q)})});
  const named=group=>allMemberships().filter(m=>m.group===group)
    .map(({person,source})=>({person,source,name:tx.get('persons',{person}).name,
      removable:peopleApi.takenByRemoveMember(source)}));
  const one=(table,query)=>tx.get(table,query);
  const asks=new roleApi.Rules();
  const groupKeys=id=>[...new Set(allMemberships().filter(m=>m.person===id).map(m=>'group/'+m.group))];
  asks.reads={groups:{get:q=>one('groups',q)},persons:{get:q=>one('persons',q)}};
  asks.who=p=>{
    assert.equal(p.kind,'person');
    const groups=groupKeys(p.person);
    return {server:false,entries:{groups,owner:one('persons',p).owner===1},parties:{own:'person/'+p.person,groups}};
  };
  asks.lines=keys=>fixture.rows('roles').filter(row=>keys.includes(row.partyKey)).map(({at})=>({
    workspace:at,pathText:at==='pi'?'/pi/':'/pi/'+at+'/',
  }));
  asks.roleAt=({parties},at)=>roleApi.roleAt(parties,(at==='pi'?['pi']:[at,'pi']).map(at=>({at,private:false})),{
    row:(at,partyKey)=>one('roles',{at,partyKey}),elevated:()=>false,
  });
  const access=(who,id)=>asks.groupAccess(id,who,{kind:'meetings',looked:new Set(),
    meetings:asks.meetings([who.parties.own,...who.parties.groups],'group/'+id)});
  store.makeWorkspace=async({workspace,name})=>{
    assert.equal(workspace,'pi');const id=name.toLowerCase();live.add(id);
    workspaces.set(id,{workspace:id,parent:workspace,pathText:'pi/'+id+'/'});
    return id;
  };
  store.makeWorkspaceGroup=async({workspace,name})=>store.makeGroup({name,managedBy:{kind:'workspace',workspace}});
  store.unsetRole=async args=>{
    tx.delete('roles',{at:args.workspace,partyKey:roleApi.partyKey(args.party)});
    return record('unsetRole',args);
  };
  store.roles={ofParty:page(({partyKey})=>fixture.rows('roles').filter(r=>r.partyKey===partyKey))};
  store.groupMembersNamed={ofGroup:page(({group})=>named(group))};
  store.groups={one:page(({group})=>allGroups().filter(r=>r.group===group))};
  store.personGroups={ofPerson:page(({person})=>allMemberships().filter(r=>r.person===person)
    .map(r=>one('groups',r)))};
  for(const method of ['addToGroup','removeMember','renameGroup','removeGroup']){
    store[method]=async({caller,...args})=>{
      const key=caller?(method==='addToGroup'?'addMember':method):method;
      const request=caller?{...args,actor:caller.person}:args;
      if(caller&&method==='addToGroup'){assert.deepEqual(args.source,{kind:'manual'});delete request.source;}
      try{
        if(!one('groups',args))throw failure('invalid','missing');
        if(caller){
          const guards=[roleApi.managerCheck(args.group,caller)];
          if(method==='addToGroup')guards.push(roleApi.offerCheck({caller,party:{kind:'person',person:args.person}}));
          if(method==='removeGroup')guards.push(roleApi.shareCheck({workspace:args.workspace},caller));
          for(const guard of guards)if(!guard.allowed(asks))throw guard.refusal();
        }
        if(method==='removeGroup'){
          assert.ok(live.has(args.workspace));
          await new roleApi.Clean().removeGroup(tx,{retiring:{groups:new Set()}},args.group);
        }else await personOps[method](tx,args);
        return record(key,request);
      }catch(err){
        if(!err.code)throw err;
        record(key,request,null,true);
        throw err;
      }
    };
  }
  let handle=0;
  const hold=(group,principal)=>{
    const ref=++handle,who=()=>asks.who(principal);
    const self={
      get(kind){return kind===ThingsStore?store:{access:observed(()=>access(who(),group))};},
      liveQuery:()=>observed(()=>({rows:allGroups().filter(g=>g.group===group)})),
      derive:(inputs,fn)=>observed(()=>fn(inputs.map(i=>i.value))),
      list:()=>({value:observed(()=>({rows:named(group)}))}),
    };
    const admitted=media.admit({group},principal,self);
    const allowed=admitted.value;
    record('hold',{group,actor:principal.person,ref},null,!allowed);
    if(!allowed)throw failure('forbidden','notGiven');
    const object=media.create({group},principal,allowed,self);
    const snapshot=()=>{
      const grant=admitted.value;
      if(!grant){record('poll',{ref},null,true);return null;}
      const info=object.info.value;
      record('poll',{ref},{group,name:info.name,managed_by:info.managedBy,
        can_change:grant.granted.includes('change'),members:object.members.value.rows});
      return grant;
    };
    const result={info:observed(()=>{snapshot();return object.info.value;}),
      members:observed(()=>{snapshot();return object.members.value;}),
      state:observed(()=>snapshot()?{kind:'ready'}:{kind:'failed',cause:{kind:'denied'}}),
      get granted(){return snapshot()?.granted.length?['change','addMember','removeMember','renameGroup']:[];}};
    for(const name of ['addMember','removeMember','renameGroup']){
      Object.defineProperty(result,name,{get:()=>snapshot()?.granted.length?object[name]:undefined});
    }
    return result;
  };
  const w={errors:[],host:{root:(run,_,{principal})=>run({get:async(kind,{group,workspace})=>{
    if(kind===Workspace)return {removeGroup:args=>store.removeGroup({...args,workspace,caller:principal})};
    assert.equal(kind,Group);return hold(group,principal);
  }})}};
  const tests=[];
  compile(suite,{w,store,pi:'pi',Group,Workspace,assert,context,ids,refused,partyKey:roleApi.partyKey,
    BY:{kind:'plugin',plugin:'test.maker'},TestArea:{name:'area'},
    until:async(observable,accept)=>assert.ok(accept(observable.value)),within:()=>context,
    isChordError:e=>!!e.code,messageKey:e=>e.message,
    describe:(_,run)=>run(),it:(name,run)=>tests.push({name,run})},'null');
  const current=tests[index];
  assert.ok(current);
  await current.run();
  traces.push({title:current.name,minted:fixture.minted,steps:fixture.steps,
    groups:allGroups().map(g=>g.group),people:allPeople().map(p=>p.person)});
}

// Exclude agent identities, live workspace removal, server
// registry lifetimes and allocation-count tests from this comparison.
const selected=[0,1,2,3,5,6,7,8,10,11,12,13,14,15,16];
const pending=[4,9,17,18,19,20,21,22];
const titlesInSource=Array.from(test.matchAll(/^\s*it\("(.+)", async /gm),m=>m[1]);
assert.deepEqual([...selected,...pending].sort((a,b)=>a-b),Array.from(titlesInSource.keys()),
  'Classify every original Group test when updating the source pin');
for(const i of selected){
  await runTest(i);
  assert.equal(traces.at(-1).title,titlesInSource[i]);
}

// Use the original people-list helpers with synchronous memoization and
// a deterministic manifest lookup. The output is view data, not a DOM.
const plugin=file=>source('plugins/things/'+file);
const view=plugin('group-view.tsx'),lines=plugin('people-lines.ts');
const standIn=plugin('test/group-view.stand-ins.test.tsx');
const kids=compile(part(standIn,'const kids =','/** Kids\' row in Team'),{ids},'KIDS');
const titles={'acme.directory':'Directory', 'pi.source':'Source'};
const labels=compile('const labels={'+part(plugin('page-messages.ts'),'managedByNamed:', 'moveTitle:')+'};',{},'labels');
const kept=part(view,'kept={members.rows.some','}\n').slice('kept={'.length);
const hide=part(view,'change === undefined || !members.rows.some','? undefined');
const layout=compile([
  part(contract,'export const GROUP_ROSTER_PREFIX','/**\n * What a workspace opens with'),
  part(things('fold'),'export function foldName'),
  part(lines,'export function usePeopleTexts'),
  'const buttons=(members,shown,change)=>({kept:'+kept+',can_remove:!('+hide+')});'
].join('\n'),{
  THINGS_PLUGIN:'pi.things',page:{},useMemo:read=>read(),
  useMessages:()=>({t:(key,...args)=>typeof labels[key]==='string'?labels[key]:labels[key](...args)}),
  usePluginInfo:names=>new Map(names.map(key=>[key,{title:titles[key]}])),
},'{joinedBy,pluginsNamedBy,usePeopleTexts,buttons}');
const sheets=[];
const supplied={kind:'plugin',plugin:'pi.things',name:'synced-groups/acme.directory/team'};
const person=(person,name,source)=>({person,name,source,removable:peopleApi.takenByRemoveMember(source)});
const mixed=[
  ...kids.members,
  person('bob','Zoë',{kind:'thing',thing:'share'}),
  person('alice','Áda',{kind:'manual'}),
  person('alice','Áda',{kind:'person',person:'a'}),
  person('z','Zoe\u0308',{kind:'agent',session:'s'}),
  person('lee','Lee',supplied),person('lee','Lee',{kind:'plugin',plugin:'pi.source'}),
  person('f','Ｆoo',{kind:'plugin',plugin:'pi.unknown'}),
  person('a','foo',{kind:'thing',thing:'home'}),
  person('amy','Amy',{kind:'invite',invite:'i'}),
  person('leo','Leo',{kind:'plugin',plugin:'pi.other',name:'radius'}),
];
function sheet(managedBy,members,path,can_change){
  const plugins=layout.pluginsNamedBy([managedBy],members.map(m=>m.source));
  const texts=layout.usePeopleTexts(plugins);
  const manager=texts.manager(managedBy,path[managedBy.workspace]);
  const rows=layout.joinedBy(members,row=>row.person).map(shown=>({
    person:shown.row.person,name:shown.row.name,sources:texts.sources(shown.sources),
    ...layout.buttons({rows:members},shown,can_change?{}:undefined),
  }));
  sheets.push({state:{group:'kids',name:'Kids',managed_by:JSON.stringify(managedBy),can_change,
      members:members.map(m=>({...m,source:JSON.stringify(m.source)}))},
    path,titles,answer:{manager,plugins,rows}});
}
for(const manage of [true,false]){
  sheet(kids.info.managedBy,kids.members,{},manage);
  sheet({kind:'workspace',workspace:'family'},mixed,{family:'Family'},manage);
  sheet({kind:'workspace',workspace:'family'},mixed.toReversed(),{},manage);
}
for(const source of [supplied,{kind:'plugin',plugin:'pi.source'},
    {kind:'plugin',plugin:'pi.sign-in',name:'radius'},
    {kind:'plugin',plugin:'pi.things',name:'synced-groups/read-only'}]){
  sheet(source,[person('leo','Leo',source)],{},false);
}

const output=new URL('../hashish/testing/testdata/pi-group-views.json',import.meta.url);
const expected=JSON.stringify({revision,traces,sheets})+'\n';
if(mode==='--write')writeFileSync(output,expected);
else assert.equal(readFileSync(output,'utf8'),expected,'Pinned group view reference differs');
console.log('Group views',traces.length,'original tests,',traces.flatMap(t=>t.steps).length,'steps and',sheets.length,'member sheets');
