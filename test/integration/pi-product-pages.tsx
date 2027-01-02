// Isolate the pinned Pi components in a blank, offline browser. The host
// supplies inert names, synthetic locations and an in-memory address stack.
// Pi supplies the choices, menu order, tile rendering and fallback action.
import React, {useContext,useState,useMemo} from 'react';
import {createRoot} from 'react-dom/client';
import {flushSync} from 'react-dom';

const app = createRoot(document.getElementById('root'));
const t = (key,...args) => key==='appCannotShow' ? args[0]+" can't show "+args[1]+'.' :
  ({openDefault:'Open with its default',orOpenIn:'Or open it in',launch:'Launch',searchApps:'Search apps'})[key];
const useMessages = () => ({t}), useMessageText = () => text=>text;
const Apps = {}, page = {}, messages = {}, styles = {touch:'touch'};
const ShownPage=React.createContext(undefined);
const EmptyState = {Root:'section',Body:'div',Copy:'div',Title:'h2',Actions:'div'};
const Stack = ({gap,align,...props}) => <div {...props}/>;
const Text = ({render,children,...props}) => React.cloneElement(render,props,children);
const Button = ({hierarchy,...props}) => <button {...props}/>;
const Card = Text, ChevronRightIcon = () => null;
const SearchField = ({value,onChange,placeholder}) =>
  <input value={value} placeholder={placeholder} onChange={e=>onChange(e.target.value)} />;
const DESKTOP = {phone:false}, PHONE = {phone:true};
const PI='pi', A='a', N='n', DocumentKind={}, context={};
const ids={view:s=>s,thing:s=>s,workspace:s=>s};
const drawing='roam-test-app.app', launcher='roam-test-tiles.app';
const listed = [
  ['roam-test-app.global','Global'],[drawing,'App'],['roam-test-app.nested','Nested'],
  ['roam-test-home.launcher','Launcher'],['hidden.app','Hidden',false],
];
const tests=[],after=[],assert={
  equal(a,b,note='equal') {if (a!==b) throw Error(note+' '+JSON.stringify([a,b]))},
  ok(value,note='expected true') {if (!value) throw Error(note)},
  deepEqual(a,b,note) {this.equal(JSON.stringify(a),JSON.stringify(b),note)},
};
const describe=(_,run)=>run(),it=(name,run)=>tests.push({name,run}),afterEach=fn=>after.push(fn);
const waitFor=async fn=>fn();
let state;
const useNarrowViewport=()=>state.phone, useRegistry=()=>state.registry;
const useLocate=()=>state.location, useNames=()=>({place:(_,name)=>name});
const useViewOrder=()=>state.pick;
const homePath=(_,app)=>'/?app='+app;
const useLinkHref=()=>href=>state.base+href;
const useLinks=()=>({
  href:(_,dest)=>state.base+'/at/w/'+state.path.split('/').at(-1)+'?app='+dest.app,
  replace:(_,dest)=>{state.action=dest; move(state.path+(dest.kind==='settings'?'/settings':'?view='+dest.view),'replace')},
});
function move(url,kind) {
  state.log.moves.push({kind});
  if(kind==='push') state.trail.push(state.history.url);
  state.history.url=url;
  draw();
}
function draw() {
  const id=new URL(state.history.url,'https://pi.test').searchParams.get('app');
  const target=state.path==='/'?undefined:{kind:state.location.placement};
  const shown={kind:'app',app:{id},target};
  flushSync(()=>app.render(
    <ShownPage.Provider value={shown}>
      {id===launcher?<AppTilesPart/>:id===drawing?<AppCannotShowView target={target} app={id}/>:null}
    </ShownPage.Provider>));
}
function openPage(address,viewport,base='',extra=[]) {
  const path=address.split('?')[0];
  const entries=[...listed,...extra];
  if (address.includes(launcher)) entries.push([launcher,'Tiles']);
  const registry={byId:new Map(entries.map(([id,title,listed=true])=>[id,{value:{id,title,listed,icon:()=>null}}]))};
  state={path,base,registry,history:{url:address},log:{moves:[]},phone:viewport.phone,trail:[],errors:[],
    pick:{kind:'view',shown:{entry:{id:'overview'}}},
    location:{kind:'ready',placement:path.includes('/t/')?'thing':'workspace',row:{name:'Plans'},
      path:[{kind:'workspace',name:'Place'}]},
    close:async()=>flushSync(()=>app.render(null)),
    back(){this.history.url=this.trail.pop();draw()},
    user:{click:async node=>{node.click()}},
  };
  if(!address.includes('?')) state.history.url=path+'?view='+state.pick.shown.entry.id;
  draw();
  return state;
}
const chromeStandIns=async({address,plugins,viewport=DESKTOP})=>openPage(address,viewport,plugins.includes('framing-host')?LINK_BASE:'');
document.addEventListener('click',event=>{
  const a=event.target.closest('a');
  if(!a) return;
  event.preventDefault();
  const href=a.getAttribute('href').slice(state.base.length);
  move(href,'push');
  if(href.startsWith('/at/')) move(state.path+'?'+href.split('?')[1],'replace');
});

window.replay=async()=>{
  const names=[];
  for(const {name,run} of tests) {
    await run();
    names.push(name);
    for(const close of after) await close();
    await state.close();
  }
  const fallbacks=[];
  for(const target of ['workspace','thing','person','group']) {
    for(const pick of ['loading','view','settings','failed','none','unavailable']) {
      for(const ready of [false,true]) {
        openPage('/w/pi/place?app='+drawing,DESKTOP);
        state.pick={...state.pick,kind:pick};
        state.location={...state.location,kind:ready?'ready':'loading',placement:target};
        draw();
        const button=document.querySelector('[data-things-open-default]');
        const tiles=[...document.querySelectorAll('[data-app-tile]')].map(a=>a.dataset.appTile);
        const disabled=button?.disabled;
        button?.click();
        fallbacks.push({target,pick,ready,action:!button?0:disabled?1:state.action?.kind==='view'?2:state.action?.kind==='settings'?3:-1,
          moves:state.log.moves.map(m=>m.kind),tiles});
        await state.close();
      }
    }
  }
  const searches=[];
  for(const count of [0,1,2,3,4,5]) {
    openPage('/?app='+launcher,DESKTOP,'',Array.from({length:count},(_,n)=>['a'+n,'Café '+n]));
    const entries=document.querySelectorAll('[data-app-tile]').length;
    searches.push({entries,search:!!document.querySelector('input')});
    await state.close();
  }
  const matches=[];
  for(const title of ['Café des Arts','Identity.API','Service ０２','Büro Nord','Release','経理']) {
    for(const query of ['','caf ar','ser 02','nor bü','api id','nord','é','理','経','fél','  '])
      matches.push({title,query,match:matchesWords(title,query)});
  }
  return {names,fallbacks,searches,matches,listed,drawing};
};
