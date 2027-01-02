import {memo,useState,useEffect,useLayoutEffect,useMemo,useCallback,useRef,createContext,useContext} from 'react';
import {createRoot} from 'react-dom/client';
import {flushSync} from 'react-dom';

// Synthetic directory and widget host. The list, groups, row permissions,
// management controls, sheets and app selection come from pinned Pi code.
const root=createRoot(document.querySelector('#root')),Read=createContext(0),tests=[];
const q=s=>document.querySelector(s),all=s=>[...document.querySelectorAll(s)],id=x=>x,none=()=>null;
const assert={
  equal(a,b,why='equal'){if(a!==b)throw Error(why+' '+JSON.stringify([a,b]))},
  ok(a,why='expected true'){if(!a)throw Error(why)},match(x,r){this.ok(r.test(x),x)},
  deepEqual(a,b,why){this.equal(JSON.stringify(a),JSON.stringify(b),why)}
};
const tick=()=>new Promise(resolve=>setTimeout(resolve,1));
async function waitFor(f){for(let i=0;i<100;i++){try{return await f()}catch{await tick()}}return f()}
let suite={before:[],after:[]},state;
function describe(name,options,body){
  const old=suite;suite={before:[...old.before],after:[...old.after]};(body??options)();suite=old
}
const it=(name,run)=>tests.push({...suite,name,run}),beforeEach=f=>suite.before.push(f),afterEach=f=>suite.after.push(f);
const context={},PHONE={phone:true},DESKTOP={phone:false},BROWSER_SKIP=false;
const ids={person:id,kind:id,workspace:id,thing:id,view:id},PI='pi',TEAM='team',PLACE='rm.place',FACE='[data-things-workspace-settings]';
const BellKind={name:'lab.bell'},DocumentKind={name:'lab.document'},AgentsFilesKind={name:'lab.agents'};
const Workspace={},WorkspacePages={},ThingPages={},Apps={},PiSettings={},ThingKindsView={},INFO={},THINGS_PROBE={};
const styles={},NAME_MAX=200,formatNumber=String,formatTime=String;
const thingsPlugin={messages:({en})=>({en,message:(k,...args)=>typeof en[k]==='function'?en[k](...args):en[k]})};
const messages={en:{close:'Close',renameFailed:id}};
const useMessages=({en})=>({t:(k,...args)=>typeof en[k]==='function'?en[k](...args):en[k]});
const useMessageText=()=>id,LockIcon=none,AddIcon=none,ArchiveIcon=none,DeleteIcon=none,EditIcon=none,
  ChevronRightIcon=none,MoveUpIcon=none,VisibilityOffIcon=none,CloseIcon=none,ExpandLessIcon=none,ExpandMoreIcon=none;
const read=()=>{useContext(Read);return state};
const account=({children})=>children,RowHeading=account,RowNote=account,CommandScopeProvider=account;
const AccountRows=none,ShareRows=none,SettingsUp=none,AddThing=none,MoveDialog=none;
const AllPeopleRow=()=> <i data-things-all-people-open=""/>,AllGroupsRow=()=> <i data-things-all-groups-open=""/>,
  AllLinksRow=()=> <i data-things-all-links-open=""/>;
const Button=({density,semantic,hierarchy,...props})=><button {...props}/>,IconButton=Button;
const RowList=({data,children})=><ul {...data}>{children}</ul>;
const Label=({label,description})=><span>{label}{description}</span>;
function Item({as,data,expanded,depth,more,children,onClick,disabled}){
  return <li><button {...data} onClick={onClick} disabled={disabled} aria-expanded={expanded}
    style={{'--row-depth':depth}}>{children}</button>
    {more?<button {...more.data} aria-label={more.label} onClick={more.onChoose}/>:null}</li>
}
const ActionRow=({data,onChoose,label,disabled})=><Item data={data} onClick={onChoose} disabled={disabled}>{label}</Item>;
const ValueRow=({data,onChoose,label,description,control})=>onChoose?<ActionRow data={data} label={label} onChoose={onChoose}/>:
  <li {...data}>{label}{description}{control}</li>;
