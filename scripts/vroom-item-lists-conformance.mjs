// Original Pi callbacks and decision functions, with local in-memory
// tables, subscriptions and element hosts. V replays the signed requests
// against Chord and reports its own rebuild and patch counts.
import {execFileSync} from 'node:child_process';
import {mock} from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync,writeFileSync} from 'node:fs';
import {source,compile,part,mode,revision} from './vroom-people-conformance.mjs';
import {api as pi,file} from './vroom-workspace-rules.mjs';
import {fixtures,body,Pi} from './vroom-creation-rules.mjs';
import {listWorld,api,original,path,Kit,Sealed,TestRoom,TestCrew,WorkspaceKinds,ThingsStore,ThingsList,ManagedThingsList,ids,identity} from './vroom-list-world.mjs';

const cases=[];
const lines=[161,198,207,241,282,300,326,342,355,374,404,425,444,819,838,852,1339,1531,1577,1603,1746,1788];
const callbacks=[
  part(original,'const BY:',"describe(\"a workspace's people"),
  part(original,"describe(\"a computed list's upkeep\"",'\t// Astra 12, step 2 round 1:')+'});',
  part(original,"describe(\"a computed source's routes\"",'\t// Astra, round 6, item 10:')+'});',
  part(original,"describe(\"a hidden thing's row\"", 'describe("Share on a thing whose ticks'),
  part(original,"describe(\"Share's answers from the World\"",'\tit("says who Private would stop')+'});',
].join('\n');
async function run(index){
  const {f,store,record,c,listRead,asks,who,pathOf,home,prep}=await listWorld();
  const held=new Map();
  let count=0,full=0,patch=0;
  const worldOrder=ThingRowOrder.compare;
  const project=({thing,name,kind,from,view,level,hidden,letIn,available,fixed,shares,ticks,places})=>
    ({thing,name,kind,from:from??'',view:view??'',level,hidden,letIn,available,fixed:!!fixed,shares,ticks,places});
  const location=answer=>answer.kind==='denied'?{placement:'denied',path:[],rows:[],page:[]}:
    {placement:answer.placement,path:answer.path.map(({workspace,kind,name,present})=>({workspace,kind,name,present})),
      rows:[project(answer.row)],page:[answer.row.thing]};
  const locate=(r,source)=>{
    const found=api.locatedOf(r,source);
    record('locate',source,location(found.value));
    return found;
  };
  const engine={c,listReads:()=>listRead,attachValue:async(source,sink)=>{
    const id=++count;
    const value=api.locatedOf(listRead,source).value;
    const target=api.targetOf(source);
    held.set(id,{source,sink,target,value});
    record('watchLocation',{id,...source},location(value));
    return {detach(){held.delete(id);record('release',{id});}};
  }};
  const listing=(rows,route)=>({rows:rows.map(project),page:[...rows].sort(pageOrder).map(x=>x.thing),route});
  const open=(List,params,caller,close)=>{
    const {workspace,kind,from}=params;
    const at=workspace||'pi',management=List===ManagedThingsList;
    assert.ok(management||List===ThingsList);
    const id=++count,args={id,workspace,kind,from,management,caller};
    if(!asks.presentAt(at,who(caller))){
      record('watchItems',args,'denied',true);throw Error('not present');
    }
    const make=()=> (management?api.managedList:api.thingsList)(listRead,at,caller,params);
    const built=make();
    const list={watch:async()=>({start(){}}),value:{rows:built.rows.sort(worldOrder)}};
    held.set(id,{at,list,built,make});
    full++;
    record('watchItems',args,listing(list.value.rows,'full'));
    close.push(()=>{held.delete(id);record('release',{id});});
    return {list};
  };
  // The stand-in host delivers a commit synchronously. Recompute with
  // Pi's rowOf on rename and with its complete reader on scope changes.
  for(const method of ['make','setRole','unsetRole','move','remove','rename','setSwitch']){
    const write=store[method];
    store[method]=async args=>{
      const result=await write(args);
      for(const [id,h] of held){
        if(h.source){
          const hit=h.target.keys.includes(args.thing);
          if(hit){
            h.value=api.locatedOf(listRead,h.source).value;
            patch++;h.sink.advance();
          }
          record('readLocation',{id},{...location(h.value),route:hit?'patch':'cached'});
          continue;
        }
        let route='cached';
        if(method==='rename'&&pathOf(h.at).includes(home(args.thing))){
          const row=h.built.rowOf(args.thing);
          const rows=h.list.value.rows.filter(x=>x.thing!==args.thing);
          if(row)rows.push(row);
          h.list.value={rows:rows.sort(worldOrder)};
          patch++;route='patch';
        }else if(method!=='rename'&&(pathOf(h.at).includes(args.workspace)||pathOf(h.at).includes(args.from))){
          h.built=h.make();h.list.value={rows:h.built.rows.sort(worldOrder)};
          full++;route='full';
        }
        record('readItems',{id},listing(h.list.value.rows,route));
      }
      return result;
    };
  }
  const host={get:async()=>store,registry:async()=>({value:prep}),
    root:async(fn,_,{principal})=>{
      const close=[];
      try{return await fn({get:async(list,params)=>open(list,params,pi.actorOfPrincipal(principal),close)});}
      finally{for(const release of close)release();}
    }};
  const w={host,count:key=>key==='world-lists'?full:patch,close:async()=>assert.equal(held.size,0)};
  let setup,finish;
  const tests=[];
  const pageOrder=compile(callbacks,{...fixtures,Kit,Sealed,TestRoom,TestCrew,WorkspaceKinds,ThingsStore,
    ThingsList,ManagedThingsList,ThingRowOrder,NO_PARENT:'',NO_KIND:'',PI_WORKSPACE:'',NOT_ASKED:{thing:'',person:'',group:'',under:''},
    context:{},ids,within:identity,FIXED_FACET:{},thingsPlugin:{id:identity},compareNames:api.compareNames,
    sourceKey:identity,partyKey:pi.partyKey,locatedOf:locate,locatedThing:api.locatedThing,
    assert,describe:(_,fn)=>fn(),it:(title,fn)=>tests.push({title,fn}),beforeEach:fn=>setup=fn,afterEach:fn=>finish=fn,
    until:async(obs,check)=>{assert.ok(check(obs.value));return obs.value;},
    worldWithEngine:async()=>({w,engine})},'pageOrder');
  assert.equal(tests.length,lines.length);
  const {title,fn}=tests[index],line=lines[index];
  assert.ok(original.split('\n')[line-1].includes(JSON.stringify(title)));
  try{await setup();await fn({mock});}
  catch(e){console.error('Callback',line,title);throw e;}
  finally{mock.restoreAll();await finish();}
  cases.push({file:path,line,title,minted:f.minted,steps:f.steps});
}
const chordOrder=execFileSync('git',['--no-replace-objects','-C',process.argv[2],'cat-file','blob',
  revision+':packages/chord/src/contracts/ordered.ts'],{encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}});
