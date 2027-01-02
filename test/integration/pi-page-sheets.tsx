import {createContext,cloneElement,useState,useContext,useMemo,useCallback,useRef,useEffect,useLayoutEffect} from 'react';
import {createRoot} from 'react-dom/client';
import {flushSync} from 'react-dom';

// The host supplies UI primitives, viewport changes, directory rows,
// registered apps and a local history. No network or external service.
const root=createRoot(document.querySelector('#root'));
const tests=[],paths=[],events=[],assert={
  equal(x,y,why='equal'){if(x!==y)throw Error(why+' '+JSON.stringify([x,y]))},
  ok(x,why='expected true'){if(!x)throw Error(why)},
  fail(why){throw Error(why)},
  match(x,re){this.ok(re.test(x),x)},
  deepEqual(x,y,why){this.equal(JSON.stringify(x),JSON.stringify(y),why)}
};
let suite={before:[],after:[]},state;
const it=(name,run)=>tests.push({...suite,name,run});
const beforeEach=f=>suite.before.push(f),afterEach=f=>suite.after.push(f);
function describe(_,run){const save=suite;suite={before:[...save.before],after:[...save.after]};run();suite=save}
const tick=()=>new Promise(r=>setTimeout(r,1));
async function waitFor(f){for(let i=0;i<200;i++){try{return await f()}catch{await tick()}}return f()}
const q=s=>document.querySelector(s),id=x=>x,ids={workspace:id,kind:id,thing:id},context={},BellKind={name:'bell'};
const DESKTOP={phone:false},PHONE={phone:true},Viewport=createContext(false),Read=createContext(0);
const useNarrowViewport=()=>useContext(Viewport),withAbortSignal=abortSignal=>({abortSignal});
const formatNumber=String,formatTime=(n,o)=>new Intl.DateTimeFormat('en',o).format(n);
const plugin=name=>({app:key=>name+'.'+key,messages:({en})=>({en,message:key=>en[key]})});
const thingsPlugin=plugin('pi.things'),messages=thingsPlugin.messages({en:{close:'Close',renameFailed:e=>e}});
const useMessages=({en})=>({t:(key,...args)=>typeof en[key]==='function'?en[key](...args):en[key]});
const useMessageText=()=>id,none=()=>null,CloseIcon=none,LockIcon=none,FolderIcon=none,ChevronLeftIcon=none;
const passthrough=({children})=>children,Stack=passthrough,Heading='h2',styles={};
const dataOf=props=>Object.fromEntries(Object.entries(props).filter(([k])=>k.startsWith('data-')||k.startsWith('aria-')));
const Button=({semantic,pending,disabled,hierarchy,density,...p})=><button disabled={pending||disabled} {...p}/>,IconButton=Button;
const ButtonLink=({href,children,...props})=><a {...dataOf(props)} href={href} onClick={e=>{e.preventDefault();navigate(href)}}>{children}</a>;
const ErrorLine=({text})=>text?<p data-error-line="">{text}</p>:null;
const Scope=createContext(null),SheetTitleIcon=createContext(null),Layer=createContext(null);
let sequence=0;
const useOverlayCommandScope=()=>useMemo(()=>({name:'overlay',id:++sequence,handlers:new Map(),ref:()=>{}}),[]);
function CommandScopeProvider({scope,children}){
  const layers=state.layers;
  useLayoutEffect(()=>{layers.push(scope);return ()=>layers.splice(layers.indexOf(scope),1)},[scope]);
  return <Scope.Provider value={scope}>{children}</Scope.Provider>
}
function useCommand(command,run){
  const scope=useContext(Scope);
  useLayoutEffect(()=>{scope.handlers.set(command.id,run);return ()=>scope.handlers.delete(command.id)},[run,scope]);
}
function commandsAt(element){
  assert.ok(element);
  const layer=state.layers.at(-1);if(!layer)return [];
  assert.ok(VroomSheets.dispatch(true,layer.id,layer.id));
  return [...layer.handlers.keys()].map(command=>({command,scope:layer}));
}
function useAction(){
  const running=useRef(false),[pending,set]=useState(false),[error,fail]=useState(undefined);
  return {pending,error,async run(fn){
    if(running.current)return {kind:'busy'};
    running.current=true;set(true);fail(undefined);
    try{await fn(context);return {kind:'done'}}
    catch(e){fail(e.message);return {kind:'failed'}}
    finally{running.current=false;set(false)}
  }};
}
function useDialog(close){
  const end=useRef(close);end.current=close;
  const s=state;
  useLayoutEffect(()=>{const back=()=>end.current();s.backs.push(back);return ()=>s.backs.splice(s.backs.indexOf(back),1)},[]);
  return {sheet:{close:()=>end.current()},open:true}
}
function useSheet(){
  const [name,set]=useState(''),s=state;
  useLayoutEffect(()=>{if(!name)return;const back=()=>set('');s.backs.push(back);return ()=>s.backs.splice(s.backs.indexOf(back),1)},[name]);
  return {open:set,isOpen:k=>name===k,close:()=>set('')}
}
function usePopup(){
  const [open,set]=useState(false),s=state;
  useLayoutEffect(()=>{if(!open)return;const back=()=>set(false);s.backs.push(back);return ()=>s.backs.splice(s.backs.indexOf(back),1)},[open]);
  return {open,onOpenChange:set}
}
function ModalRoot({onOpenChange,children}){
  return <Layer.Provider value={{onOpenChange}}>{children}</Layer.Provider>
}
function Popup({initialFocus,finalFocus,children,ref,...props}){
  const layer=useContext(Layer),s=state,scope=useOverlayCommandScope(),box=useRef(null);
  useLayoutEffect(()=>{
    const handle={node:box.current,close:()=>layer.onOpenChange(false)};
    s.popups.push(handle);
    initialFocus?.current?.focus();
    return ()=>{s.popups.splice(s.popups.indexOf(handle),1)};
  },[layer.onOpenChange]);
  useLayoutEffect(()=>()=>{const target=finalFocus?.();if(target)queueMicrotask(()=>target.focus())},[]);
  return <div {...dataOf(props)} role="dialog" ref={node=>{box.current=node;if(typeof ref==='function')ref(node);else if(ref)ref.current=node}}>
    {layer.popup?<CommandScopeProvider scope={scope}>{children}</CommandScopeProvider>:children}
  </div>
}
function Close({render,children}){
  const layer=useContext(Layer);
  return cloneElement(render,{onClick:()=>layer.onOpenChange(false)},children)
}
const Modal={Root:ModalRoot,Popup,Close,Backdrop:none,Title:'h2',Portal:passthrough,Viewport:passthrough};
const Drawer={...Modal,VirtualKeyboardProvider:passthrough};
const SheetFrame=props=><FramedSheet {...props}/>;
const Popover={...Modal,Description:'p',Positioner:passthrough,
  Root:({popup,children})=><Layer.Provider value={{...popup,popup:true}}>{children}</Layer.Provider>,
  Trigger({render,onClick,onFocus,ref}){
    const layer=useContext(Layer);
    return cloneElement(render,{ref,onFocus,onClick:()=>{onClick?.();layer.onOpenChange(true)}})
  },
  Portal({children}){return useContext(Layer).open?children:null}
};
const Tip=createContext(null);
const Tooltip={
  Root({children}){const pair=useState(false);return <Tip.Provider value={pair}>{children}</Tip.Provider>},
  Portal:passthrough,Positioner:passthrough,
  Trigger({render,children}){
    const [,set]=useContext(Tip);
    return cloneElement(render,{onFocus:e=>{
      let skip=false;e.preventBaseUIHandler=()=>skip=true;render.props.onFocus?.(e);set(!skip)
    },onBlur:()=>set(false)},children)
  },
  Popup(props){return useContext(Tip)[0]?<div {...props} data-open=""/>:null}
};
document.addEventListener('keydown',e=>{if(e.key==='Escape'&&!e.isComposing)state?.popups.at(-1)?.close()});

