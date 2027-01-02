// Signed workspace scenarios against the source pin. Pi supplies the tests,
// role decisions, tick closure, placement checks and manual provenance.
// The adapter supplies in-memory tables, picker meetings and delivery.
import {navigation} from './vroom-workspace-navigation.mjs';
import assert from 'node:assert/strict';
import {readFileSync,writeFileSync} from 'node:fs';
import {compile,source,revision,mode,world} from './vroom-people-conformance.mjs';
import {api as pi,invalid,forbidden} from './vroom-workspace-rules.mjs';

const lines=source('test/things/workspace-object.test.ts').split('\n');
const section=(start,end)=>lines.slice(start-1,end).join('\n')+'\n';
const fixture=section(116,145)+section(158,352)+'\n});\n'+section(409,857)+
  section(1191,1308)+section(1374,1381)+section(1425,1665)+'\n});\n'+section(1685,1702);
const identity=x=>x,ids=new Proxy({},{get:()=>identity}),session='test.session',root='pi';
const Workspace={},things={},managed={},needs={},storeKey={},gives={},installed={},none=()=>{};
const labels=['present','request','move','rename','hide','share'];
const cases=[];
const required=check=>{if(!check.allowed)throw Error('missing permission');};
const refused=async(p,code,key)=>assert.rejects(p,e=>(!code||e.code===code)&&(!key||e.details?.message?.key===key));
const until=async(o,p)=>{const x=o.value;assert.ok(p(x));return x;};
const asActor=principal=>principal.kind==='worker'?{worker:principal.session}:{person:principal.person};
const rankKey=party=>pi.partyKey(party);