const SwitchRow=({data,checked,onChange,disabled})=><button {...data} aria-checked={checked} disabled={disabled} onClick={()=>onChange(!checked)}/>;
function PickRow({data,options,value,onPick}){
  const [open,set]=useState(false),label=options.find(o=>o.value===value)?.label;
  useEffect(()=>{const key=e=>{if(e.key==='Escape')set(false)};document.addEventListener('keydown',key);
    return ()=>document.removeEventListener('keydown',key)},[]);
  return <div {...data}>{onPick?<button role="combobox" onClick={()=>set(!open)}>{label}</button>:label}
    {open&&options.map(o=><button key={o.value} data-pick-option={o.value} onClick={()=>{set(false);onPick(o.value)}}>{o.label}</button>)}</div>
}
const PageHeader=({title})=><header data-things-head="">{title}</header>;
function PlaceName({workspace}){
  const {data,can}=useWorkspace(workspace).held;
  return can.rename?<button data-things-rename-open="">{data.info.name}</button>:<span data-things-name="">{data.info.name}</span>
}
const ErrorLine=({text})=>text?<p role="alert">{text}</p>:null;
const Layer=createContext(null),Modal={Root:({children,onOpenChange})=><Layer.Provider value={onOpenChange}>{children}</Layer.Provider>,
  Portal:account,Backdrop:none,Viewport:account,Title:'h2',Popup:({children,...props})=>
    <div role="dialog" {...Object.fromEntries(Object.entries(props).filter(([k])=>k.startsWith('data-')))}>{children}</div>};
