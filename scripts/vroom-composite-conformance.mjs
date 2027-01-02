// Run original workspace-part tests through the pinned make path, with
// in-memory tables, local registries and controlled hook delivery.
import assert from 'node:assert/strict';
import {mock} from 'node:test';
import {readFileSync,writeFileSync} from 'node:fs';
import {source,compile,part,mode,revision,world,tables} from './vroom-people-conformance.mjs';
import {api as pi,file,forbidden,invalid} from './vroom-workspace-rules.mjs';
import {rules,fixtures,primitives,policy,body,Pi} from './vroom-creation-rules.mjs';
import {fixtureBindings} from './vroom-make-adapter.mjs';

const path='test/things/make.test.ts',original=source(path),kinds=source('test/things/kinds.ts');
const tree=file('tree'),roles=file('role-rows'),make=file('make');
const method=name=>part(tree,'\t'+name,'\n\t}')+'\n\t}';
const messages={message:key=>({key})};
let run;
const api=compile([
  part(file('contract'),'export const INVITE_KEY_PREFIX','/** The beginning of a thing'),
  body(file('contract'),'export function pluginOfName('),
  body(file('tables'),'export function opensColumnsOf('),body(file('tables'),'export function opensWithOf('),
  part(file('messages'),'export const NEEDS_RUNG =','} as const')+'};',
  ...['function lineOf(','export function mustBeLive(','function fixedStays(','function holdsRefusal(','export function makeRefusal(',
    'export function belowRefusal(','export function makeWorkspaceRefusal(','export function moveRefusal(','export function removeRefusal('].map(s=>body(tree,s)),
  ...['export function usableAt(','export function outsideSubtree(','export function openRefusal(',
    'function staysPrivate(','export async function closeOutside('].map(s=>body(roles,s)),
  part(roles,'export class RoleWrites','/** Where a role row is written'),
  'class Tree {#cleanup;#t;#roles;constructor(t,roles){this.#t=t;this.#roles=roles;}',
  method('async make(tx:'),method('async makeWorkspace(tx:'),method('async move('),method('async cut('),
  method('async clear('),method('async setOpensWith('),method('#putThing('),method('#putWorkspace('),'}',
  part(make,'export async function make<'),
].join('\n'),{...pi,invalid,forbidden,Pi,MISSING:{kind:'missing'},CUT:{kind:'cut'},NO_VIEW:'',NO_PARENT:'',NO_KIND:'',NOT_ARCHIVED:0,
  epochNow:()=>1700000000000,newFacts:()=>({}),foldName:x=>x.toLowerCase(),keptColumns:()=>({}),keptFromColumns:()=>null,
  notHere:()=>invalid('args','wrong home'),messages,asThing:x=>x,asWorkspace:x=>x,sessionOf:x=>x,
  admin:'admin',editor:'editor',Roles:'roles',AGENT_KEY_PREFIX:pi.partyKey({kind:'agent',session:''}),
  uuidv7:()=>run.mint(),checkValue:(check,v)=>check(v),checkRequirements:(_,a)=>assert.equal(a.length,0),
  makeBlock:()=>undefined,runChecks:async a=>assert.equal(a.length,0),mayMake:rules.mayMake,
  query:()=>({where:predicate=>predicate(new Proxy({},{get:(_,n)=>n}))}),
  and:(...fs)=>r=>fs.every(f=>f(r)),eq:(k,v)=>r=>r[k]===v,prefix:(k,v)=>r=>r[k].startsWith(v)},
  '{Tree,RoleWrites,make,opensWithOf,moveRefusal,removeRefusal}');
const {str,obj,opt}=fixtureBindings;