async function run(index){
  const f=await world(),{tx,rows,record,store}=f;
  const slots=new Map(),invites=new Map();
  let handle=0,live=true,extra=true;
  const row=workspace=>tx.get('workspaces',{workspace});
  const item=thing=>tx.get('things',{thing});
  const location=thing=>tx.get('places',{thing})?.workspace;
  const group=group=>tx.get('groups',{group});
  const reads=Object.fromEntries(['workspaces','things','places','persons','groups'].map(table=>[table,{get:key=>tx.get(table,key)}]));
  const init={name:'Root',parent:'',workspace:root,kind:'pi.things.pi',path:[root],pathText:'pi/',private:false,showsThings:true,view:''};
  tx.put('workspaces',init);
  const guardLevel=pi.partyRungsOf(pi.Guard.placeAtLeast,'Guard');
  const recorded=new Map([[pi.Guard.name,guardLevel]]);
  reads.places.index=name=>{
    assert.equal(name,'ofKind');
    return {get:(at,kind)=>new Set(rows('places').filter(x=>x.workspace===at&&item(x.thing).kind===kind).map(x=>x.thing))};
  };
  const info=name=>name===pi.Defaults.name?pi.Defaults:{name};
  const kinds={overrides:name=>info(name).override===true,lockedSeed:()=>undefined,
    placeAtLeast:kind=>live&&kind===pi.Guard.name?guardLevel:recorded.get(kind),
    tableOf:()=>({rungs:{people:{admin:new Set(['use'])},agents:{admin:new Set(['use'])}}})};
  const access=at=>{
    let above={things:new Map()};
    for(const workspace of row(at).path){
      const listed=rows('places').filter(x=>x.workspace===workspace);
      above=pi.accessHere(above,{workspace,showsThings:row(workspace).showsThings,
        things:new Map(listed.map(x=>[x.thing,item(x.thing).kind])),switches:slots.get(workspace)??new Map()},kinds);
    }
    return above;
  };
  const grants={row:(at,partyKey)=>tx.get('roles',{at,partyKey}),elevated:()=>false};
  const walk=at=>row(at).path.map(x=>({at:x,private:row(x).private})).reverse();
  const who=party=>{
    const groups=party.kind==='person'?[...new Set(f.allMemberships().filter(x=>x.person===party.person).map(x=>'group/'+x.group))]:[];
    const parties={own:rankKey(party),groups};
    return {...parties,parties,audience:party.kind==='agent'?'agents':'people'};
  };
  const roleAt=(p,at)=>pi.roleAt(p,walk(at),grants);
  const roleOn=(p,at,id)=>{
    const home=location(id);
    const result=pi.roleAt(p,pi.homeWalkOf(id,walk(home)),grants);
    const side=pi.thingSideOf(result,[grants.row(id,p.own)].filter(Boolean));
    return pi.thingRole(side,at===home?{kind:'home'}:{kind:'below',through:roleAt(p,at)});
  };
  const asks={reads,who,roleAt,roleOn,accessOf:access,available:(at,id)=>access(at).things.get(id),
    placeAtLeast:kinds.placeAtLeast,offering:identity,
    offers:(p,key)=>rows('workspaces').some(({workspace})=>roleAt(p,workspace).role!=='none'&&roleAt({own:key,groups:[]},workspace).role!=='none')};
  const rights=new pi.Own(asks);
  asks.answer=(at,_,party)=>rights.ownAnswer(at,at,who(party));
  const enforce=check=>{required(check);if(!check.allowed(asks))throw check.refusal();};
  const setSwitch=({workspace,item,shown})=>{
    if(!slots.has(workspace))slots.set(workspace,new Map());
    slots.get(workspace).set(item.thing,shown);
  };
  store.makeWorkspace=async args=>{
    const workspace=f.mint(),parent=args.workspace,above=row(parent);
    const init=args.kind==='test.extra'?{}:await pi.creation.get(args.kind)({thing:workspace,workspace,input:args.input})??{};
    tx.put('workspaces',{workspace,parent,path:[...above.path,workspace],pathText:above.pathText+workspace+'/',
      name:args.name,kind:args.kind,private:init.private??false,showsThings:init.showsThings??true,...pi.opensColumnsOf(init.opensWith??null)});
    if(args.kind===session)await f.roleOps.systemRow(tx,{kind:'own-agents',session:workspace});
    return record('makeWorkspace',args,workspace);
  };
  store.make=async args=>{
    pi.oneHere(reads,args.workspace,info(args.kind));
    const thing=f.mint();
    tx.put('things',{thing,name:args.name,kind:args.kind,view:'',fixed:false,keptBy:''});
    tx.put('places',{thing,workspace:args.workspace});
    return record('make',args,thing);
  };
  store.setArchived=async args=>{
    tx.update('workspaces',args,{archived:args.archived});
    return record('setArchived',args,args.archived?pi.ARCHIVED:pi.LIVE);
  };
  store.renameWorkspace=async args=>{
    tx.update('workspaces',args,{name:args.name});
    return record('renameWorkspace',args);
  };
  store.removeWorkspace=async args=>{
    for(const line of rows('workspaces'))if(line.path.includes(args.workspace))tx.delete('workspaces',line);
    return record('removeWorkspace',args);
  };
  store.setSwitch=async args=>{setSwitch(args);return record('setSwitch',args);};
  store.setPrivate=async args=>{tx.update('workspaces',args,{private:args.private});return record('setPrivate',args);};
  store.unsetRole=async args=>{
    await f.roleOps.remove(tx,args.thing??args.workspace,args.party);
    return record('unsetRole',args);
  };
  store.makeWorkspaceGroup=({name,workspace})=>store.makeGroup({name,managedBy:{kind:'workspace',workspace}});
  const page=(method,fn)=>({page:async args=>({items:record(method,args,fn(args))})});
  const roleData=({party,at,role,source,by})=>({party,at,role,source,by});
  store.roles={at:page('rolesAt',args=>rows('roles').filter(x=>x.at===args.at).map(roleData)),
    ofParty:page('rolesFor',args=>rows('roles').filter(x=>x.partyKey===args.partyKey).map(roleData))};
  store.groups.one=page('group',args=>group(args.group)?[f.allGroups().find(x=>x.group===args.group)]:[]);
  store.things={one:page('thingIds',args=>item(args.thing)?[{thing:args.thing}]:[])};
  store.workspaces={one:page('workspace',args=>row(args.workspace)?[pi.infoOf(row(args.workspace))]:[]),
    children:{page:async()=>({items:[init]})}};
  store.answerOf=async args=>{
    const {workspace,thing,callerKey}=args,p=who(callerKey);
    const own=thing===workspace;
    const ticks=own?asks.answer(workspace,thing,callerKey)?.ticks??[]:
      (item(thing).kind==='test.renamer'&&roleOn(p,workspace,thing).role==='admin'?['rename']:[]);
    return {ticks:record('answer',args,ticks)};
  };
  const list=(p,workspace,kind)=>{
    const viewer=who(p),mine=asks.answer(workspace,workspace,p);
    const here={workspace,who:viewer,own:mine,access:access(workspace)};
    const read={rules:asks,c:reads,kinds:()=>kinds},result=[];
    for(const {thing,kind:name} of rows('things')){
      if(kind&&kind!==name)continue;
      const open=here.access.things.has(thing)&&roleOn(viewer,workspace,thing).role!=='none';
      if(!open&&pi.bareAt(read,here,thing,{})===undefined)continue;
      result.push({thing,hidden:!here.access.things.has(thing),places:pi.placesHere(read,here,name),letIn:open});
    }
    return result;
  };

  const edit=async(principal,workspace,name,args)=>{
    const caller=pi.actorOfPrincipal(principal),source=pi.sourceOfPrincipal(principal);
    const {thing,from,party}=args;
    const tag=Object.keys(pi.methods).find(k=>pi.methods[k].gives.includes(name));
    assert.ok(tag,name);
    enforce(pi.tickCheck(workspace,tag,caller));
    if(['hideThing','moveThing','removeThing'].includes(name)){
      const candidate=()=>name==='hideThing'?pi.comesDownTo(asks,workspace,thing):pi.livesAt(reads,from??workspace,thing);
      enforce(pi.placeCheck(workspace,thing,caller,candidate));
    }
    switch(name){
      case 'hideThing': {
        const change={workspace,item:{kind:'thing',thing},shown:args.shown};
        pi.switchRefusal(asks,change,{gates:new Map(),locked:new Map()});
        setSwitch(change);break;
      }
      case 'removeThing':
        pi.removeRefusal(reads,{workspace,thing},caller);
        for(const table of ['things','places'])tx.delete(table,{thing});
        break;
      case 'moveThing':
        pi.livesHereRefusal(reads,from,thing);
        enforce(pi.moveCheck({workspace,thing,from},caller));
        pi.oneHere(reads,workspace,info(item(thing).kind));
        tx.update('places',{thing},{workspace});break;
      case 'removeWorkspace':
        if(row(args.workspace)?.parent!==workspace)throw invalid('',name,{message:{key:'notWorkspaceBelow'}});
        tx.delete('workspaces',args);break;
      case 'setView':case 'renameThing':
        pi.livesHereRefusal(reads,workspace,thing);
        tx.update('things',{thing},name==='setView'?{view:args.view??''}:{name:args.name});break;
      case 'setName':tx.update('workspaces',{workspace},{name:args.name});break;
      case 'setPrivate':tx.update('workspaces',{workspace},{private:args.private});break;
      case 'setShowsThings':tx.update('workspaces',{workspace},{showsThings:args.shown});break;
      case 'makeGroup':
        return f.personOps.makeGroup(tx,{name:args.name,managedBy:{kind:'workspace',workspace}});
      case 'setRole':case 'unsetRole':{
        enforce(pi.shareCheck({workspace,thing},caller));
        enforce(pi.offerCheck({workspace,caller,party}));
        pi.roleRowRefusal(reads,thing?{kind:'thing',thing}:{kind:'workspace',workspace},party);
        const at=thing??workspace;
        if(name==='unsetRole')return f.roleOps.remove(tx,at,party);
        return f.roleOps.put(tx,{at,party,role:args.role,extras:[],source,by:caller});
      }
      case 'invite': {
        enforce(pi.shareCheck({workspace,thing:args.target?.thing},caller));
        const invite=f.mint();invites.set(invite,workspace);
        return {invite,fragment:true};
      }
      case 'revokeInvite':
        assert.equal(invites.get(args.invite),workspace);invites.delete(args.invite);break;
      default:throw Error('unhandled workspace edit '+name);
    }
    return null;
  };
  const holding=async(principal,workspace,fn)=>{
    const p=pi.actorOfPrincipal(principal),id=++handle;
    const actor=asActor(principal),request={id,workspace,...actor};
    const mine=()=>asks.answer(workspace,workspace,p);
    const admission=pi.admitWorkspace({workspace},principal,{
      get:()=>({answers:{[workspace]:mine()},onPath:false}),derive:(values,fn)=>fn(values),
    });
    record('hold',request,!!admission,!admission);
    if(!admission)throw forbidden('not given');
    const sample=()=>{
      const ticks=mine().ticks;
      const state=Object.fromEntries(labels.map(key=>[key,ticks.includes(key)]));
      record('rights',{id},{role:roleAt(who(p),workspace).role,...state});
      return ticks;
    };
    const ref=new Proxy({
      info:{get value(){return record('info',{id},pi.presentInfo(workspace,pi.infoOf(row(workspace))));}},
      state:{get value(){return sample();}},
      get granted(){const ticks=sample();return new Set(ticks.flatMap(k=>[k,...pi.methods[k].gives]));},
    },{get(target,key){
      if(key in target)return target[key];
      const permission=Object.keys(pi.methods).find(k=>pi.methods[k].gives.includes(key));
      if(!permission||!sample().includes(permission))return;
      return async args=>{
        const op={id,name:key,args};
        try{
          const answer=await edit(principal,workspace,key,args);
          record('edit',op,answer);
          return key==='invite'?{url:'#fixture',invite:answer.invite}:answer;
        }catch(e){
          if(!['invalid','forbidden'].includes(e.code))throw e;
          record('edit',op,e.code+'/'+(e.details?.message?.key??''),true);throw e;
        }
      };
    }});
    return fn(ref,{});
  };
  const navigate=navigation(f,asks,asActor,k=>['test.session','test.leaf'].includes(k)||k==='test.extra'&&!extra);
  const get=async(type,params,principal)=>{
    if(type===Workspace)return navigate(params.workspace,principal);
    if(type===storeKey)return store;
    if(type===gives){
      const at=params.workspace;
      return {answers:{get value(){return {[at]:asks.answer(at,at,params.callerKey)};}},release:none};
    }
    const {workspace,kind}=params;
    const actor=principal??{kind:'person',person:f.minted[0]};
    const party=pi.actorOfPrincipal(actor);
    const args={...asActor(actor),workspace,kind};
    if(type===needs){
      if(!asks.answer(workspace,workspace,party)){
        record('needs',args,null,true);throw forbidden('not given');
      }
      return {needs:{get value(){return record('needs',args,pi.placeShortfall(asks,who(party),workspace,kind)??null);}},release:none};
    }
    assert.ok(type===managed||type===things);
    if(!asks.answer(workspace,workspace,party)){
      record('list',args,null,true);throw forbidden('not given');
    }
    return {list:{watch:async()=>({value:{rows:record('list',args,list(party,workspace,kind))},stop:none})},release:none};
  };
  const w={close:none,host:{get:(type,params)=>get(type,params),
    root:(fn,_,opts)=>fn({get:(type,params)=>get(type,params,opts?.principal)})},
    reload:async(plugin,_,facet)=>{
      if(plugin==='extra'){extra=facet;record('extra',{live:extra});return;}
      live=facet===installed;record('catalog',{live});
    },
    rows:table=>{
      if(table==='switches'){
        const data=[...slots].flatMap(([workspace,map])=>[...map].map(([thing,shown])=>({workspace,thing,shown:Number(shown)})));
        return record('switches',{workspaces:rows('workspaces').map(x=>x.workspace)},data);
      }
      if(table==='things')return record('items',{},rows('things').map(({name,thing,view})=>({name,thing,view})));
      if(table==='places')return record('places',{},rows('places'));
      throw Error('unhandled row table '+table);
    }};
  const callbacks=[];
  compile(fixture,{
    Workspace,TestLeaf:{name:'test.leaf'},Extra:{name:'test.extra'},EXTRA_PLUGIN:'extra',extraFacetOf:identity,
    withTicks:(ref,t)=>ref.granted.has(t)?ref:undefined,
    store,w,pi:root,holding,assert,context:{},BY:{kind:'plugin',plugin:'test.maker'},ids,sessionOf:identity,partyKey:rankKey,
    TestArea:{name:'test.area'},TestSession:{name:session},Board:{name:'test.board'},Guard:pi.Guard,Defaults:pi.Defaults,BOARD_PATH:'board',BOARD:{facet:installed},
    eventually:async(fn,p)=>{const v=await fn();assert.ok(p(v));return v;},until,within:identity,refused,collected:pi.collected,NO_PARENT:'',NO_KIND:'',
    ThingsList:things,ManagedThingsList:managed,PlaceNeeds:needs,Gives:gives,ThingsStore:storeKey,HOOKS:[],
    world:async()=>w,testNames:{thing:name=>({name:'test.'+name})},defineFacet:identity,callerKeyOf:identity,
    isChordError:(e,c)=>e.code===c,describe:(_,fn)=>fn(),it:(title,fn)=>callbacks.push({title,fn})
  },'null');
  assert.equal(callbacks.length,38);
  const {title,fn}=callbacks[index];
  const line=lines.findIndex(s=>s.includes('it("'+title+'"')||s.includes("it('"+title.replaceAll("'","\\'")+"'"))+1;
  assert.ok(line>0);
  try{await fn();}catch(error){console.error('Case',line,title);throw error;}
  cases.push({line,title,minted:f.minted,steps:f.steps});
}
for(let i=0;i<38;i++)await run(i);
// Account for the entire pinned file, including the callbacks already
// exercised by the separate settings runner. A new or duplicated case
// must never silently change the amount of outstanding behavior.
const settings=JSON.parse(readFileSync(new URL('../hashish/testing/testdata/row_settings.json',import.meta.url),'utf8'));
assert.equal(settings.revision,revision);
const previous=settings.cases.filter(c=>c.suite==='opening').map(c=>lines.findIndex(s=>s.includes('it("'+c.title+'"'))+1);
const other=[];
for(const [name,size] of [['archive',8],['creation',3],['observers',4]]){
  const data=JSON.parse(readFileSync(new URL('../hashish/testing/testdata/workspace_'+name+'.json',import.meta.url),'utf8'));
  assert.equal(data.revision,revision);
  assert.equal(data.cases.length,size);
  for(const {line,title} of data.cases){
    assert.ok(lines[line-1].includes('it("'+title+'"'));
    other.push(line);
  }
}
const covered=new Set([...previous,...cases.map(c=>c.line),...other]);
assert.equal(covered.size,59);
const all=lines.flatMap((s,i)=>s.trimStart().startsWith('it(')?[i+1]:[]);
assert.equal(all.length,59);
assert.deepEqual([...covered].sort((a,b)=>a-b),all);
const out=new URL('../hashish/testing/testdata/workspace_authority.json',import.meta.url);
const expected=JSON.stringify({revision,cases},null,2)+'\n';
if(mode==='--write')writeFileSync(out,expected);
else assert.ok(readFileSync(out,'utf8')===expected,'Workspace permissions reference differs');
const steps=cases.flatMap(one=>one.steps);
console.log('Workspace permissions |',cases.length,'original callbacks,',steps.length,'steps,',steps.filter(x=>x.refused).length,'refusals');
console.log('Workspace file |',covered.size,'of',all.length,'original callbacks covered across five replays');
