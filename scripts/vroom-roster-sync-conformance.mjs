// Replay the pinned people and group snapshot functions, source suspension,
// owner picker and grant refusal with the existing in-memory Pi adapter.
import assert from 'node:assert/strict';
import {readFileSync,writeFileSync} from 'node:fs';
import {source,part,compile,world,revision,mode,bindings,tables} from './vroom-people-conformance.mjs';
const get=file=>source('src/things/'+file+'.ts');
const contract=get('contract'), picker=get('picker');
const fn=(code,name)=>part(code,'export function '+name+'(','\n}\n')+'\n}';
const core=compile([
  part(contract,'export const GROUP_ROSTER_PREFIX','/**\n * What a workspace opens with'),
  part(contract,'export const AGENT_KEY_PREFIX','/** The beginning of a thing'),
  fn(contract,'managedByKey'),fn(contract,'managedByOf'),
  fn(get('role-rows'),'roleKey'),
  part(get('people'),'const ENROLLMENT =','export type PeopleTables'),
  part(get('plugin-people'),'export async function syncPluginPeople'),
  part(get('plugin-groups'),'const MEMBERS ='),
  fn(picker,'pickerList'),part(picker,'function groupRow(','/** Person `person`'),
  fn(get('all-groups'),'groupMemberCount'),
].join('\n'),{
  ...bindings,PluginPeople:'enrollments',and:(...tests)=>row=>tests.every(t=>t(row)),
  inArray:(key,items)=>row=>items.includes(row[key]),not:test=>row=>!test(row),
  prefix:(key,prefix)=>row=>row[key].startsWith(prefix),usableAt:()=>true,
  invalid:(_,msg,meta)=>Object.assign(Error(msg),{code:'invalid',detail:meta?.message}),
},'{syncPluginPeople,syncPluginGroups,suspendPluginGroups,rosterGrantRefusal,pluginGroupManager,managedByKey,partyKey,pickerList}');

const results=[];
const ids={plugin:name=>name},context={},ThingsStore={},PluginGroupSources={},PickerList={},Workspace={};
const NO_PARENT='';
const until=async(ref,ok)=>{const value=ref.value;assert.ok(ok(value));return value;};
const fakeHost={};
const defineFacet=fn=>fn;
const contribute=(_,name,setup)=>setup(fakeHost.self);
const refused=async(p,code,detail)=>assert.rejects(p,e=>e.code===code&&e.detail===detail);
const tests=[];
let prior,observations;
const read=value=>({get value(){return value();},async watch(){return {start(){}};}});
async function rosterWorld(_,plugins=[],options={}){
  const fixture=options.at?prior:await world();
  prior=fixture;
  const {tx,rows,personOps}=fixture;
  tx.deleteWhere=(table,where)=>{
    const keep=where(new Proxy({},{get:(_,name)=>name}));
    for(const item of rows(table))if(keep(item))tx.delete(table,item);
  };
  const manager=s=>core.managedByKey(core.pluginGroupManager(s));
  let active=new Map();
  const publish=value=>{
    active=value?new Map([[manager(value.source),{value}]]):new Map();
    core.suspendPluginGroups(tx,tables,value?[value]:[]);
  };
  publish(null);
  const verified=key=>active.get(key)?.value.kind==='verified';
  const self={
    writable:()=>({set:publish}),
    contribute(type,value){assert.equal(type,PluginGroupSources);if(value?.kind)publish(value);},
  };
  fakeHost.self=self;
  for(const plugin of plugins)plugin.facet({},self);
  const store={...fixture.store,
    workspaces:{children:{page:async()=>({items:[{workspace:'pi'}]})}},
    makeWorkspace:async()=> 'family',
    async syncPluginPeople(args){
      return core.syncPluginPeople(tx,{},tables,personOps,{},args);
    },
    async syncPluginGroups(args){
      assert.ok(active.has(manager(args.source)));
      return core.syncPluginGroups(tx,{},tables,{},args);
    },
  };
  const rowReader=table=>({get:q=>tx.get(table,q)});
  const asks={groups:rowReader('groups'),roles:rowReader('roles')};
  const available=(workspace,asker)=>{
    const loaded=core.pickerList({
      rules:{who:()=>({entries:{owner:true}}),groupAccess:()=> 'see'},verifiedGroupSource:verified,
      c:{persons:{rows:()=>[]},groups:{rows:()=>rows('groups')},groupMembers:{index:()=>({get:id=>({
        values:()=>rows('groupMembers').filter(m=>m.group===id)})})}},
    },{workspace,asker,purpose:'people'},()=>{});
    const choices=loaded.rows.map(r=>({group:r.party.group,name:r.name,roster_plugin:r.rosterPlugin??'',members:r.members}));
    const snapshot=JSON.stringify(choices);
    if(observations.picker.at(-1)!==snapshot)observations.picker.push(snapshot);
    return loaded;
  };
  const host={
    async registry(){return read(()=>active);},
    async get(type){assert.equal(type,ThingsStore);return store;},
    async root(run,ctx,{principal}){return run({get:async(type,{workspace})=>{
      if(type===PickerList)return {list:read(()=>available(workspace,principal))};
      assert.equal(type,Workspace);
      return {
        async setRole({party,role}){
          const step={workspace,role,refused:false};observations.grants.push(step);
          try{core.rosterGrantRefusal(asks,{at:workspace,party,role},verified);}
          catch(e){step.refused=true;throw e;}
          await store.setRole({workspace,party,role,source:{kind:'manual'},by:principal});
        },
        async unsetRole({party}){
          observations.grants.push({workspace,role:'',refused:false});
          tx.delete('roles',{at:workspace,partyKey:core.partyKey(party)});
        }
      };
    }});}
  };
  return {host,rows,path:'test',close(){},stop(){}};
}
for(const name of ['plugin-groups','roster-grants']){
  const suite=source('test/things/'+name+'.test.ts');
  compile(part(suite,name==='plugin-groups'?'it("clears unverified':'const PLUGIN ='),{
    assert,ids,context,world:rosterWorld,ThingsStore,PluginGroupSources,NO_PARENT,Workspace,PickerList,
    TestArea:{name:'test'},it:(title,run)=>tests.push({title,run}),until,within:()=>context,refused,
    defineFacet,contribute,partyKey:core.partyKey,
  },'null');
}
assert.equal(tests.length,3);
for(const {title,run} of tests){
  observations={title,picker:[],grants:[]};
  await run({after(){}});
  results.push(observations);
}
const identities=[
  {plugin:'test.rosters',provider:'test',scope:'first'},
  {plugin:'acme.directory',provider:'site/one',scope:'A + B'},
  {plugin:'pi.ids',provider:'🌎',scope:"!$&'()*+,;=:@?"}
].map(source=>({source,name:core.pluginGroupManager(source).name}));
assert.equal(results[1].picker.length,4);
assert.equal(results[2].grants.length,6);
assert.equal(results[2].grants.filter(g=>g.refused).length,2);
const output=new URL('../hashish/testing/testdata/pi-roster-sync.json',import.meta.url);
const expected=JSON.stringify({revision,results,identities})+'\n';
if(mode==='--write')writeFileSync(output,expected);
else assert.equal(readFileSync(output,'utf8'),expected,'Roster reference differs');
console.log('Rosters | 3 original tests, 4 picker states, 6 role changes, 3 scope keys');
