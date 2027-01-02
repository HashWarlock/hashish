import {useCallback,useEffect,useMemo,useRef,useState} from 'react';
import {flushSync} from 'react-dom';
import {createRoot} from 'react-dom/client';

const styles=new Proxy({},{get:(_,key)=>key}),messages={};
const useMessages=()=>({t:key=>key});
const nullView=()=>null, SelectAllCommand=nullView, Unseen=nullView, UnseenLabel=nullView, PaneTabMenu=nullView;
const Chip={
  Root:({variant,...props})=><div {...props}/>,
  Label:({render,children})=><button {...render.props}>{children}</button>,
  Remove:'button'
};
const PaneShown=({children})=><>{children}</>,CommandScopeProvider=PaneShown;
const scope={ref:()=>{}},useKeyedCommandScopes=()=>()=>scope,useDefaultCommandScope=()=>{};
const check=(value,message)=>{if(!value)throw Error(message)};
let captured=[];
function PaneTabBar({tabs,band,focused,end}){
  captured.push({tabs:tabs.map(t=>({pane:t.pane,title:t.title,icon:t.icon,closable:t.closable,
    unseen:t.unseen,active:t.active,pending:t.pending})),focused,end});
  return <div {...band}>{tabs.map(t=><span key={t.pane} {...t.mark}>{t.title}</span>)}{end}</div>;
}
const base=[
  {id:'primary',active:'review',pending:'design',end:'Add a view',tabs:[
    {plugin:'review',header:['refresh'],hosted:true,icon:'R'},
    {plugin:'design',closable:true,keep:true,unseen:true},
    {plugin:'restricted',closable:true}
  ]},
  {id:'secondary',active:'delivery',end:'Add a case',tabs:[
    {plugin:'delivery',header:['refresh'],closable:true,keep:true}
  ]}
];
const build=(phone,focused,groups=base)=>({phone,focused,groups});
function config(plan,listed){
  const groups=plan.groups.map(g=>({kind:'group',paneGroup:g.id,tabs:g.tabs.map(t=>t.plugin),
    active:g.active,pending:g.pending??null,zoomed:!!g.zoomed}));
  const tree={kind:'split',direction:'row',sizes:[.5,.5],children:groups};
  const panes=new Map();
  for(const t of plan.groups.flatMap(g=>g.tabs)){
    const pane=t.plugin;
    if(!listed.includes(pane))continue;
    panes.set(pane,{pane,title:pane,icon:t.icon||'',unseen:!!t.unseen,closable:!!t.closable,
      keepMounted:!!t.keep,header:<b>{pane}</b>,content:<i>{pane}</i>});
  }
  return {tree,groups,panes};
}
function makeCase(plan,listed,root,el){
  const {tree,groups,panes}=config(plan,listed);
  let bands=[],mounted=[],shown=[];
  if(plan.phone){
    flushSync(()=>root.render(<PaneChips key={++serial} root={{current:el}} tree={tree} focused={plan.focused}
      panes={[...panes.values()]} onChange={()=>{}} onClose={()=>{}} onFocus={()=>{}}
      groupEnd={id=>plan.groups.find(g=>g.id===id)?.end}/>));
    const visible=el.querySelector('[data-pane-body]')?.dataset.pane;
    if(visible){
      const group=groupOf(tree,visible).paneGroup;
      const tabs=[...el.querySelectorAll('[data-pane-chip]')].map(node=>{
        const pane=node.dataset.paneChip,p=panes.get(pane);
        return {pane,title:p.title,icon:p.icon,closable:!!node.querySelector('[data-pane-close]'),
          active:node.hasAttribute('data-active'),pending:node.hasAttribute('data-pane-pending'),unseen:p.unseen};
      });
      bands=[{group,tabs,end:el.querySelector('[data-pane-group-end]')?.textContent||'',focused:true}];
      shown=[visible];
    }
    mounted=[...el.querySelectorAll('[data-pane-body],[data-pane-kept]')].map(e=>e.dataset.pane||e.dataset.paneKept);
  }else{
    const zoom=zoomedGroup(tree);
    const open=groups.filter(g=>shownActive(g,panes)!==undefined);
    const visible=zoom&&open.includes(zoom)?[zoom]:open;
    shown=visible.map(g=>shownActive(g,panes));
    mounted=groups.flatMap(g=>mountedIn(g,panes));
    captured=[];
    flushSync(()=>root.render(<>{visible.map(g=><PaneBand key={g.paneGroup} group={g} panes={panes}
      inUse={shownActive(g,panes)} focused={plan.focused===shownActive(g,panes)}
      end={plan.groups.find(x=>x.id===g.paneGroup).end}/>)}</>));
    bands=captured.map((b,i)=>({group:visible[i].paneGroup,...b}));
  }
  return {plan,listed,bands,shown,mounted,focus:plan.phone?(shown[0]||''):(shown.includes(plan.focused)?plan.focused:'')};
}
let serial=0;
function walkCommands(){
  // The pane-scopes test mounts Refresh at the pane, Save at its
  // content. Use Pi's real scope registrations, defaults and lookup.
  const results=[],scopes=scopesOf(window);
  for(const hosted of [false,true]){
    for(const id of ['review','delivery']){
      const region=document.createElement('div'),header=document.createElement('section');
      const button=document.createElement('button'),body=document.createElement('section');
      const content=document.createElement('div');
      document.body.append(region);region.append(header,body);header.append(button);body.append(content);
      const main=newScope('main','main',undefined,false);
      scopes.main=main;
      const pane=newScope('named','pane '+id,main,false);
      const view=hosted?newScope('named','view '+id,pane,false):pane;
      const undo=[markScope(region,main),markScope(header,pane),markScope(body,pane),
        addDefault(scopes,main,pane),addHandler(scopes,pane,'refresh',()=>{}),addHandler(scopes,view,'save',()=>{})];
      if(hosted)undo.push(markScope(content,view),addDefault(scopes,pane,view));
      for(const [place,element] of [['body',body],['header',button],['default',null]]){
        const handlers=commandsAt(element).map(({command,scope})=>command+' @ '+scope.name).sort();
        results.push({id,hosted,place,handlers});
      }
      undo.reverse().forEach(f=>f());scopes.main=undefined;region.remove();
    }
  }
  return results;
}
function gestures(root,el){
  const treePlan=build(false,'review');
  const {tree,panes}=config(treePlan,['review','design','delivery']);
  const moves=[],swipes=[],closing=[];
  for(const pane of ['design','delivery']) for(const group of ['primary','secondary']){
    for(const edge of ['center','left','right','top','bottom','tabs']){
      const before=edge==='tabs'?(group==='primary'?'review':'delivery'):'';
      const target=edge==='tabs'?{kind:'tabs',paneGroup:group,before}:{kind:'body',paneGroup:group,edge};
      const edit=dropEdit(tree,pane,target);
      moves.push({pane,group,before,edge,kind:edit?.kind||'ignore'});
    }
  }
  const tabs=[...panes.values()];
  for(const [i,tab] of tabs.entries()){
    for(const c of closeItems(i,tabs))
      closing.push({pane:tab.pane,action:c.label,disabled:c.disabled,closed:c.disabled?[]:c.closes()});
  }
  let answer='';
  const owner=el;
  owner.setAttribute('data-pane-layout','outer');
  flushSync(()=>root.render(<PaneChips key={++serial} root={{current:owner}} tree={tree}
    panes={tabs} focused="design" onChange={e=>answer=e.pane} onClose={()=>{}} onFocus={()=>{}}/>));
  const body=el.querySelector('[data-pane-body]');
  const press=(node,type,id,x,y,device)=>flushSync(()=>node.dispatchEvent(new PointerEvent(type,{
    bubbles:true,cancelable:true,clientX:x,clientY:y,pointerId:id,pointerType:device
  })));
  for(const [dx,dy,kind='touch'] of [[-60,0],[60,0],[-59,0],[59,0],[-60,40],[60,-40],[-60,-39],[60,39],
    [-101,2,'pen'],[60,0,'mouse'],[80,0,'nested'],[80,0,'canvas'],[-80,0,'cancel'],[-80,0,'other']]){
    const probe=document.createElement('i');
    body.append(probe);
    probe.style.touchAction=kind==='canvas'?'none':'pan-y pinch-zoom';
    if(kind==='nested')probe.dataset.paneLayout='inner';
    const device=['pen','mouse'].includes(kind)?kind:'touch';
    answer='';
    press(probe,'pointerdown',4,210,100,device);
    if(kind==='cancel')press(probe,'pointercancel',4,210,100,device);
    press(probe,'pointerup',kind==='other'?5:4,210+dx,100+dy,device);
    swipes.push({dx,dy,kind,destination:answer});
    probe.remove();
  }
  owner.removeAttribute('data-pane-layout');
  return {moves,swipes,closing};
}
window.replay=async()=>{
  const el=document.getElementById('root'),root=createRoot(el);
  const all=['review','design','delivery'],some=['design','delivery'];
  const plans=[
    [build(false,'delivery'),all],[build(true,'review'),all],[build(true,'review'),some],
    [build(false,'review'),some],[build(false,'review',[{...base[0],zoomed:true},base[1]]),all],
    [build(true,'design'),all],[build(false,''),['review']],[build(true,''),['design']],
    [build(false,'delivery',[{...base[0],active:'design'},base[1]]),all],[build(true,''),[]]
  ].map(([plan,listed])=>makeCase(plan,listed,root,el));
  const scopes=walkCommands();
  const probes=gestures(root,el);
  flushSync(()=>root.unmount());
  return {plans,scopes,...probes,observations:signed?await checkSigned(signed):'reference only'};
};

