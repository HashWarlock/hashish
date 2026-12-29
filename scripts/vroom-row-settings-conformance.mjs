// Pinned Things test callbacks. Pi supplies the validation and storage operations.
// The local adapter supplies flat-schema checks, principal/role fixtures,
// table transactions, the plugin registry and synchronous observable reads.
// The V side uses the signed host, real Chord store and versioned declarations.
import {mock} from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync,writeFileSync} from 'node:fs';
import {source,part,compile,world,revision,mode,tables} from './vroom-people-conformance.mjs';

const file=name=>source('src/things/'+name+'.ts');
const test=name=>source('test/things/'+name+'.test.ts');
const stub=(text,start)=>part(text,start,'\n}\n')+'\n}';
const storeCode=file('store'),marks=file('my-marks'),tree=file('tree');
const identity=x=>x, ids=new Proxy({},{get:()=>identity});
const invalid=(_,msg,details)=>Object.assign(Error(msg),{code:'invalid',details});
const forbidden=()=>Object.assign(Error('denied'),{code:'forbidden'});
const until=async(ref,predicate)=>{const x=ref.value;assert.ok(predicate(x));return x;};
const start=1700000000000, cases=[];
const ThingKinds={},ThingsStore={},Things={},DefaultApp={},MyMarks={},ThingMarks={};
const bool=()=>({type:'boolean'}),int=(opts={})=>({type:'integer',...opts});
const str=(opts={})=>({type:'string',...opts}),opt=s=>({...s,optional:true}),obj=fields=>({type:'object',fields});
const valid=(s,v)=>{
  if(s.type==='integer')return Number.isSafeInteger(v)&&v>=(s.min??-Infinity);
  if(s.type==='object')return v!==null&&typeof v==='object'&&!Array.isArray(v)&&
    Object.keys(v).every(k=>Object.hasOwn(s.fields,k))&&Object.entries(s.fields).every(([k,f])=>
      Object.hasOwn(v,k)?valid(f,v[k]):f.optional);
  return typeof v===s.type && (s.type!=='string'||v.length>=(s.min??0));
};
const checkValue=(s,v)=>valid(s,v)?undefined:'invalid value';
const api=compile([
  part(source('src/api/v1/shared/ids.ts'),'export const VIEW_ID_PATTERN =',';')+';',
  part(file('default-app-object'),'const NOT_A_PERSON:'),
  'function defaults(tx,t){const write=fn=>fn(tx);return {'+
    part(storeCode,'setDefaultApp: ({ app }','setRole: ({ caller')+'}}',
  part(file('tables'),'export function opensWithOf','/** A live row'),
  'class Tree {#t={workspaces:"workspaces"};\n'+part(tree,'async setOpensWith(tx:', '\n\t}')+'\n}}',
  stub(file('marks'),'export function defineMark<'),
  stub(marks,'export function serveMarks('),
  part(marks,'export class MarkWrites'),
  stub(file('checks'),'export function letInCheck('),
  'function markStore(marks,write){return {'+part(storeCode,'setMark: ({ person, workspace, ...args }','checkRecordThing:')+'}}',
  part(file('row-facts'),'export class RowFacts'),
  part(file('summary'),'export function summaryForm','/** Throws unless a kind'),
  part(file('summaries'),'export class Summaries'),
  'function factStore(write,declaredKind,summaries,forms,caches,facts){const kinds={},live=forms,world=undefined;return {'+
    part(storeCode,'setFacts: async (args, ctx)','// Pi is made as the store opens')+'}}',
].join('\n'),{
  NO_VIEW:'',HOME:'home',OwnerAccess:{},callerKey:identity,constant:identity,deny:()=>null,allow:identity,
  schemaFingerprint:JSON.stringify,reportError:(msg,err,ctx)=>ctx.report(msg,err),forbidden,MARK_NAME_MAX:256,checkValue,ThingMarks,contribute:(host,_,run)=>run(host),
  messages:{message:key=>({key})},invalid,asThing:identity,asWorkspace:identity,
  isJsonValue:v=>{try{return JSON.stringify(v)!==undefined;}catch{return false;}},
},'{Summaries,factStore,defaults,admitDefaultApp,VIEW_ID_PATTERN,Tree,opensWithOf,markStore,defineMark,serveMarks,MarkWrites,RowFacts,migrationOf}');
const pattern=new RegExp(api.VIEW_ID_PATTERN),testArea={name:'test.area'},board={name:'test.board'};
const suites={
  home:[8,part(test('default-app-object'),'let w: World;')],
  opening:[2,part(test('workspace-object'),'const plain =','/** Runs `fn` as `principal` holding')+
    'describe("Opening",()=>{\n'+part(test('workspace-object'),'it("Opens with:','describe("a kind asking a rung')],
  marks:[13,part(test('my-marks'),'const testNames =')],
  facts:[13,part(test('row-facts'),'const testNames =',`describe("a summary's strict JSON"`)+
    part(test('row-facts'),'describe("reading in the shape in use"','it("a migrate result that is no strict JSON')+'});\n'+
    part(test('row-facts'),'describe("a fact write and the summary in use"','describe("a fact write while another kind')],
};