const wire=compile(part(file('workspace'),'const MakeArgs =',';')+';',{KindName:str(),Name:str(),obj,unknown:()=>()=>undefined},'MakeArgs');
const ids={plugin:x=>x,kind:x=>x,thing:x=>x,workspace:x=>x,person:x=>x,view:x=>x,pluginPath:x=>x};
const bool=()=>v=>typeof v==='boolean'?undefined:'boolean';
const withInput=(k,input)=>({...k,info:{...k.info,input}});
function bindings(reg,op){
  const install=type=>(_,kind,hook)=>{
    const field=type==='spaces'?'makingWorkspace':'makingThing';
    const info={...kind.info,input:kind.info.input??obj({})};
    reg[type].set(kind.name,{value:type==='spaces'?info:policy.withFacts(info)});
    const value={...hook};
    if(hook.making)value[field]=async(...args)=>{
      if(hook.deleted)op('start',kind.name);
      return hook.making(...args);
    };

    reg.hooks.set(kind.name,{value});
  };
  const helpers={...primitives,...fixtures,str,obj,opt,bool,ids,LEAF:{made:[]},HOOKS:[],FAIL:{making:false},
    memberNames:()=>({methods:[]}),untilAborted:()=>new Promise(()=>{}),defineFacet:x=>x,
    TestArea:withInput(fixtures.TestArea,obj({private:opt(bool())})),
    TestSession:withInput(fixtures.TestSession,obj({shared:opt(bool())})),
    Seeded:withInput(fixtures.Seeded,obj({text:opt(str())})),
    workspaceServer:install('spaces'),thingServer:install('kinds')};
  return compile([
    part(kinds,'export const MADE =','\n};')+'\n};',
    part(kinds,'export const BOARD_PATH =','/** The board\'s plugin as a host loads it'),
    part(kinds,'export const Kit =','/** The chained kind'),
    part(kinds,'export function spacesFacetOf(','/** The workspace tests\' kinds\' plugin'),
    part(kinds,'export const FIXED =','/** The fixed things\' fixtures\' plugin as a host'),
  ].join('\n'),helpers,
    '{Seeded,Fixture,TestRoom,TestCrew,TestStudio,Badge,fixedFacet,spacesFacet,spacesFacetOf,FIXED_PLUGIN,FIXED,resetFixed,MADE,boardFacet,boardFacetOf,BOARD_PATH,workspaceServer,thingServer}');
}
const all=original.split('\n').flatMap((line,i)=>line.trimStart().startsWith('it(')?[i+1]:[]);
const context={},thingsStore={},workspaceKinds={},kindHooks={};
const pause=()=>new Promise(resolve=>setImmediate(resolve));
async function eventually(read,ok){
 for(let i=0;i<5000;i++){
  const value=await read();
  if(ok(value))return value;
  await pause();
 }
 throw Error('Unsettled Pi callback');
}
const until=(obs,check)=>eventually(()=>obs.value,check);
const cases=[];
const lines=[189,219,246,291,321,385,456,504,533,597,626,681,694,741,780,806,826,850,877,923,950,968];
class World {
  c=tables;
  apply(){}
  makeRefusalNow(...args){return this.refuse(...args);}
}
class PendingMakesRun {
  begin(part){return this.start(part);}
  commit(_,part,as,by){this.enqueue(part,as,by);}
}
async function scenario(line){
  const f=run=await world(),{tx,rows}=f;
  const reg={kinds:new Map(),spaces:new Map(),hooks:new Map()};
  const out=[],pending=new Map(),tasks=new Map(),watchers=[];
  // Compare the cut's refusal and physical rows. An already-cut ancestor
  // rejects before hooks in V. Pi discovers it in the write check.
  const op=(name,value)=>{
    if(line===533&&['start','retire'].includes(name))return;
    out.push(name+' '+value);
  };
  const env=bindings(reg,op);
  const w=new World(),writer=new api.Tree(tables,new api.RoleWrites(tables));
  reg.spaces.set(Pi.name,{value:Pi.info});
  env.spacesFacet({});
  env.boardFacet({});
  const put=tx.put;
  tx.put=(name,row)=>put(name,['workspaces','places'].includes(name)?{archivedAt:0,...row}:row);
  tx.put('workspaces',{workspace:'pi',parent:'',kind:Pi.name,pathText:'pi/',private:false,showsThings:true});
  const data=['things','places','roles','workspaces'];
  const c=Object.fromEntries(data.map(table=>[table,{get:k=>tx.get(table,k),
    index:()=>({get:(id,kind)=>new Set(rows(table).filter(r=>r.workspace===id&&r.kind===kind))})}]));
  const at=id=>c.workspaces.get({workspace:id});
  const grants={row:(at,partyKey)=>c.roles.get({at,partyKey}),elevated:()=>false};
  const walk=id=>at(id).pathText.split('/').filter(Boolean).reverse().map(key=>({at:key,private:at(key).private}));
  const role=(caller,id)=>pi.roleAt({own:pi.partyKey(caller),groups:[],audience:'people'},walk(id),grants).role;
  const lookup=()=>rules.catalogOf(reg.kinds,reg.spaces,policy.OPEN_POLICY);
  const local=(id,k)=>c.places.index().get(id,k).size>0;
  let menus=0,writing=Promise.resolve();
  const offers=(id,caller)=>rules.makesOf(lookup(),at(id).kind,role(caller,id),'people',k=>local(id,k));
  w.refuse=(id,caller,k)=>rules.makeRefusalOf(lookup().kind(k),role(caller,id),'people',
    lookup().workspaceKind(at(id).kind)?.leaf===false,local(id,k));
  const queue=Object.assign(new PendingMakesRun(),{
    start:async m=>{if(line===626||line===385)op('begin',m.kind);pending.set(m.thing,m);},
    enqueue:(m,as,by)=>tasks.set(m.thing,{...m,...as,by}),
    settled:id=>pending.delete(id),
    undo:async m=>{
      pending.delete(m.thing);
      op('retire',m.kind);
      const clean=reg.hooks.get(m.kind)?.value.deleted;
      if(clean)await clean(m.thing);
    },
  });
  const makeStore={tree:writer,refuseWrite(){},kinds:()=>reg.kinds,workspaceKinds:()=>reg.spaces,
    hooks:()=>reg.hooks,policy:()=>policy.OPEN_POLICY,pending:queue,
    makeRefusal:(...args)=>w.makeRefusalNow(...args),
    async write(fn,ctx,checks){
      await writing;
      // Keep the reads at commit on the snapshot before staging the writes.
      const before=new Map(data.map(k=>[k,rows(k)]));
      const restore=snap=>{for(const [k,values] of snap){
        for(const row of rows(k))tx.delete(k,row);
        for(const row of values)tx.put(k,row);
      }};
      let id;
      try{
        id=await fn(tx);
        const staged=new Map(data.map(k=>[k,rows(k)]));
        restore(before);
        if(checks.permission&&!checks.permission.allowed({answer:(id,_,p)=>{
          menus++;
          if(line===219)op('offer',at(id).kind);
          return {makes:offers(id,p)};
        }}))throw checks.permission.refusal();
        checks.structure({reads:c});
        restore(staged);
      }catch(e){
        restore(before);
        tasks.clear();
        throw e;
      }
      const added=k=>rows(k).filter(row=>!before.get(k).some(old=>JSON.stringify(old)===JSON.stringify(row)));
      w.apply({changes:k=>added(k).map(after=>({after}))});
      for(const x of added('workspaces')){
        op('workspace',[x.kind,x.private,x.showsThings,api.opensWithOf(x)?.view??'-'].join(' '));
      }
      for(const x of added('things')){
        const links=added('places').filter(r=>r.thing===x.thing);
        assert.equal(links.length,1);
        if(added('workspaces').length)assert.equal(links[0].workspace,id);
        op('item',[x.kind,x.name,!!x.fixed,x.madeBy.kind].join(' '));
      }
      for(const x of added('roles')){
        const target=at(x.at)?.kind??c.things.get({thing:x.at}).kind;
        op('grant',[target,x.party.kind,x.role,x.source.as].join(' '));
      }
      for(const x of tasks.values())op('job',x.kind);
      for(const send of watchers)await send();
      return id;
    }};
  const plainRows=name=>rows(name).map(row=>name==='things'?{...row,madeBy:JSON.stringify(row.madeBy),fixed:+!!row.fixed}:
    name==='roles'?{...row,party:JSON.stringify(row.party),source:JSON.stringify(row.source)}:row);
  const refuse=e=>{
    if(!e.code)throw e;
    op('refused',[e.code,e.details?.message?.key].filter(Boolean).join('/'));
    throw e;
  };
  const create=async(makes,req)=>{
    try{
      const id=await api.make(makeStore,{...req,makes},context);
      for(const [key,call] of tasks){
        op('deliver',call.kind);
        await reg.hooks.get(call.kind).value.made(call,context);
        tasks.delete(key);
      }
      return id;
    }catch(e){return refuse(e);}
  };
  const visible=(id,p)=>role(p,id)!=='none';
  const children=(id,p)=>rows('workspaces').filter(x=>x.parent===id&&visible(x.workspace,p));
  const answers=(id,p)=>!visible(id,p)?{}:Object.fromEntries([
    ...children(id,p).map(x=>[x.workspace,{}]),...rows('places').filter(x=>x.workspace===id).map(x=>[x.thing,{}])]);
  const page=read=>({page:async args=>({items:read(args)})});
  const store={...f.store,madePending:{get value(){return [...tasks.values()];}},
    workspaces:{children:page(({parent})=>rows('workspaces').filter(r=>r.parent===parent)),
      one:page(({workspace:id})=>[{...at(id),opensWith:api.opensWithOf(at(id))}])},
    things:{one:page(k=>[c.things.get(k)])},
    setOpensWith:({workspace,opensWith})=>writing=writer.setOpensWith(tx,workspace,opensWith),
    make:req=>create('thing',req),makeWorkspace:req=>create('workspace',req),
    answerOf:async({workspace,thing,callerKey})=>answers(workspace,callerKey)[thing]??null,
    async removeWorkspace(req){
      const reason=await writer.cut(tx,{cut:[]},req.workspace);
      if(reason)throw reason;
      if(line===533)await assert.rejects(writer.clear(tx,{},req.workspace),/held/);
    },
    async move(req){await writer.move(tx,req);op('move',at(tx.get('places',req).workspace).kind);},
    async remove(req){tx.delete('places',req);tx.delete('things',req);op('remove',rows('places').length);},
  };
  const setups=[],finishes=[],tests=[],after=[];
  const expose=key=>({get value(){return reg[key];}});
  const watch=read=>({get value(){return read();},watch:async()=>({start:fn=>{
    const send=()=>fn({kind:'value',value:read()});
    watchers.push(send);
    return send();
  }})});
  const Gives={},Workspace={};
  const held=(id,principal)=>{
    const p={kind:'person',person:principal.person};
    if(!visible(id,p))throw forbidden('not held');
    const method=(workspace)=>!offers(id,p).length?undefined:async req=>{
      if(wire(req))return refuse(invalid('args','shape'));
      const result=await create(workspace?'workspace':'thing',{...req,workspace:id,caller:p,by:p});
      return workspace?{workspace:result}:{thing:result};
    };
    return {state:{},makes:watch(()=>offers(id,p)),children:watch(()=>({rows:children(id,p)})),
      get makeThing(){return method(false);},get makeWorkspace(){return method(true);}};
  };
  const host={
    get:async(key,args)=>key===Gives?{release(){},answers:watch(()=>answers(args.workspace,args.callerKey))}:store,
    root:async(fn,_,args)=>fn({get:async(key,{workspace})=>held(workspace,args.principal)}),
    registry:async key=>expose(key===kindHooks?'hooks':'spaces')};
  const spacePlugin='roam-test-spaces';
  const app={host,rows:plainRows,close:()=>{},count:()=>menus,runs:()=>pending.size,reload:async(id,_,facet)=>{
    if(id===spacePlugin||id==='roam-test-changing'){
      const k=id===spacePlugin?'test.session':'test.changing';
      reg.spaces.delete(k);reg.hooks.delete(k);
    }
    const apply=facet??(id===spacePlugin?env.spacesFacet:id===env.FIXED_PLUGIN?env.fixedFacet:undefined);
    assert.ok(apply,id);
    apply({});
  }};
  const Board={...fixtures.Board,evolve:fn=>{
    const ticks={...fixtures.Board.info.ticks};
    fn({renameTick:(a,b)=>{ticks[b]=ticks[a];delete ticks[a];}});
    return {...fixtures.Board,info:{...fixtures.Board.info,ticks}};
  }};
  compile(part(original,'const testNames ='),{plugin:primitives.plugin,obj,str,...fixtures,...env,Board,assert,ids,World,context,
    WorkspaceKinds:workspaceKinds,KindHooks:kindHooks,ThingsStore:thingsStore,thingsPlugin:{id:x=>x},TreeWrites:api.Tree,
    Workspace,NO_PARENT:'',PendingMakesRun,Gives,callerKeyOf:x=>x,defineFacet:x=>x,defineWorkspace:(name,info)=>({name,info:{name,...info}}),
    FIXED_FACET:{name:env.FIXED_PLUGIN,facet:env.fixedFacet},SPACES_PLUGIN:spacePlugin,mayMake:rules.mayMake,
    makeFrom:async(...args)=>api.make(...args).catch(refuse),
    eventually,until,within:()=>context,isChordError:e=>!!e.code,
    contribute:(_,__,fn)=>fn({registry:t=>t===kindHooks?expose('hooks'):expose('spaces')}),
    world:async(_,facets=[])=>{for(const x of facets)x.facet({});return app;},
    beforeEach:fn=>setups.push(fn),afterEach:fn=>finishes.push(fn),it:(title,fn)=>tests.push({title,fn}),
    describe:(_,fn)=>fn()},'true');
  assert.equal(tests.length,all.length);
  const {title,fn}=tests[all.indexOf(line)];
  assert.ok(original.split('\n')[line-1].includes(JSON.stringify(title)),line);
  try{
    for(const setup of setups)await setup();
    await fn({mock,after:fn=>after.push(fn)});
    assert.equal(pending.size,0);
    assert.equal(tasks.size,0);
    op('rows',[rows('workspaces').length,rows('things').length,rows('places').length].join(' '));
    cases.push({file:path,line,title,steps:out});
    console.log('PASS',line,out.length,'observations');
  }finally{
    mock.restoreAll();
    for(const finish of [...after,...finishes])await finish();
  }
}
for(const line of lines)await scenario(line);
const expected=JSON.stringify({revision,cases})+'\n';
const output=new URL('../hashish/testing/testdata/composite.json',import.meta.url);
if(mode==='--write')writeFileSync(output,expected);
else assert.equal(readFileSync(output,'utf8'),expected);
console.log(cases.length,'original creation tests,',cases.flatMap(x=>x.steps).length,'observations');
