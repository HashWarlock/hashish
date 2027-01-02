// Exercise Pi's original owner admission and role-person callbacks.
// Watchables read the current tables synchronously. The V trace keeps the
// same signed handle through promotion and withdrawal.
import assert from 'node:assert/strict';
import {readFileSync,writeFileSync} from 'node:fs';
import {source,compile,part,mode,revision} from './vroom-people-conformance.mjs';
import {file} from './vroom-workspace-rules.mjs';
import {fixtures} from './vroom-creation-rules.mjs';
import {api,ids,identity,listWorld} from './vroom-list-world.mjs';
import {start} from './vroom-workspace-archive-adapter.mjs';

const OwnerAccess={},ThingsStore={},RolePersons={},cases=[];
const observable=read=>({get value(){return read();}});
const constant=x=>observable(()=>x);
const {serveOwnerAccess,admitOwner}=compile(part(file('owner-access'),'export function serveOwnerAccess('),
  {constant,allow:()=>true,deny:()=>false,callerKey:identity,callerOfKey:identity,OwnerAccess,ThingsStore},
  '{serveOwnerAccess,admitOwner}');

async function run(name,index){
  const path='test/things/'+name+'.test.ts',original=source(path);
  const {f,store,tx,rows,record,listRead,at}=await listWorld();
  const serving=new Map();
  const host={serve:(key,fn)=>serving.set(key,fn)};
  serveOwnerAccess(host);
  const self={
    get:(key,params)=>key===ThingsStore?store:serving.get(key)(params,self),
    liveQuery:(table,params)=>{
      assert.equal(table,store.persons.one);
      return observable(()=>{
        const row=tx.get('persons',params);
        return {rows:row?[{...row,owner:row.owner===1}]:[]};
      });
    },
    derive:(sources,fn)=>observable(()=>fn(sources.map(s=>s.value))),
  };
  const check=(principal,method,value)=>record(method,{principal},value);
  host.get=async(key,params)=>{
    if(key===ThingsStore)return store;
    if(key===RolePersons)return {persons:observable(()=>record('rolePersons',params,api.rolePersons(listRead,params.workspace||'pi')))};
    assert.equal(key,OwnerAccess);
    const answer=self.get(key,params);
    return {owner:observable(()=>check(params.callerKey,'ownerFlag',answer.owner.value))};
  };
  host.root=async(fn,_,{principal})=>fn({get:async(key,params)=>{
    const admitted=admitOwner(params,principal,self);
    if(!check(principal,'admitOwner',admitted.value))throw Object.assign(Error('denied'),{code:'forbidden'});
    const result=serving.get(key)();
    return {...result,state:observable(()=>check(principal,'heldOwner',admitted.value)?
      {kind:'ready'}:{kind:'failed',cause:{kind:'denied'}})};
  }});
  store.setArchived=async args=>{
    const path=at(args.workspace).pathText;
    for(const row of rows('workspaces'))if(row.pathText.startsWith(path))
      tx.update('workspaces',row,{archivedAt:args.archived?start:0});
    for(const row of rows('roles')){
      const workspace=at(row.at)??at(tx.get('places',{thing:row.at})?.workspace);
      tx.put('roles',{...row,archivedAt:workspace?.archivedAt??0});
    }
    record('setArchived',args,{archived:args.archived});
  };
  const tests=[];
  let before,after;
  compile(part(original,name==='owner-access'?'const testNames =':'const BY:'),{
    ...fixtures,ids:{...ids,session:identity},plugin:()=>({remote:()=>({})}),constant,context:{},
    defineFacet:identity,obj:identity,int:identity,Server:identity,admitOwner,callerKey:identity,OwnerAccess,ThingsStore,
    RolePersons,PI_WORKSPACE:'',NO_PARENT:'',assert,isChordError:e=>!!e.code,within:identity,
    until:async(o,test)=>{const value=o.value;assert.ok(test(value));return value;},
    beforeEach:fn=>before=fn,afterEach:fn=>after=fn,describe:(_,fn)=>fn(),it:(title,fn)=>tests.push({title,fn}),
    world:async(_,plugins=[])=>{for(const p of plugins)p.facet(host);return {host,close:async()=>{}};},
  },'null');
  assert.equal(tests.length,name==='owner-access'?3:2);
  const {fn,title}=tests[index];
  const line=original.split('\n').findIndex(x=>x.startsWith('\tit('+JSON.stringify(title)))+1;
  assert.ok(line>0);
  await before();
  try{await fn();}finally{await after();}
  cases.push({file:path,line,title,steps:f.steps,minted:f.minted});
}
for(const [file,n] of [['owner-access',3],['role-persons',2]])for(let i=0;i<n;i++)await run(file,i);
const out=new URL('../hashish/testing/testdata/owner_scope.json',import.meta.url);
const expected=JSON.stringify({revision,cases},null,2)+'\n';
if(mode==='--write')writeFileSync(out,expected);
else assert.equal(readFileSync(out,'utf8'),expected,'Owner access trace changed');
console.log('Owner access and branch roles',cases.length,'callbacks',cases.flatMap(c=>c.steps).length,'steps');