async function run(suite,index){
  const f=await world(),{store,tx,record}=f, key=({person,row,mark})=>[person,row,mark].join('/');
  const w={...f,errors:[],count:()=>0},cache=new Map(),reg=new Map(),refs=new Map();
  const pi='pi',root={workspace:pi,parent:'',kind:'test.area',name:'Pi',archivedAt:0,private:false,view:''};
  tx.put('workspaces',root);
  const lookup=workspace=>tx.get('workspaces',{workspace});
  const role=(actor,workspace)=>{
    for(let row=lookup(workspace);row&&!row.archivedAt;row=lookup(row.parent)){
      const grant=f.rows('roles').find(g=>g.at===row.workspace&&g.party?.person===actor);
      if(grant)return grant.role;
      if(row.private)break;
    }
    return 'none';
  };
  const recordCall=async(method,args,fn)=>{
    try {return record(method,args,await fn());}
    catch(error){record(method,args,null,true);throw error;}
  };
  store.workspaces={children:{page:async()=>({items:[root]})}};
  for(const method of ['make','makeWorkspace'])store[method]=async args=>{
    const id=f.mint(),row={kind:args.kind,name:args.name,archivedAt:0,touchedAt:start,attention:'none',summary:null,summaryVersion:0};
    if(method==='make')tx.put('things',{...row,thing:id,workspace:args.workspace});
    else tx.put('workspaces',{...row,workspace:id,parent:args.workspace,private:false,view:''});
    return record(method,args,id);
  };
  store.setPrivate=async args=>{tx.update('workspaces',args,{private:args.private});return record('setPrivate',args);};
  store.setArchived=async args=>{tx.update('workspaces',args,{archivedAt:args.archived?start:0});return record('setArchived',args,{archived:args.archived});};
  for(const method of ['remove','removeWorkspace'])store[method]=async args=>{
    tx.delete(method==='remove'?'things':'workspaces',args);
    for(const [id,m] of cache)if(m.row===(args.thing??args.workspace))cache.delete(id);
    return record(method,args);
  };
  store.deleteEverythingFrom=async args=>{
    for(const p of f.rows('persons'))if(p.madeBy.thing===args.source.thing){
      for(const [id,m] of cache)if(m.person===p.person)cache.delete(id);
    }
    return record('deleteEverythingFrom',args);
  };
  let choice;
  const defaults=api.defaults({get:()=>choice,put:(_,row)=>choice=row},{home:'home'});
  const writeHome=(method,args)=>recordCall(method,args,async()=>{
    if(!pattern.test(args.app))throw invalid('args','app');
    return defaults[method](args);
  });
  const home=principal=>{
    const actor=principal.person??principal.kind;
    const answer=api.admitDefaultApp({},principal,{get:()=>({owner:f.allPeople().find(p=>p.person===actor)?.owner}),
      derive:(args,fn)=>fn(args)});
    record('holdHome',{actor},answer?.granted.includes('set')??null,!answer);
    if(!answer)throw forbidden();
    const ref={app:{get value(){return record('readHome',{actor},choice?.app??null);}}};
    if(answer.granted.includes('set'))ref.setApp=({app})=>writeHome('setDefaultApp',{actor,app});
    return ref;
  };
  const change=(method,{caller,...args})=>recordCall(method,{...args,actor:caller.person},async()=>{
    if(!['admin','editor'].includes(role(caller.person,args.workspace)))throw forbidden();
    if(method==='setOpensWith')return new api.Tree().setOpensWith(tx,args.workspace,args.opensWith);
    tx.update('workspaces',args,{name:args.name});
  });
  for(const name of ['renameWorkspace','setOpensWith'])store[name]=args=>change(name,args);
  const holding=(caller,workspace,fn)=>fn({
    info:{get value(){return record('info',{actor:caller.person,workspace},
      {present:role(caller.person,workspace)!=='none',opensWith:api.opensWithOf(lookup(workspace))});}},
    setOpensWith:args=>store.setOpensWith({caller,workspace,...args}),
  },{});

  const reads={marks:{get:query=>cache.get(key(query))}};
  const ops=new api.MarkWrites(tables,reads,()=>reg);
  let ticket=0;
  const markSet=(actor,args)=>{
    const id=++ticket;
    record('stage',{actor,id,...args});
    return recordCall('commit',{id},()=>api.markStore(ops,async(fn,_,checks)=>{
      const edits=[];
      const result=await fn({put:(_,row)=>edits.push(()=>cache.set(key(row),row)),
        delete:(_,row)=>edits.push(()=>cache.delete(key(row)))});
      const answer=(at,row,caller)=>role(caller.person,at)!=='none'&&
        (at===row||tx.get('things',{thing:row})?.workspace===at)?true:undefined;
      if(!checks.permission.allowed({answer}))throw checks.permission.refusal();
      checks.structure({reads});
      edits.forEach(fn=>fn());
      return result;
    }).setMark({person:actor,...args}));
  };
  const register=facet=>{
    const list=[];
    const spec=mark=>{
      if(!refs.has(mark))refs.set(mark,refs.size+1);
      return {id:refs.get(mark),name:mark.name,scalar:mark.schema.type,min:mark.schema.min,
        fallback:mark.fallback,rises:mark.rises};
    };
    facet({contribute:(_,mark)=>list.push(mark)});
    reg.clear();
    for(const mark of list)reg.set(mark.name,{value:mark});
    record('marks',{list:list.map(spec)});
  };
  const registry=new Map(),forms=new Map(),log={error:()=>{}};
  const report=(msg,err)=>{log.error(msg,err);if(msg.includes('could not be read'))reports++;};
  let reports=0;
  const kinds={levelOf:k=>['test.board','test.noted'].includes(k)?'thing':k==='test.chat'?'workspace':undefined,
    declared:k=>registry.get(k)?.value.summary};
  const declare=(_,kind)=>registry.set(kind.name,{value:kind});
  const summaries=new api.Summaries({get:({kind})=>({summary:forms.get(kind)})});
  function follow(names){
    for(const kind of names){
      const summary=kinds.declared(kind);
      if(!summary){record('drop',{kind});continue;}
      const fields=Object.fromEntries(Object.entries(summary.schema.fields).map(([key,f])=>
        [key,(f.type==='string'&&f.min===1?'nonempty':f.type)+(f.optional?'?':'')]));
      record('form',{kind,version:summary.version,fields},null,summaries.of(kind)!==summary);
      forms.set(kind,summaries.followed(kind));
    }
  }
  const install=facet=>{
    const previous=new Map([...registry].map(([k,r])=>[k,r.value.summary]));
    registry.clear();
    facet({});
    const declarations=new Map([...registry].filter(([,r])=>r.value.summary).map(([k,r])=>[k,r.value.summary]));
    const changed=summaries.notify(declarations,{report});
    const refused=[...declarations.keys()].filter(k=>summaries.of(k)!==kinds.declared(k)&&
      previous.get(k)!==kinds.declared(k)&&summaries.of(k)?.version>kinds.declared(k).version);
    follow([...changed,...refused]);
  };
  const facts=new api.RowFacts(tables,{forms:'forms'},kinds,summaries);
  const caches=Object.fromEntries(['things','workspaces'].map(table=>[table,{get:q=>{
    const line=tx.get(table,q);
    return line?.archivedAt===0?line:undefined;
  }}]));
  const factStore=api.factStore(async body=>{
    const checks=[],updates=[];
    const result=await body({...tx,check:fn=>checks.push(fn),update:(...a)=>updates.push(()=>tx.update(...a))});
    for(const fn of checks)fn(()=>({get:({kind})=>({summary:forms.get(kind)})}));
    updates.forEach(fn=>fn());
    return result;
  },k=>registry.get(k)?.value,summaries,{report,record:(_,names)=>follow(names)},caches,facts);
  const setFacts=async args=>{
    if(args.attention!==undefined&&!['none','needs-you','failed','working'].includes(args.attention))
      return recordCall('setFacts',args,()=>{throw invalid('args','attention');});
    // The pinned store first judges any pending registration, then stages
    // the body. Record between those operations, before a mock can reload.
    const staged=()=>record('stageFacts',args);
    const original=facts.set;
    facts.set=function(...a){staged();return original.apply(this,a);};
    try{return await recordCall('commitFacts',{},()=>factStore.setFacts(args,{report}));}
    finally{delete facts.set;}
  };
  const live=async rows=>record('factsOf',{rows},await factStore.factsOf({rows},{report}));
  const engine={c:caches,views:{summaryIn:k=>summaries.of(k),summaryOf:line=>{
    const row=line.thing??line.workspace;
    const answer=summaries.summaryOf(line,{report});
    record('factsOf',{rows:[row]},[{row,touchedAt:line.touchedAt,attention:line.attention,summary:answer}]);
    record('failures',{},reports);
    return answer;
  }}};
  w.rows=table=>{
    if(table==='marks')return record('storedMarks',{},[...cache.values()].sort((a,b)=>key(a)<key(b)?-1:1))
      .map(row=>({...row,value:JSON.stringify(row.value)}));
    return f.rows(table).map(line=>{
      const {summary,touchedAt,attention,summaryVersion}=line;
      const row=line.thing??line.workspace;
      if(suite==='facts'&&row!==pi)record('storedFacts',{row},{summary,touchedAt,attention,summaryVersion});
      return {...line,summary:JSON.stringify(summary)};
    });
  };
  const server={kind:'server'};
  const get=async(type,principal=server)=>{
    if(type===ThingsStore)return store;
    if(type===Things)return {setFacts,pi:async()=>record('pi',{},pi),factsOf:async({rows})=>live(rows),
      offerDefaultApp:args=>writeHome('offerDefaultApp',args)};
    if(type===DefaultApp)return home(principal);
    assert.equal(type,MyMarks);
    if(principal.kind!=='person'){record('stage',{actor:principal.kind},null,true);throw forbidden();}
    return {set:args=>markSet(principal.person,args)};
  };
  w.host={get:type=>get(type),root:(fn,_,{principal})=>fn({get:type=>get(type,principal)}),
    registry:async type=>({get value(){return type===ThingKinds?registry:reg;}})};
  w.reload=async(_,ctx,facet)=>{
    if(suite==='marks')register(facet);
    else if(suite==='facts')install(facet);
    else record('reload',{});
  };
  const kind=(name,settings)=>({name:'test.'+name,info:settings,...settings,evolve:(_,next)=>kind(name,{...settings,...next})});
  const plugin=()=>({thing:kind,workspace:kind,mark:(name,schema,fallback,options)=>{
    try{
      const mark=api.defineMark('test.'+name,schema,fallback,options);
      if(!valid(schema,fallback))record('invalidMark',{name:mark.name,scalar:schema.type,min:schema.min,fallback},null,true);
      return mark;
    }catch(e){
      record('invalidMark',{name:'test.'+name,scalar:schema.type,fallback,...options},null,true);
      throw e;
    }
  }});
  let before=async()=>{},after=()=>{};
  const callbacks=[];
  compile(suites[suite][1],{
    world:async(_,plugins)=>{if(plugins)register(plugins[0].facet);return w;},ThingsStore,Things,DefaultApp,MyMarks,ThingMarks,
    worldWithEngine:async(_,plugins)=>{install(plugins[0].facet);return {w,engine};},
    Summaries:api.Summaries,RowFacts:api.RowFacts,ThingKinds,mock,THINGS:{name:'pi.things'},TestArea:testArea,Board:board,NO_PARENT:'',context:{},assert,ids,console:log,
    withTicks:r=>r.setApp?r:undefined,until,within:identity,eventually:async(fn,p)=>assert.ok(p(await fn())),
    plugin,defineFacet:identity,serveMarks:api.serveMarks,MarkWrites:api.MarkWrites,bool,int,str,obj,opt,defineSummary:identity,
    thingServer:declare,workspaceServer:declare,setRowFacts:(things,k,args)=>things.setFacts({...args,kind:k.name}),
    isChordError:(e,c)=>!!e.code&&(!c||e.code===c),
    beforeEach:fn=>before=fn,afterEach:fn=>after=fn,describe:(_,fn)=>fn(),it:(title,fn)=>callbacks.push({title,fn}),
    ...(suite==='opening'?{w,store,pi,holding,shown:identity,BY:{kind:'plugin',plugin:'test.maker'}}:{})
  },'null');
  assert.equal(callbacks.length,suites[suite][0],suite);
  const {title,fn}=callbacks[index];
  await before();
  try{
    await fn({mock});
    cases.push({title,suite,minted:f.minted,steps:f.steps});
  }catch(error){console.error(title);throw error;}
  finally{mock.restoreAll();await after();}
}
for(const [suite,[count]] of Object.entries(suites))for(let i=0;i<count;i++)await run(suite,i);
const out=new URL('../hashish/testing/testdata/row_settings.json',import.meta.url);
const expected=JSON.stringify({revision,start,cases},null,2)+'\n';
if(mode==='--write')writeFileSync(out,expected);
else assert.ok(readFileSync(out,'utf8')===expected,'Pinned row settings reference differs');
const steps=cases.flatMap(c=>c.steps);
console.log('Row settings |',cases.length,'original cases (8 default app, 2 workspace, 13 marks, 13 facts),',
  steps.length,'steps,',steps.filter(s=>s.refused).length,'refusals');