const Drawer={...Modal,VirtualKeyboardProvider:account};
const useOverlayCommandScope=()=>({}),useDialog=close=>({open:true,sheet:{close}});
const RowSheet=p=><RowSheetView {...p}/>,HereRows=p=><HereRowsView {...p}/>;
const withAbortSignal=abortSignal=>({abortSignal}),SETTINGS={kind:'settings'};
const useWatch=id,useKindsData=()=>({kinds:read().kinds}),useLockedSeeds=()=>read().locks;
const PageRoot={},testApp={},DefaultApp={},NO_READ=[],UNAVAILABLE={kind:'unavailable'},guests=[];
const PageCurrent=account,NamedCommandScope=account,NotAvailable=()=> <div data-things-not-available=""/>;
const useAskedThingHold=none,useCarriedHeld=none,useAskedWorkspaceRead=none,useHostedRoute=none,usePageStep=none;
const wasShownAt=()=>false,useViewOrder=()=>({kind:'none'}),useRoute=()=>routeOf(read().address);
function GuestPage(){
  const choice=useDecided();
  useLayoutEffect(()=>{
    if(choice.kind==='replace'){state.address=choice.path;queueMicrotask(()=>state.refresh())}
    if(choice.kind==='shown'){
      const route=routeOf(state.address);
      guests.push({initial:state.first,final:state.address,kind:choice.shown.kind,
        present:state.places.get(route.target.workspace).info.present,
        rows:state.path(route.target.workspace).map(({info})=>({workspace:info.workspace,app:info.opensWith?.app??''})),
        app:choice.shown.app?.id??'',root:choice.shown.root??''})
    }
  },[choice]);
  return choice.kind==='shown'?<PageViewPart current page={choice.shown}/>:null
}
const useHeld=()=>({kind:'ready',held:{data:{kinds:read().kinds}}}),useMe=()=>read().me;
const useNarrowViewport=()=>read().viewport.phone,useKindIcon=()=>()=>none;
const useViewChoices=()=>read().views.map(view=>({kind:'view',view,title:view}));
function useRegistry(token){
  const s=read();if(token===PageRoot)return GuestPage;if(token===Apps)return s.apps;
  if(token===PiSettings)return [];
  return token===WorkspacePages?s.pages:s.things
}
const useNames=()=>read().names,useOpenThing=()=>read().go;
const useKindGrouping=()=>read().grouping;
function useLocate(t){const s=read();return t&&s.places.get(t.workspace)?.info.present?{kind:'ready',placement:'workspace',path:s.path(t.workspace).map(x=>x.info)}:UNAVAILABLE}
function useLinks(){const s=read();return {open:(t,to)=>s.go(t.workspace,t.thing,to)}}
function useWorkspace(w){
  const s=read(),place=s.places.get(w);
  useLayoutEffect(()=>{if(!place)return;place.refs++;return ()=>{place.refs--}},[place]);
  return place?{kind:'ready',held:{data:{info:place.info},can:place.can,hold:place}}:{kind:'unavailable'}
}
function useManagedThings(w,filter){
  const s=read();return {kind:'ready',rows:s.path(w).flatMap(p=>
    filter?.from==='here'&&p.info.workspace!==w?[]:p.items.map(r=>({...r,from:p.info.workspace===w?null:p.info.workspace})))}
}
function useAction(binding){
  const running=useRef(false),[pending,set]=useState(false),[error,fail]=useState(undefined);
  const run=async f=>{
    if(running.current)return {kind:'busy'};
    running.current=true;set(true);fail(undefined);
    const owner=binding?.hold;if(owner)owner.calls++;
    try{await f(context);return {kind:'done'}}
    catch(e){fail(e.message);return {kind:'failed'}}
    finally{if(owner)owner.calls--;running.current=false;set(false)}
  };
  return {pending,error,run,overlap:f=>f(context)}
}
function heldProbe(host){
  return {get lingering(){return [...host.places.values()].filter(x=>x.refs===0).length},
    drain(){for(const [w,v] of host.places)if(v.refs===0&&v.calls===0)host.places.delete(w)},
    state:(_,q)=>host.places.has(q.workspace)?'live':undefined}
}
const known={'lab.bell':'Bell','lab.document':'Document','lab.agents':'Agents'};
function pageStandIns({tree,address,answers,viewport=DESKTOP,person=true,owner=false,views=[],apps=[],limits,titles={},kinds={},heading={},locks=new Set}){
  const registry=new Map((address?testApps:apps).map(a=>[a.id,{value:{...a,component:({root})=><i data-app={a.id} data-root={root}/>}}]));
  const s=state={first:address,address,tree,viewport,views,apps:{byId:registry},pages:new Map,things:new Map,places:new Map,locks,
    me:person?{kind:'person',owner}:{kind:'worker'},kinds:{'lab.agents':{override:true},...kinds},log:{moves:[],calls:[]},errors:[],rev:0,
    path(w){const p=s.places.get(w);return !p?[]:[...s.path(p.info.parent),p]},
    names:{kind:k=>titles[k]??known[k]??'A thing',place:(k,n)=>k==='pi.things.pi'?'Global':n,thing:(k,n)=>n||s.names.kind(k)},
    go(w,id,to){s.address='/w/'+w+(id?'/t/'+id:'')+(to?.kind==='settings'?'/settings':'');s.log.moves.push({kind:'push',to:s.address})},
    behavior:{setThings(w,items){load(s.places.get(w),items);s.refresh()},setTicks(w,ticks){grants(s.places.get(w),ticks);s.refresh()}},
    refresh(){if(s.node)flushSync(()=>root.render(<Read.Provider value={++s.rev}>{s.node}</Read.Provider>))},
    render(node){s.node=node;s.refresh()},
    async close(){flushSync(()=>root.render(null));s.node=null;await tick()},
    screen:{getByRole:(_,o)=>all('button').find(x=>x.getAttribute('aria-label')===o.name)},
    user:{async click(el){assert.ok(el,'missing control');flushSync(()=>el.click());await tick()}}
  };
  s.host=s;
  s.grouping=kindGrouping({kinds:s.kinds,kindTitle:s.names.kind,kindIcon:()=>none,text:id,headingOf:k=>heading[k]});
  function grants(p,rights){
    const call=method=>async args=>{
      const event={method,args,workspace:p.info.workspace};s.log.calls.push(event);
      await answers?.(event);
      if(method==='removeWorkspace')s.places.delete(args.workspace);
      if(method==='setOpensWith')p.info={...p.info,opensWith:args.opensWith};
      if(method==='setShowsThings')p.info={...p.info,showsThings:args.shown};
      s.refresh()
    };
    const offered={
      present:{makes:p.makes},rename:{setOpensWith:call('setOpensWith'),renameThing:call('renameThing')},
      hide:{hideThing:call('hideThing'),setShowsThings:call('setShowsThings')},
      move:{hold:p,archiveWorkspace:call('archiveWorkspace'),removeWorkspace:call('removeWorkspace'),removeThing:call('removeThing')},
      share:{},make:{}
    };
    p.can=Object.fromEntries(Object.entries(offered).filter(([k])=>k==='present'||!rights||rights.includes(k)))
  }
  function load(p,items){
    p.items=items.map(i=>({letIn:!!i.ticks?.length,places:true,blocked:null,kept:null,fixed:false,hidden:false,shares:true,view:null,...i}));
  }
  function add(node,parent=null){
    const {workspace,name,kind,ticks,things=[],opensWith=null,makes=[]}=node;
    const p={refs:0,calls:0,makes,info:{workspace,name,kind,parent,opensWith,present:ticks!=='inert',showsThings:true}};
    s.places.set(workspace,p);s.pages.set(kind,{value:{title:kind,face:{manage:limits,share:false}}});grants(p,ticks);load(p,things);
    for(const sub of node.children??[])add(sub,workspace)
  }
  add(tree);
  return s
}
const teamTree=(ticks,above,items=[])=>({workspace:PI,kind:'pi.things.pi',name:'Root',ticks:above,
  children:[{workspace:TEAM,kind:PLACE,name:'Team',things:items,ticks}]});
