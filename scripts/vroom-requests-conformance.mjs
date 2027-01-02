// Run the original suites, including their generated cases and assertions.
// One fresh world per callback makes each saved trace replayable in isolation.
import assert from 'node:assert/strict';
import {readFileSync,writeFileSync} from 'node:fs';
import {compile,part,source,revision,mode,world} from './vroom-people-conformance.mjs';
import {api as pi,invalid,forbidden} from './vroom-workspace-rules.mjs';
import {rules} from './vroom-request-rules-conformance.mjs';
import {Question,plugin,schemas,reference} from './vroom-request-adapter.mjs';

const start=Date.UTC(2025,0,1),cases=[];
const ids=new Proxy({},{get:()=>x=>x});
const Workspace={},RequestInbox={},Request={},RequestOutcomeOf={},Things={},People={},AllPeople={};
const refusalKey=e=>e.details?.message?.key;
const isChordError=(e,code)=>e.code===code;
const refused=(p,code,key)=>assert.rejects(p,e=>(code?e.code===code:!!e.code)&&(!key||refusalKey(e)===key));
const unavailable=()=>Object.assign(Error('restore'),{code:'unavailable',details:{message:{key:'restoreInProgress'}}});

async function run(suite,code,from,index,count){
  const f=await world(),{tx,rows,store,record}=f;
  let now=()=>start,restore=false,tail=Promise.resolve(),before=async()=>{},after=async()=>{};
  const api=reference(f,()=>now()),db=api.tx;
  const root='pi';
  const current=workspace=>tx.get('workspaces',{workspace});
  tx.put('workspaces',{workspace:root,name:'Root',kind:'pi.things.pi',parent:'',path:[root],archivedAt:0,private:false});
  const queue=job=>{const turn=tail.then(job);tail=turn.catch(()=>{});return turn;};
  const observe=(name,args,job)=>queue(async()=>{
    try{return record(name,args,await job());}
    catch(e){
      if(!['forbidden','invalid','unavailable'].includes(e.code))throw e;
      record(name,args,e.code+'/'+(refusalKey(e)??''),true);
      throw e;
    }
  });
  const role=store.setRole;
  store.setRole=args=>queue(()=>role(args));
  store.pi=root;
  store.makeWorkspace=async args=>{
    const workspace=f.mint(),parent=current(args.workspace);
    const init=await pi.creation.get(args.kind)({workspace,input:args.input});
    tx.put('workspaces',{workspace,name:args.name,kind:args.kind,parent:args.workspace,path:[...parent.path,workspace],
      private:init.private??false,archivedAt:0});
    return record('makeWorkspace',args,workspace);
  };
  store.setPrivate=async args=>{tx.update('workspaces',args,{private:args.private});record('setPrivate',args);};
  store.elevate=async args=>{
    tx.put('elevations',{at:args.workspace,partyKey:pi.partyKey(args.party),...args});
    record('elevate',args);
  };
  const departing=async persons=>{
    // Chord enumerates the pre-write membership while collecting a cut.
    // Count all removals before flushing deletes, even in one batch.
    const pending=[];
    await api.requests.departing({...db,delete:(t,q)=>pending.push([t,q])},new Set(),persons);
    for(const [t,q] of pending)db.delete(t,q);
    for(const person of persons){
      tx.delete('persons',{person});
      for(const r of rows('roles'))if(r.party.person===person)tx.delete('roles',r);
    }
  };
  store.deleteEverythingFrom=async args=>{
    const people=rows('persons').filter(r=>r.madeBy.plugin===args.source.plugin).map(r=>r.person);
    await departing(people);record('deleteEverythingFrom',args);
  };
  store.person=async person=>record('person',{person},tx.get('persons',{person})??null)??undefined;
  store.setArchived=async args=>{
    const places=rows('workspaces').filter(r=>r.path.includes(args.workspace));
    if(args.archived)await api.requests.departing(db,new Set(places.map(r=>r.workspace)),[]);
    for(const place of places)tx.update('workspaces',place,{archivedAt:args.archived?now():0});
    return record('setArchived',args,{archived:args.archived});
  };
  store.removeWorkspace=async args=>{
    const cut=rows('workspaces').filter(r=>r.path.includes(args.workspace)).map(r=>r.workspace);
    api.remove(cut);
    for(const workspace of cut)tx.delete('workspaces',{workspace});
    record('removeWorkspace',args);
  };
  const things={
    beginRestore:async()=>{restore=true;record('beginRestore',{});return {restore:'handle'};},
    endRestore:async()=>{restore=false;record('endRestore',{});},
  };
  const raiseAsServer=(_,type,args)=>observe('raiseAsServer',{type:type.name,...args},()=>{
    if(restore)throw unavailable();
    return api.raise({type:type.name,...args});
  });
  let handle=0;
  const observable=get=>({get value(){return get();},watch:async()=>({stop:async()=>{},start:()=>{}})});
  const until=async(obs,check)=>{await tail;const x=obs.value;assert.ok(check(x));return x;};
  function bindWorkspace(principal,workspace){
    const id=++handle,actor=principal.person??principal.session??'';
    const rights=()=>record('rights',{id,workspace,actor,kind:principal.kind},api.rights(workspace,principal));
    const granted={has:name=>rights()[name]};
    const raise=args=>observe('raise',{id,args},()=>{
      if(!api.rights(workspace,principal).request)throw forbidden('workspace');
      if(Object.keys(args).some(k=>!['type','input','why','to','key','lasts'].includes(k)))throw invalid('args','wire');
      return api.raise({...args,workspace,by:{kind:'person',person:principal.person}});
    });
    return {granted,info:observable(rights),state:observable(()=>({kind:'live'})),get raise(){return granted.has('request')?raise:undefined;}};
  }
  function bindRequest(person,request){
    const id=++handle;
    const member=db.get('request-addressees',{person,request});
    record('hold',{id,person,request},!!member,!member);
    if(!member)throw forbidden('member');
    const granted={has:name=>name==='view'||record('grants',{id},api.allowed(request,person))[name]};
    const method=m=>args=>observe(m,{id,args},async()=>{
      if(m==='read')return api.requests.read(db,request,person);
      if(restore)throw unavailable();
      if(m==='answer')return (await api.requests.answer(db,request,person,args.answer)).outcome;
      if(m==='decline')return api.requests.decline(db,request,person,args.why);
      return api.requests.withdraw(db,request,person);
    });
    return {granted,state:observable(()=>({kind:'live'})),read:method('read'),
      get answer(){return granted.has('respond')?method('answer'):undefined;},
      get decline(){return granted.has('respond')?method('decline'):undefined;},
      get withdraw(){return granted.has('withdraw')?method('withdraw'):undefined;}};
  }
  function inbox(person){
    const call=m=>args=>observe(m,{person,args},()=>api.requests[m](db,person,args));
    let before,version=0;
    const revision=observable(()=>{
      const next=api.list('request-addressees').filter(r=>r.person===person).map(r=>r.revision).join(',');
      if(next!==before)version++;
      before=next;
      return String(record('revision',{person},version));
    });
    return {page:call('page'),count:call('count'),revision};
  }
  const host={
    get:async type=>{if(type===People)return {owner:()=>store.machineOwner()};assert.equal(type,Things);return things;},
    root:(fn,_,{principal}={})=>fn({get:async(type,params)=>{
      if(type===RequestInbox)return inbox(principal.person);
      if(type===Workspace)return bindWorkspace(principal,params.workspace);
      if(type===Request)return bindRequest(principal.person,params.request);
      if(type===RequestOutcomeOf)return {outcome:observable(()=>record('outcome',params,api.outcome(params.request)))};
      assert.equal(type,AllPeople);
      return {removePerson:async args=>{await departing([args.person]);record('removePerson',{...args,actor:principal.person});}};
    }}),
  };
  const w={host,close:async()=>{},stop:async()=>{},path:'state',rows:t=>{
    if(t==='persons')return rows(t);
    return record('emptyTable',{table:t},api.list(t));
  }};
  const setup=async(_,facets=[],options={})=>{
    for(const p of facets)if(p?.facet)p.facet({},api.forms);
    if(options.at){record('reopen',{now:now()});await api.expire();}
    return w;
  };
  const callbacks=[];
  compile(part(code,from),{...rules,...schemas,plugin,assert,ids,Question,RequestInbox,Workspace,Request,Things,People,AllPeople,
    RequestOutcomeOf,NO_TIME:0,TestArea:{name:'test.area'},TestSession:{name:'test.session'},Board:{name:'test.board'},
    raiseAsServer,world:setup,context:{},thingsStore:async()=>store,isChordError,refused,refusalKey,sessionOf:x=>x,
    withTicks:(ref,...names)=>names.every(x=>ref.granted.has(x))?ref:undefined,
    until,within:x=>x,defineFacet:x=>x,personsRemovedStub:()=>({plugin:{}}),
    serveRequestTypes:(map,forms)=>forms.forEach(value=>map.set(value.name,{value})),
    describe:(_,fn)=>fn(),it:(title,fn)=>callbacks.push({title,fn}),before:fn=>{before=fn;},after:fn=>{after=fn;},
  },'null');
  assert.equal(callbacks.length,count);
  const {title,fn}=callbacks[index];
  const line=code.split('\n').findIndex(x=>x.includes('it("'+title+'"')||title.startsWith('treats a system Admin')&&x.includes('it(`treats a system Admin'))+1;
  assert.ok(line,title);
  try{
    await before();
    await fn({after:()=>{},mock:{method:(object,key,fn)=>{assert.equal(object,Date);assert.equal(key,'now');now=fn;}}});
    await tail;await after();
  }catch(e){console.error(suite,line,title);throw e;}
  cases.push({suite,line,title,forms:[...api.forms.keys()].filter(n=>n!==Question.name),minted:f.minted,steps:f.steps});
}
for(const [name,from,count] of [['workspace','const BY =',5],['raise','const by =',12],['answer','const BY =',5],['lifecycle','const source =',13]]){
  const suite='request-'+name,code=source('test/things/'+suite+'.test.ts');
  for(let i=0;i<count;i++)await run(suite,code,from,i,count);
}
const out=new URL('../hashish/testing/testdata/requests.json',import.meta.url);
const expected=JSON.stringify({revision,start,cases},null,2)+'\n';
if(mode==='--write')writeFileSync(out,expected);else assert.equal(readFileSync(out,'utf8'),expected);
const steps=cases.flatMap(c=>c.steps);
console.log('Requests',revision,cases.length,'callbacks',steps.length,'steps',steps.filter(s=>s.refused).length,'refusals');