function checkSigned([initial,saved,phone,without,recovered]) {
  const style=document.createElement('style');
  style.textContent=layoutCSS;
  document.head.append(style);
  const root=document.getElementById('root');
  const calls=[], one=s=>root.querySelector(s), many=s=>[...root.querySelectorAll(s)];
  const send=(event,fields)=>calls.push({...event,fields});
  const view=globalThis.VroomPluginPanes.mount(root,initial,{event:send});
  const panel=id=>one('[data-pane-body][data-pane="'+id+'"]');
  const review=panel('review'),design=panel('design'),delivery=panel('delivery');
  check(root.dataset.pluginPanes==='split'&&many('[data-pane-group]').length===2,'desktop groups');
  check(many('[data-pane-group-end]').map(t=>t.textContent).join('|')==='Add a view|Add a case','group end order');
  check(one('[data-focused]').dataset.paneGroup==='secondary','focused band');
  check(many('[data-pane-tabs] [role=tablist] [data-pane-tab]').length===3,'tab markers');
  check(one('[role=tab]').firstChild.textContent==='R'&&one('[role=tab]').lastChild.textContent==='review','icon before title');
  check(one('[data-unseen][data-pending]').dataset.paneTab==='design','preview state');
  check(!one('b')&&review.textContent.includes('<b>review</b>'),'inert plugin text');
  check(design.hidden&&design.inert&&!design.childNodes.length&&!root.textContent.includes('restricted'),'kept, denied');
  const input=review.querySelector('input'),submit=review.querySelector('button');
  input.value='Approved';
  submit.click();
  check(calls.at(-1).pane==='review'&&calls.at(-1).action==='save'&&calls.at(-1).fields.note==='Approved'&&!calls.at(-1).header,'command fields');
  one('[data-pane-header="review"] button').click();
  check(calls.at(-1).header&&calls.at(-1).action==='refresh'&&calls.at(-1).pane==='review','header command');
  view.command(root,'save');
  check(calls.at(-1).pane===''&&calls.at(-1).fields.note==='Draft delivery','default command');
  const first=one('[role=tab]');
  first.dispatchEvent(new KeyboardEvent('keydown',{key:'ArrowRight',bubbles:true}));
  check(calls.at(-1).kind==='tab'&&calls.at(-1).pane==='design','keyboard target');
  one('[data-pane-tab=design] [role=tab]').dispatchEvent(new MouseEvent('dblclick',{bubbles:true}));
  check(calls.at(-1).kind==='keep'&&calls.at(-1).pane==='design','keep');
  one('[data-pane-tab=design] [aria-label="Close design"]').click();
  check(calls.at(-1).action==='closeTab'&&calls.at(-1).pane==='design','close');
  one('[data-pane-group-menu] button').click();
  check(calls.at(-1).action==='closeOthers'&&calls.at(-1).pane==='review','close others');
  const transfer=new DataTransfer();
  const drag=(from,to,x=0,y=0)=>{
    from.dispatchEvent(new DragEvent('dragstart',{bubbles:true,dataTransfer:transfer}));
    to.dispatchEvent(new DragEvent('drop',{bubbles:true,dataTransfer:transfer,clientX:x,clientY:y}));
    from.dispatchEvent(new DragEvent('dragend',{bubbles:true,dataTransfer:transfer}));
  };
  drag(first,many('[data-pane-tabs]')[1]);
  check(calls.at(-1).kind==='drop'&&calls.at(-1).group==='secondary'&&calls.at(-1).before==='delivery','tab insert');
  const rect=delivery.getBoundingClientRect();
  drag(first,delivery,rect.left+4,rect.top+rect.height/2);
  check(calls.at(-1).edge==='left'&&calls.at(-1).pane==='review','pane split');
  const inner=document.createElement('div');
  inner.dataset.paneLayout='nested';
  delivery.append(inner);
  const count=calls.length;
  drag(first,inner);
  view.command(inner,'save');
  check(calls.length===count,'nested event escaped');
  first.focus();
  check(view.update(saved)&&panel('review')===review&&review.querySelector('output').textContent==='Approved','saved in retained panel');
  check(document.activeElement.closest('[data-pane-tab]')?.dataset.paneTab==='delivery','focus restored');
  submit.click();
  first.click();
  check(!view.update(saved)&&!view.update(initial)&&!view.update({...phone,layout:'foreign'})&&calls.length===count,'stale UI');
  root.style.width='375px';
  check(view.update(phone)&&root.dataset.pluginPanes==='chips'&&many('[role=tablist]').length===1,'single phone strip');
  check(root.scrollWidth<=375,'phone strip overflow');
  check(panel('delivery')===delivery&&delivery.hidden&&!delivery.childNodes.length&&many('[role=tab]').length===3,'scrub hidden panel');
  const press=(node,type,id,x,device)=>node.dispatchEvent(new PointerEvent(type,{
    bubbles:true,cancelable:true,clientX:x,clientY:80,pointerId:id,pointerType:device
  }));
  for(const kind of ['nested','canvas','cancel','other','mouse','pen','touch']){
    const probe=document.createElement('i');
    review.append(probe);
    if(kind==='nested')probe.dataset.paneLayout='inner';
    if(kind==='canvas')probe.style.touchAction='none';
    const device=['pen','mouse'].includes(kind)?kind:'touch';
    const before=calls.length;
    press(probe,'pointerdown',4,180,device);
    if(kind==='cancel')press(probe,'pointercancel',4,180,device);
    press(probe,'pointerup',kind==='other'?9:4,120,device);
    if(['touch','pen'].includes(kind))
      check(calls.length===before+1&&calls.at(-1).kind==='swipe'&&calls.at(-1).dx===-60&&calls.at(-1).target===phone.layout,'swipe '+kind);
    else check(before===calls.length,'spurious swipe '+kind);
    probe.remove();
  }
  const previous=calls.length,revoked=review.querySelector('button');
  check(view.update(without)&&!panel('review')&&!review.childNodes.length&&!root.textContent.includes('Approved')&&delivery.textContent.includes('Shipped')&&!root.textContent.includes('content of review'),'revocation');
  revoked.click();
  root.style.width='';
  check(view.update(recovered)&&panel('review')!==review&&panel('review').textContent.includes('Approved'),'regrant');
  const old=one('[role=tab]');
  const standin=globalThis.VroomPluginPanes.mount(root,recovered,{event:send,
    tab:t=>document.createTextNode('Custom '+t.title),
    bar:(_,list)=>{const wrapper=document.createElement('nav');wrapper.append(list);return wrapper}
  });
  old.click();
  check(one('[data-pane-tabs] nav [role=tab]').textContent==='Custom review'&&many('[data-pane-group-menu]').length===2,'tab stand-ins');
  check(!view.update(recovered)&&calls.length===previous,'retired ownership');
  const late=one('[role=tab]');
  standin.retire();
  late.click();
  check(!root.childNodes.length&&!root.hasAttribute('data-pane-layout')&&calls.length===previous,'retire');
  const outer=document.createElement('section');
  outer.dataset.paneLayout='outer';
  outer.dataset.paneBody='';
  outer.dataset.pane='parent';
  root.append(outer);
  const within=document.createElement('div');
  outer.append(within);
  const testForm=structuredClone(initial);
  testForm.bodies.find(b=>b.pane==='delivery').fields.push(
    {kind:'checkbox',key:'confirmed',label:'Confirmed',value:'false',required:true},
    {kind:'select',key:'choice',label:'Choice',options:['One','Two'],value:'One'}
  );
  const sub=globalThis.VroomPluginPanes.mount(within,testForm,{event:send});
  within.querySelector('input[type=checkbox]').checked=true;
  within.querySelector('select').value='Two';
  sub.command(within,'save');
  check(calls.at(-1).pane===''&&!calls.at(-1).header&&calls.at(-1).fields.confirmed==='true'&&
    calls.at(-1).fields.choice==='Two','nested default and field encoding');
  sub.retire();
  outer.remove();
  style.remove();
  return '5 signed frames, DOM commands, drops, keys, gestures, stand-ins, revoke, regrant and retire';
}