// A small registered-app host. Routing and the destination formatter are
// imported from the pin, including Settings pieces and ?from=.
const Apps={},ThingPages={},Translations={},Folder=none;
const defineFacet=f=>f,appView=(_,v)=>state.registry.byId.set(v.id,{value:{...v,settingsPiece:v.settingsPiece?v.route.format(v.settingsPiece):undefined}});
const useRegistry=which=>which===Apps?state.registry:new Map(),useRoute=()=>routeOf(state.history.url);
const usePageView=()=>{useContext(Read);return useRoute()};
function PageView({page}){
  const id=page.face?.app??page.app?.app??new URL(state.history.url,'https://pi.test').searchParams.get('app');
  state.drawing=id;
  const app=state.registry.byId.get(id)?.value;
  if(app){const Part=app.component;return <Part route={app.route?.parse(page.piece??[])}/> }
  return page.target?<Settings target={page.target}/>:null
}
function navigate(url){
  state.history.url=url;state.log.moves.push({kind:'push',to:url});state.refresh()
}
function useLinks(){
  const s=state;
  return {href:(t,to)=>atPath(arrival(t,to,s.drawing)),open(t,to){
    const at=arrival(t,to,s.drawing);
    const resolved=resolveAt(at,[{workspace:t.workspace}],s.registry);
    const path=targetPath(resolved.path,t,resolved.face,resolved.piece);
    if(s.track&&t.kind==='thing')paths.push({before:s.history.url,after:path});
    navigate(path)
  }}
}
const useNames=()=>({thing:(_,name)=>name,place:(_,name)=>name,kind:id});
const useLinkHref=()=>id,useKindIcon=()=>()=>none,useLockedSeeds=none,useThingRowNote=none;
const ThingPart=none,FilePolicyLines=none,ShareRows=none,RowHeading=passthrough,RowList=passthrough;
const useFixedLine=()=>undefined,keptLine=()=>'',RowNote=passthrough;
const useSheetActions=()=>()=>({}),useThingFaces=()=>()=>({manage:state.face,share:false});
const viewOpensWith=none,useOpensWithChoices=()=>state.choices;
const OpensWithRow=()=> <i data-openers=""/>,ActionRow=({data,onChoose,label})=><button {...data} onClick={onChoose}>{label}</button>;
const PageHeader=({title,children})=><div data-things-head="">{title}{children}</div>;
function useWorkspace(){return {kind:'ready',held:{can:state.can}}}
function useLocate({workspace,thing}){
  useContext(Read);
  const place=state.tree?.children?.find(x=>x.workspace===workspace)??state.tree;
  const row=place?.things?.find(x=>x.thing===thing);
  if(!row)return {kind:'unavailable'};
  return {kind:'ready',placement:'here',row:{from:null,letIn:true,shares:true,fixed:false,kept:null,blocked:null,places:true,...row},
    path:[{workspace,present:true,name:place.name,kind:place.kind}]}
}
function Settings({target,manage=['move','delete'],titled}){
  return <ThingSettings workspace={target.workspace} thing={target.thing} manage={manage} titled={titled}/>
}
function pageStandIns({viewport=DESKTOP,tree,answers,facets=[],address='/'}){
  const button=name=>[...document.querySelectorAll('button')].find(x=>x.textContent===name);
  const call=method=>async args=>{
    const op={method,args};state.log.calls.push(op);return answers?.(op)
  };
  const s=state={tree,viewport,registry:{byId:new Map},face:['move','delete'],choices:[],track:!!facets.length,
    history:{url:address},log:{moves:[],calls:[]},errors:[],layers:[],backs:[],popups:[],read:0,
    can:{rename:{renameThing:call('renameThing')},move:{removeThing:call('removeThing')}},
    behavior:{setViewport(v){s.viewport=v;s.refresh()},setThings(_,v){s.tree.things=v;s.refresh()}},
    refresh(){if(s.node)flushSync(()=>root.render(<Viewport.Provider value={s.viewport.phone}>
      <Read.Provider value={++s.read}>{s.node}</Read.Provider></Viewport.Provider>))},
    render(node){s.node=node;s.refresh()},
    back(){observe('back',()=>flushSync(()=>s.backs.at(-1)?.()))},
    async close(){flushSync(()=>root.render(null));s.node=null;await tick();assert.equal(s.layers.length,0);assert.equal(s.backs.length,0)},
    screen:{findByText:text=>waitFor(()=>assert.ok(document.body.textContent.includes(text))),
      queryByText:text=>[...document.querySelectorAll('p')].find(n=>n.textContent===text)??null,
      getByRole:(_,opts)=>button(opts.name)},
    user:{async click(el){
      assert.ok(el,'missing control');
      if(el.disabled)return;
      const current=s.popups.at(-1);
      if(current&&!current.node.contains(el))observe('outside',()=>flushSync(()=>current.close()));
      else if(el.hasAttribute('data-things-confirm-cancel'))observe('cancel',()=>flushSync(()=>el.click()));
      else flushSync(()=>el.click());
      await tick()
    },async keyboard(key){
      const press=()=>flushSync(()=>document.activeElement.dispatchEvent(
        new KeyboardEvent('keydown',{key:key.slice(1,-1),bubbles:true,cancelable:true})));
      if(key==='{Escape}')observe('escape',press);else press();
      await tick()
    },async tab(){
      const buttons=[...document.querySelectorAll('button:not(:disabled)')];
      buttons[buttons.indexOf(document.activeElement)+1]?.focus();await tick()
    }}
  };
  for(const item of facets)item.facet({}, {contribute:none});
  if(s.track&&address.endsWith('/settings'))paths.push({before:address,after:address});
  return s
}
function observe(reason,fire){
  const before=q('[role=dialog]'),edit=q('[data-things-row-rename],[data-things-rename]');
  const editing=!!edit,pending=!!q('[data-things-confirm-cancel]:disabled');
  fire();
  if(!before)return;
  const step=before.isConnected?(editing&&!edit.isConnected?'cancelled':'ignored'):pending?'aborted':'closed';
  assert.equal(VroomSheets.dismiss(reason,true,editing,false,pending),step,reason);
  events.push({reason,editing,pending,step})
}
window.replay=async()=>{
  const checks=[];
  for(const test of tests){
    try{for(const init of test.before)await init();await test.run();checks.push(test.name)}
    catch(e){throw Error(test.name+' / '+e.message+' / '+e.stack)}
    finally{for(const end of test.after)await end()}
  }
  const menus=[],titles=[],forms=[];
  for(let i=0;i<64;i++){
    // Vary the six primary role and admission bits exhaustively. Alternate
    // the per-face flags and requested rows independently of the browser.
    const bit=n=>!!(i&(1<<n));
    const a={here:true,fixed:i%19===0,kept:i%11===0,places:bit(1),admitted:bit(0),move:bit(2),rename:bit(3),
      own_title:bit(4),face_move:i%5!==0,face_delete:i%7!==0,request_move:i%3!==0,request_delete:i%4!==1,
      request_opener:i%3===1,has_choices:i%4>=1};
    const share=bit(5);
    const row={thing:'plan',name:'Plan',kind:'plain',places:a.places,letIn:a.admitted,shares:share,
      fixed:a.fixed,kept:a.kept?{layer:'test'}:null};
    const s=pageStandIns({tree:{workspace:'pi',things:[row]}});
    if(!a.move)delete s.can.move;
    if(!a.rename)delete s.can.rename;
    s.face=['move','delete'].filter(k=>a['face_'+k]);
    s.choices=a.has_choices?['one']:[];
    const manage=['move','delete'].filter(k=>a['request_'+k]);
    if(a.request_opener)manage.push('opensWith');
    s.render(<ThingSettings workspace="pi" thing="plan" manage={manage} titled={a.own_title?undefined:'host'}/>);
    await tick();
    assert.ok(q('[data-things-thing-settings]'),'Settings must be present for every menu');
    const menu={rename:!!q('[data-things-rename-start]'),move:!!q('[data-things-move-open]'),
      delete:!!q('[data-things-delete]'),opener:!!q('[data-openers]')};
    assert.deepEqual(VroomSheets.settings({...a,share}),menu,'management '+i);
    menus.push({access:a,share,menu});await s.close()
  }
  for(const [value,fail,enter] of [['  Plan ',false,true],['  ',false,false],['  Launch  ',false,true],
      [' Second ',false,false],[' Error ',true,true],['\u00a0Plan\ufeff',false,true],
      ['\u2003Launch\u3000',false,false],['\u0085',false,true]]){
    const s=pageStandIns({}),sent=[];
    s.render(<TitleInPlace name="Plan" onRename={async n=>{sent.push(n);if(fail)throw Error('denied')}}/>);
    await s.user.click(q('[data-things-rename-open]'));
    const el=q('[data-things-rename]');
    assert.equal(el.maxLength,200);
    flushSync(()=>{
      Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set.call(el,value);
      el.dispatchEvent(new Event('input',{bubbles:true}))
    });
    if(enter)await s.user.keyboard('{Enter}');else flushSync(()=>el.blur());
    await waitFor(()=>assert.ok(fail?q('[data-error-line]'):!q('[data-things-rename]')));
    assert.equal(VroomSheets.save(true,true,false,value,'Plan'),sent.length?2:1);
    assert.ok(sent.length<=1);
    titles.push({value,fail,enter,sent:sent[0]??'',editing:!!q('[data-things-rename]')});await s.close()
  }
  for(const initial of [DESKTOP,PHONE]){
    const s=pageStandIns({viewport:initial});
    s.render(<PickerShell title="Choose" data={{'data-options':''}} trigger={<button data-pick="">Pick</button>}>
      {()=> <i>Choice</i>}
    </PickerShell>);
    await s.user.click(q('[data-pick]'));
    let previous='',live=true;
    for(const v of [initial,PHONE,DESKTOP]){
      s.behavior.setViewport(v);await tick();
      const actual=!q('[data-options]')?'':q('[data-sheet-frame]')?.dataset.sheetFrame??'popover';
      const decision=live?VroomSheets.form('picker',v.phone,previous):'';
      // A picker switched to the sheet branch stays in that branch.
      // Its inner frame can change from a drawer to a modal when widened.
      assert.equal(decision,actual);
      forms.push({phone:v.phone,shown:actual,mode:decision});previous=decision;live=!!decision;
    }
    await s.close()
  }
  const focus=[];
  for(const moved of ['body','field','elsewhere','detached']){
    const button=document.createElement('button'),frame=document.createElement('div'),
      field=document.createElement('input'),next=document.createElement('button');
    document.body.append(button,frame,next);frame.append(field);
    if(moved==='field')field.focus();
    if(moved==='elsewhere')next.focus();
    if(moved==='detached')button.remove();
    const target=backTo(button,frame);
    assert.equal(VroomSheets.focus(button,frame),target);
    focus.push({attached:button.isConnected,elsewhere:moved==='elsewhere',restore:target===button});
    button.remove();frame.remove();next.remove()
  }
  return {checks,paths,events,menus,titles,forms,focus}
};
