// Original Pi listeners and workspace callbacks on a small test host.
// The host supplies in-memory tables, empty list data and subscription
// scheduling. Use the real path invalidation, line and detach methods.
import assert from 'node:assert/strict';
import {readFileSync,writeFileSync} from 'node:fs';
import {compile,source,part,revision,mode,world} from './vroom-people-conformance.mjs';
import {file,api as pi} from './vroom-workspace-rules.mjs';
const lines=source('test/things/workspace-object.test.ts').split('\n');
const section=(a,b)=>lines.slice(a-1,b).join('\n')+'\n';
const fixture=section(116,145)+section(1191,1232)+section(1309,1343)+section(1383,1423)+section(1667,1681);
const method=(s,name)=>part(s,'\t'+name,'\n\t}')+'\n\t}';
const wsrc=file('world');
const code=[
  file('keyed-sets'),part(file('list-watches'),'export class ListWatches'),
  part(file('access-rules'),'export function partyKeysOf(','\n}')+'\n}',
  part(file('presence-paths'),'const NONE:'),part(file('line-infos'),'export class LineInfos'),
  part(file('world-views'),'export class ViewHold','/** A view\'s key among the open views'),
  'class Project {#w;constructor(w,state){this.#w=w;this.state=state;} summaryOf(){return null;} #marksOn(){return {}}',
  method(file('world-view'),'projectChild('),'}',
  'class Engine {open=true;#selections=()=>new Map();#paths;#infos;#watches;#archived=new Set();#context={telemetry:{}};',
  '#pickers=new Map();#newestFirst=new Set();#links=new Set();#linkPeople=new Map();#previews=new Set();#docks=new Map();#dockOf=new Map();',
  '#thingShares=new Map();#everywhere=new Set();#lists=new Set();#holds=new Map();#listsOf=new Map();#shown=new Map();#showing=new Map();',
  '#agentsShown=new Map();#linkExpiries={};#reading(){} #readArchived(){return []} #askArchived(){throw Error("unexpected archive edit")}',
  'listReads(){} #show(){} #expiresNext(){} #fileAt(){} #unfileAt(){} #dropCallerRoles(){}',
  'constructor(paths,infos,watches,rules,views){this.#paths=paths;this.#infos=infos;this.#watches=watches;this.rules=rules;this.views=views;this.pi="pi";}',
  'held(){return {views:this.#lists.size,paths:this.#paths.size,archives:this.#archived.size,holders:this.#holds.size};}',
  ...['async attachView(','async attachChildren(','async attachOnPath(','async attachLine(','async attachArchived(',
    'async attachList(','#fileList<','#detachList(','#hold(','#release(','#resolved('].map(name=>method(wsrc,name)),
  '}',
].join('\n');
const identity=x=>x,none=()=>{},ids=new Proxy({},{get:()=>identity});
const {Engine,Project,ViewHold,LineInfos,PresencePaths,ListWatches,partyKeysOf}=compile(code,{
  NO_PARENT:'',WORLD_PATHS:'world-paths',partyKey:pi.partyKey,asThing:identity,sessionOf:identity,callerKeyOf:pi.partyKey,
  CHILDREN_VIEW:'children',CHILDREN:{},INERT:{kind:'inert'},sorted:identity,ArchivedRowOrder:{},opensWithOf:()=>null,
  rowsSpecOf:(_,s)=>s,RowsSource:class{constructor(spec){this.spec=spec;}start(){return [];}},
},'{Engine,Project,ViewHold,LineInfos,PresencePaths,ListWatches,partyKeysOf}');
const cases=[];
async function run(index){
  const f=await world(),{store,tx,rows,record}=f,root='pi',observer={advance:none,end:none};
  const init={kind:'test.area',private:false,showsThings:true,archivedAt:0,view:'',touchedAt:1700000000000,attention:'none',summary:null};
  tx.put('workspaces',{...init,workspace:root,path:[root],parent:'',pathText:'pi/',name:'Root'});
  const current=workspace=>tx.get('workspaces',{workspace});
  const who=person=>{const parties={own:pi.partyKey(person),groups:[]};return {...parties,parties};};
  const grants={row:(at,partyKey)=>tx.get('roles',{at,partyKey}),elevated:()=>false};
  const presentAt=(at,p)=>pi.roleAt(p,current(at).path.map(at=>({at,private:false})).reverse(),grants).role!=='none';
  const rules={who,presentAt,seesLine:(s,line)=>presentAt(line.workspace,s),ownAccess:none,holdsWorkspaces:()=>true};
  const caches={workspaces:{get:({workspace})=>current(workspace)},roles:{index:()=>({get:key=>new Set(rows('roles').filter(x=>x.partyKey===key))})},
    elevations:{index:()=>({get:()=>new Set()})}};
  let built=0,n=0;
  const watches=new ListWatches(),infos=new LineInfos(caches,{summaryOf:()=>null},{});
  const paths=new PresencePaths(rules,caches,watches,{telemetry:{metrics:{counter:()=>({add:k=>built+=k})}}});
  const screens=new Map();
  const attach=(_,__,frame,sink,context)=>{
    const path=paths.hold(frame.viewer),projector=new Project(rules,who(frame.viewer));
    const view={get rows(){return rows('workspaces').filter(r=>r.parent===frame.under&&(path.has(r.workspace)||rules.seesLine(who(frame.viewer),r)));},
      projectChild:line=>projector.projectChild(line)};
    const h=new ViewHold(views,sink,view,context);screens.set(h,path);return h;
  };
  const views={attach,attachBuilt:attach,detach:h=>{screens.get(h)?.release();screens.delete(h);},
    held:()=>({views:record('views',{},screens.size)})};
  const engine=new Engine(paths,infos,watches,rules,views);
  const active=new Set();
  let pathViewer;
  for(const [name,what] of Object.entries({attachChildren:'children',attachOnPath:'path',attachLine:'line',
      attachArchived:'archived',attachView:'selection',attachList:'list'})){
    const invoke=engine[name].bind(engine);
    engine[name]=async(...args)=>{
      const handle=++n,s=args[0],at=typeof s==='string'?s:s.workspace;
      // Pi's raw line source is internal. Replay it through the signed
      // caller from the enclosing path attachment in this callback.
      if(what==='path')pathViewer=args[1];
      const viewer=what==='line'?pathViewer:typeof s==='string'?args[1]:s.viewer??s.caller??s.asker;
      const result=await invoke(...args),source=what==='list'?s.list:what;
      const detach=result.detach;
      record('attach',{handle,source,person:viewer.person,workspace:at});
      active.add(handle);
      result.detach=()=>{detach();assert.ok(active.delete(handle));record('detach',{handle});};
      return result;
    };
  }
  const apply=(changes={})=>watches.apply({persons:[],parties:[],lines:[],...changes},
    person=>partyKeysOf(who({kind:'person',person})),at=>current(at).path);
  store.makeWorkspace=async args=>{
    const workspace=f.mint(),parent=current(args.workspace);
    tx.put('workspaces',{...init,workspace,parent:args.workspace,name:args.name,path:[...parent.path,workspace],pathText:parent.pathText+workspace+'/'});
    return record('makeWorkspace',args,workspace);
  };
  const setRole=store.setRole;
  store.setRole=async args=>{const result=await setRole(args);apply({parties:[pi.partyKey(args.party)]});return result;};
  const edit=(op,args,workspace,changes)=>{
    const before={...current(workspace)};
    tx.update('workspaces',{workspace},changes);
    const lines=[{before,after:current(workspace)}];
    apply({lines});infos.apply(lines);
    return record(op,args);
  };
  store.setFacts=async args=>edit('setFacts',args,args.row,{touchedAt:args.touchedAt,attention:args.attention});
  store.renameWorkspace=async args=>edit('renameWorkspace',args,args.workspace,{name:args.name});
  const w={count:()=>record('pathBuilds',{},built),host:{root:async(fn,_,{principal})=>{
    const viewer={kind:'person',person:principal.person};
    let child;
    const children={watch:async()=>{child=await engine.attachChildren({workspace:at,viewer},observer);
      return {start:none,stop:()=>{child.detach();child=undefined;}};},get value(){
        assert.ok(child);
        const list=child.value.map(x=>child.projectChild(x));
        record('facts',{},list.map(({workspace,presence:p})=>[workspace,p.kind,p.touchedAt??0,p.attention??'']));
        return {rows:list};
      }};
    let at;
    try{return await fn({get:async(_,{workspace})=>{
      at=workspace;
      return {children,info:{get value(){return {present:presentAt(at,who(viewer))};}},state:{value:{}}};
    }});}finally{child?.detach();}
  }}};
  const callbacks=[];
  compile(fixture,{assert,w,engine,pi:root,store,context:{},Workspace:{},TestArea:{name:'test.area'},ids,thingsPlugin:{id:identity},
    BY:{kind:'plugin',plugin:'test.maker'},NO_KIND:'',within:identity,until:async(o,p)=>assert.ok(p(o.value)),
    collected:async refs=>record('collected',{},await pi.collected(refs)),it:(title,fn)=>callbacks.push({title,fn})},'null');
  assert.equal(callbacks.length,4);
  const {title,fn}=callbacks[index],line=lines.findIndex(x=>x.includes('it("'+title+'"'))+1;
  assert.equal(line,[1309,1383,1397,1667][index]);
  try{await fn();}catch(e){console.error(line,title);throw e;}
  assert.equal(active.size,0);
  assert.deepEqual(engine.held(),{paths:0,views:0,holders:0,archives:0});
  assert.ok(watches.empty&&screens.size===0);
  record('released',{},true);
  cases.push({line,title,minted:f.minted,steps:f.steps});
}
for(let i=0;i<4;i++)await run(i);
const out=new URL('../hashish/testing/testdata/workspace_observers.json',import.meta.url);
const expected=JSON.stringify({revision,cases},null,2)+'\n';
if(mode==='--write')writeFileSync(out,expected);
else assert.ok(readFileSync(out,'utf8')===expected,'Workspace observer reference differs');
console.log('Workspace observers |',cases.length,'original callbacks,',cases.flatMap(c=>c.steps).length,'steps');