async function thingsProbe(_,params,opts){
  const s=pageStandIns(opts);s.render(<Settings target={{kind:'workspace',workspace:opts.w}}/>);return s
}

const idOf=name=>'roam-test-app.'+name;
const testApps=['global','nested','unlisted'].map(name=>({id:idOf(name),listed:name!=='unlisted',title:name[0].toUpperCase()+name.slice(1)}));
const testViews=['child','kids','wide'].map(idOf);
const appChoice=name=>({kind:'app',app:idOf(name)}),thingsStore=async s=>s.store;
const inPi=async w=>{assert.ok(w.places.has(PI))};
function browser(s){
  // Only the workspace test expressions from the source-pinned
  // tree are passed here. There is no dependency on a live site.
  const evaluate=expr=>Function('location','return ('+expr+')')(new URL(s.address??'/','https://pi.test'));
  return {evaluate,errors:s.errors,settled:sel=>waitFor(()=>assert.ok(q(sel))),
    wait:expr=>waitFor(()=>assert.ok(evaluate(expr),expr)),text:sel=>q(sel).textContent,
    escape:()=>flushSync(()=>document.dispatchEvent(new KeyboardEvent('keydown',{key:'Escape'})))}
}
async function press({page},sel){await page.browser.settled(sel);await page.user.click(q(sel))}
const eventually=(read,accept)=>waitFor(async()=>assert.ok(accept(await read())));
function pageWorld({as}){
  const tree=teamTree();
  tree.children[0].children=[{workspace:'child',kind:PLACE,name:'Child'},
    {workspace:'near',kind:PLACE,name:'Near',opensWith:appChoice('nested'),children:[{workspace:'leaf',kind:PLACE,name:'Leaf'}]}];
  const s=pageStandIns({tree,owner:as==='owner',apps:testApps,views:testViews});
  s.pi=PI;s.team=TEAM;s.browser=browser(s);s.page=s;s.server={host:s};
  s.shows=s.browser.settled;s.gone=sel=>!q(sel);
  s.store=f=>f(s.store,context);
  Object.assign(s.store,{workspace:w=>s.places.get(w)?.info,
    setOpensWith:({workspace,opensWith})=>{s.places.get(workspace).info.opensWith=opensWith}});
  s.probe=async(_,{w=TEAM}={})=>{s.address='/w/'+w+'/settings';s.render(<Settings key={w} target={{kind:'workspace',workspace:w}}/>)};
  s.open=url=>{
    if(url.endsWith('/settings'))return s.probe('settings',{w:url.split('/').at(-2)});
    s.address=s.first=url;s.render(<GuestPage key={url}/>)
  };
  return s
}
async function paging(user,run){
  const s=pageWorld({});
  if(user==='kim'){s.places.get(PI).info.present=false;s.places.get(TEAM).info.present=false}
  try{await run(s,{pi:PI,A:TEAM,C:'child',N:'near',M:'leaf'},{store:f=>f(s.store,context)})}finally{await s.close()}
}

