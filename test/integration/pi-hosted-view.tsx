import {createElement,createContext,useContext,useState,useMemo,useInsertionEffect,useRef,useEffect} from 'react';
import {createRoot} from 'react-dom/client';
import {flushSync} from 'react-dom';

const root=createRoot(document.getElementById('root'));
const tests=[],after=[],assert={
  equal(x,y,note='equal'){if(x!==y)throw Error(note+' '+JSON.stringify([x,y]))},
  ok(x,note='expected true'){if(!x)throw Error(note)},
  deepEqual(x,y,note){this.equal(JSON.stringify(x),JSON.stringify(y),note)},
};
const describe=(_,run)=>run(),it=(name,run)=>tests.push({name,run}),afterEach=fn=>after.push(fn);
const waitFor=async fn=>fn();
const context={},Workspace={},ThingPages={},BellKind={name:'bell'},messages={message:s=>s};
const id=x=>x,ids={view:id,kind:id,thing:id,workspace:id};
const plugin=name=>({id:i=>name+'.'+i,view:i=>name+'.'+i,messages:()=>messages});
const defineFacet=run=>run, componentOf=(token,view)=>({token,view});
const componentKey='acme.probe';
let state;
const workspaceView=(_,entry)=>state.view={...entry,nests:entry.nests??true};
const thingPage=(_,kind,entry)=>state.pages.set(kind.name,{value:entry});
const standIn=()=>null,useThing=()=>({kind:'ready'}),useCommand=()=>{};
const useLocate=()=>state.located,useRegistry=()=>state.pages;
const TargetCommandsView=()=>null,InHostedView=({children})=>children;
const HostedView=props=><HostedViewPart {...props}/>;
const NotAvailable=()=><div data-things-not-available="" data-face="unavailable"/>;
const NoView=()=><div data-face="none"/>;
const ErrorLine=({text})=><div data-face="failed" data-error-line="">{text}</div>;
const Settings=({target})=>{
  const Replacement=state.settings;
  return Replacement?<Replacement target={target}/>:<div data-things-settings={target.kind} data-face="settings"/>;
};
const scopes=new WeakMap();
function NamedCommandScope({name,children}) {
  const scope=useMemo(()=>({name}),[name]);
  return <section ref={node=>{if(node)scopes.set(node,scope)}} data-scope={name}>{children}</section>;
}
const commandsAt=node=>node?[{scope:scopes.get(node.closest('section'))}]:[];
const usePageStep=(_,current)=>(piece,how)=>{if(current||how==='push')state.steps.push({how,piece})};
const Updates=createContext(0);
function useViewOrder(target,{where,asked}) {
  useContext(Updates);
  assert.equal(where,'tab');
  if(state.condition)return {kind:state.condition,error:state.error};
  const own=state.own ?? (target.kind==='workspace'?[state.view]:[]);
  const facts={own,views:own,asked,wide:{byKind:new Map(),every:[]}};
  const result=target.kind==='workspace'?orderWorkspace(facts,where):
    target.kind==='thing'?orderThing(facts):orderParty(facts);
  return result.kind==='view'?{kind:'view',shown:{kind:target.kind,entry:result.entry}}:result;
}
function redraw(){flushSync(()=>root.render(<Updates.Provider value={{}}>{state.element}</Updates.Provider>))}
function show(element){state.element=element;redraw()}
async function pageStandIns({components=[],facets=[]}={}) {
  state={errors:[],steps:[],condition:'',pages:new Map(),
    located:{kind:'ready',placement:'here',row:{kind:BellKind.name,letIn:true}},
    settings:components[0]?.view,render:show,close:async()=>show(null),
    frames:{gate(){state.condition='loading'},held:()=>[{}],release(){state.condition='';redraw()}},
    behavior:{setTicks(){state.condition='unavailable';redraw()},
      failHolds(_,text){state.condition='failed';state.error=text;redraw()}},
    screen:{getByTestId:test=>document.querySelector('[data-testid="'+test+'"]'),
      findByRole:async role=>document.querySelector(role)},
    user:{click:async node=>flushSync(()=>node.click())},
  };
  for (const {facet} of facets) facet({},{});
  return state;
}
const Probe=()=> <div data-face="view"/>;
const Part=({readOnly})=> <div data-face="part" data-locked={String(readOnly)}/>;
window.replay=async()=>{
  const checks=[],tabs=[],parts=[];
  for(const {name,run} of tests) {
    try {await run()} catch (err) {throw Error(name+" "+err.message)}
    checks.push(name);
    for(const fn of after)await fn();
    show(null);
  }
  for(const kind of ['workspace','thing','person','group']) {
    for(const mode of ['ready','loading','unavailable','failed','empty','outer']) {
      for(const asked of ['',mode==='ready'?'unknown':componentKey]) {
        await pageStandIns();
        state.own=mode==='empty'?[]:[{id:componentKey,nests:mode!=='outer',component:Probe}];
        if(['loading','unavailable','failed'].includes(mode))state.condition=mode;
        state.error='Unable to open this item.';
        const target={kind,workspace:'lab',...(kind==='workspace'?{}:{[kind]:'item'})};
        show(<HostedViewPart target={target} piece={[]} view={asked||undefined} onPiece={()=>{}}/>);
        const face=document.querySelector('[data-face]')?.dataset.face ?? 'loading';
        tabs.push({kind,mode,asked,face,scope:document.querySelector('section')?.dataset.scope ?? ''});
        show(null);
      }
    }
  }
  for(const placement of ['here','above','hidden','bare','loading','unavailable']) {
    for(const part of ['Status','Settings',componentKey,'unknown']) {
      await pageStandIns();
      state.pages.set(BellKind.name,{value:{settings:Part,status:Part,views:[{id:componentKey,component:Probe}]}});
      if(['loading','unavailable'].includes(placement)) state.located={kind:placement};
      else if(placement==='bare') state.located.row.letIn=false;
      else state.located.placement=placement;
      show(<ThingPart workspace="lab" thing="item" part={part} readOnly/>);
      const node=document.querySelector('[data-face]');
      parts.push({placement,part,face:node?.dataset.face ?? 'empty',locked:node?.dataset.locked==='true'});
      show(null);
    }
  }
  await pageStandIns();
  const renders=[],corrections=[];
  let count=0;
  const page={kind:'app',app:{id:'acme.app',component:()=>{count++;return null}},
    path:[],root:null,focus:null,piece:['bad']};
  for(const current of [false,true,true]) {
    show(<PageViewPart page={page} current={current}/>);
    corrections.push(state.steps.length);
  }
  show(null);
  count=0;
  for(const other of [page,page,{...page,path:[{workspace:'pi'}]}]) {
    show(<PageViewPart page={other} current/>);
    renders.push(count);
  }
  show(null);
  return {checks,tabs,parts,corrections,renders};
};