const ThingRowOrder=compile([
  body(chordOrder,'export function compareRows('),body(chordOrder,'function compareValues('),
  'function ordered(_,options){return {compare:(a,b)=>compareRows({direction:"asc",...options},a,b)}}',
  part(file('lists'),'export const ThingRowOrder =','export const ManagedRowOrder ='),
].join('\n'),{ThingListRow:{}},'ThingRowOrder');
for(let i=0;i<lines.length;i++)await run(i);

// Run the original component and its four assertions. Only JSX element
// creation, the DOM, hooks and the authorized names table are stand-ins.
async function fromLabels(){
  const root='plugins/things/',path=root+'test/from-label.stand-ins.test.tsx';
  const component=source(root+'from-label.tsx'),labels=source(root+'page-messages.ts');
  const places=source(root+'test/things-stand-ins.tsx');
  const idsOf=compile(['PI','TEAM','PLACE'].map(n=>part(places,'export const '+n+' =',';')+';').join('\n'),
    {ids},'{PI,TEAM,PLACE}');
  const locales=compile('const dictionary={'+part(labels,'setHere:','// An override thing')+'};',{},'dictionary');
  let element,allowed;
  const jsx=part(component,'export function FromLabel(')
    .replace(/<FromLine above(=\{false\})?>\{(.+?)\}<\/FromLine>/g,
      (_,here,words)=>'FromLine({above:'+(!here)+',children:'+words+'})')
    .replace(/<Text className=\{styles.from\} data-things-from=\{(.+?)\} render=\{<span \/>\}>\s*\{children\}\s*<\/Text>/,
      '({marker:$1,textContent:children})');
  const render=compile(jsx,{
    page:{},useMessages:()=>({t:(key,...args)=>typeof locales[key]==='string'?locales[key]:locales[key](...args)}),
    useCallback:identity,useNames:()=>({place:(kind,name)=>kind===Pi.name?'Global':name}),
    useTargetNames:({workspaces})=>({workspaces:new Map(workspaces.filter(k=>allowed.has(k)).map(k=>[k,allowed.get(k)]))}),
  },'FromLabel');
  const tests=[],results=[];
  let finish;
  compile(part(source(path),'const elsewhere ='),{...idsOf,ids,assert,context:{},waitFor:fn=>fn(),
    document:{querySelector:selector=>selector==='[data-things-from="'+element.marker+'"]'?element:null},
    afterEach:fn=>finish=fn,describe:(_,fn)=>fn(),it:(title,fn)=>tests.push({title,fn}),
    thingsProbe:async(name,params,{tree})=>{
      assert.equal(name,'from');
      const from=params.from??null;
      allowed=new Map([tree,...tree.children.filter(x=>!x.private&&x.ticks!=='none')].map(x=>[x.workspace,x]));
      element=render({from});
      results.push({from:from??'',marker:element.marker,text:element.textContent});
      return {errors:[],close:async()=>{}};
    }},'null');
  assert.equal(tests.length,4);
  for(const {fn} of tests)try{await fn();}finally{await finish();}
  return results;
}
const labels=await fromLabels();
const out=new URL('../hashish/testing/testdata/item_lists.json',import.meta.url);
const expected=JSON.stringify({revision,cases,labels},null,2)+'\n';
if(mode==='--write')writeFileSync(out,expected);
else assert.equal(readFileSync(out,'utf8'),expected,'Item list trace changed');
const steps=cases.flatMap(c=>c.steps);
console.log('Item lists',cases.length,'callbacks',steps.length,'steps',steps.filter(s=>s.refused).length,
  'refusals',labels.length,'FromLabel assertions');