window.replay=async()=>{
  const checks=[];
  for(const test of tests){
    try{for(const init of test.before)await init();await test.run();checks.push(test.name)}
    catch(e){throw Error(test.name+' / '+e.message+' / '+e.stack)}
    finally{for(const end of test.after)await end()}
  }
  const menus=[],actions=[],options=[],layouts=[];
  for(let i=0;i<96;i++){
    const bit=n=>!!(i&(1<<n)),child=i<64,present=i%17!==0;
    const allowed=EVERY_MANAGE.filter((_,n)=>(i+n*2)%7!==1);
    const requested=EVERY_MANAGE.filter((_,n)=>(i+n)%5!==2);
    const access={present,parent:child?PI:'',person:i%5!==3,owner:bit(4),parent_move:bit(0),
      rename:bit(1),hide:bit(2),make:bit(3),allowed,requested,views:i%6?['lab.main']:[]};
    const share=bit(5),rights=['rename','hide','make','share'].filter(k=>k==='share'?share:access[k]);
    const tree=teamTree(rights,access.parent_move?['move']:[]);
    if(!child)tree.ticks=rights;
    const workspace=child?TEAM:PI;
    const s=pageStandIns({tree,limits:allowed,views:access.views,person:access.person,owner:access.owner});
    s.places.get(workspace).info.present=present;
    s.render(<WorkspaceSettings key={i} workspace={workspace} manage={requested}/>);
    const has=k=>!!q('[data-things-'+k+']');
    assert.equal(has('workspace-settings'),present);
    const menu={owner:has('this-pi'),opener:has('opens-with'),edit:!!q('[role=combobox]'),move:has('move-open'),
      archive:has('archive'),delete:has('delete-place'),inherit:has('inherit'),rename:has('rename-open'),create:has('new-here')};
    menus.push({access,share,menu});
    flushSync(()=>root.render(null))
  }
  // Record the row decision and the presence of its real trigger. Hidden
  // rows also have a separate Enable list in workspace Settings.
  function ActionProbe({r,direct,anchored}){
    const decide=useSheetActions(TEAM,[r],direct?'view':'settings',state.locks);
    const args={workspace:TEAM,rows:[r],origins:new Map,desktopMenus:anchored,tap:direct?'open':'settings',locked:state.locks};
    return <><output>{JSON.stringify(decide(r))}</output><KindGroups {...args}/></>
  }
  let seed=13071;
  const coin=()=>{seed=(Math.imul(seed,1664525)+1013904223)>>>0;return seed>=2147483648};
  for(let i=0;i<192;i++){
    const direct=coin(),anchored=coin(),bits={rename:coin(),move:coin(),hide:coin(),locks_ready:i%5!==2};
    const row={id:'note',kind:'lab.note',title:'Note',name:'Draft',origin:coin()?'':PI,admitted:coin(),places:coin(),
      fixed:i%9===2,kept:i%8===5,locked:i%7===2,single:coin(),hidden:i%10===0,share:coin(),views:coin(),make:coin()};
    const tree=teamTree(['rename','move','hide'].filter(k=>bits[k]));
    tree.children[0].makes=row.make?[row.kind]:[];
    const locks=bits.locks_ready?new Set(row.locked?[row.id]:[]):'loading';
    const s=pageStandIns({tree,locks,kinds:{[row.kind]:{override:row.single}}});
    s.things.set(row.kind,{value:{views:row.views?[{}]:[]}});
    const r={thing:row.id,kind:row.kind,name:row.name,from:row.origin||null,fixed:row.fixed,
      kept:row.kept?{}:null,hidden:row.hidden,places:row.places,letIn:row.admitted,shares:row.share};
    s.render(<ActionProbe key={i} r={r} direct={direct} anchored={anchored}/>);
    actions.push({access:bits,row,direct,anchored,actions:JSON.parse(q('output').textContent),more:!!q('[data-things-row-more]')});
    flushSync(()=>root.render(null))
  }
  function OptionsProbe({thing,current}){
    const offered=useOpensWithChoices({kind:thing?'thing':'workspace',workspace:TEAM},current);
    const above=useOpensWith(TEAM);
    return <output data-above={above?.id??''}>{JSON.stringify(offered.map(x=>x.key))}</output>
  }
  for(let i=0;i<24;i++){
    const thing=!!(i%2),count=(i>>1)%4,selected=i<8?'':i<16?'app roam-test-app.unlisted':'app roam-test-app.global';
    const tree=teamTree(),views=testViews.slice(0,count);
    if(i%3!==0)tree.opensWith=appChoice('global');
    const own=selected?{kind:'app',app:selected.slice(4)}:null;
    tree.children[0].opensWith=own;
    const s=pageStandIns({tree,views,apps:testApps});
    s.render(<OptionsProbe key={i} thing={thing} current={own}/>);
    options.push({thing,views,selected,above:tree.opensWith?.app??'',fallback:q('output').dataset.above,
      choices:JSON.parse(q('output').textContent)});
    flushSync(()=>root.render(null))
  }
  const local=(id,kind,name,extra={})=>({id,name,kind,title:kind.split('.').at(-1),admitted:true,places:true,...extra});
  const source={origin:PI,source:'Global'},ancestor={origin:'team',source:'Team'};
  const both={group:'lab.cards',heading:'Cards'};
  const groups=[
    [local('a','lab.memo','Plan'),local('b','lab.work','plan'),local('c','lab.board','Zebra')],
    [local('b','lab.bell','Écho'),local('a','lab.bell','echo'),local('c','lab.bell','Älpha'),local('d','lab.book','Book')],
    [local('a','lab.rule','Base',{...source,single:true}),local('b','lab.rule','Team',{...ancestor,single:true}),
     local('c','lab.rule','Here',{single:true,admitted:false})],
    [local('a','lab.file','Draft',{...source,hidden:true}),local('b','lab.file','Draft',{...ancestor,hidden:true}),local('c','lab.work','Active')],
    [local('b','lab.memo','Inbox',both),local('a','lab.task','Zebra',both),local('c','lab.work','Apple')],
    [local('a','lab.file','Draft',{...source,single:true}),local('b','lab.file','Local',{single:true}),
     local('c','lab.ignored','Omitted'),local('d','lab.memo','Listed')]
  ];
  for(const [i,rows] of groups.entries()){
    const tree=teamTree(),team=tree.children[0],child={workspace:'child',name:'Child',kind:PLACE};
    team.children=[child];
    const kinds={},titles={},heading={},omit=i===5?['lab.ignored']:[];
    for(const r of rows){
      if(r.group)heading[r.kind]={interface:{name:r.group},title:r.heading,icon:none};
      titles[r.kind]=r.title;kinds[r.kind]={override:r.single};
      const node=r.origin===PI?tree:r.origin===TEAM?team:child;
      (node.things??=[]).push({thing:r.id,kind:r.kind,name:r.name,letIn:r.admitted,hidden:r.hidden??false})
    }
    const s=pageStandIns({tree,viewport:PHONE,kinds,titles,heading});
    s.render(<WorkspaceSettingsPaneView workspace="child" manage={[]} omitKinds={new Set(omit)}/>);
    const nodes=()=>all('[data-things-list] [data-things-row],[data-things-list] [data-things-kind-item]');
    const folds=all('[data-things-kind-group],[data-things-interface-group]');
    const closed=nodes().map(x=>x.dataset.thingsRow);
    for(const f of folds)await s.user.click(f);
    const opened=nodes().map(x=>x.dataset.thingsRow??x.dataset.thingsKindItem);
    const labels=nodes().map(x=>x.textContent);
    const idle=nodes().filter(x=>x.querySelector('[data-things-not-in-effect]')).map(x=>x.dataset.thingsKindItem??x.dataset.thingsRow);
    const button=q('[data-things-hidden-open]');if(button)await s.user.click(button);
    const hidden=all('[data-things-show]').map(x=>x.dataset.thingsShow);
    layouts.push({rows,omit,closed,opened,labels,idle,hidden});
    await s.close()
  }
  return {checks,menus,actions,options,layouts,guests}
};
