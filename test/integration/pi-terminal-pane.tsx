// Synthetic host for the pinned pane, list, switcher, view and footer.
// The connection is an explicit test input. There is no machine or
// command execution in the page. Pi supplies the access and UI decisions.
import {memo,useRef,useMemo,useState,useLayoutEffect,useCallback,useEffect} from 'react';
import {createRoot} from 'react-dom/client';
import {flushSync} from 'react-dom';

const t1='5711508b-ea4b-4cee-a639-36ac79701307',t2='7817508b-ea4b-4cee-a639-36ac79701308';
const terminalsPlugin={messages:m=>m.en}, styles=new Proxy({},{get:(_,key)=>key});
const t=(key,...args)=>typeof messages[key]==='function'?messages[key](...args):messages[key];
const useMessages=()=>({t});
const Text='span',Button=({children,...props})=><button {...props}>{children}</button>;
const EmptyPane=()=><div data-terminals-empty=""/>;
const ErrorLine=({text})=>text?<div role="alert">{text}</div>:null;
const nil=()=>null,noop=()=>{},childrenOnly=({children})=><>{children}</>;
const TerminalMark=nil,TerminalIcon=nil,StopCircleIcon=nil,CloseIcon=nil,KeyboardArrowDownIcon=nil,
  SmartToyIcon=nil,CheckIcon=nil,TerminalCommands=nil,CommandScope=childrenOnly;
const KeyRow=()=><div data-terminal-keys=""/>,NONE={ctrl:false,alt:false};
const FileTree={Root:({items,children})=><>{items.map(node=><div key={node.id}>{children({node})}</div>)}</>,
  Item:'div',ItemIcon:'span',ItemLabel:'span'};
const PaneButton=({data,label})=><button {...data} aria-label={label}/>;
const ProjectSwitcher={Root:childrenOnly,Trigger:({indicator,...props})=><button {...props}/>};
const Menu={Portal:childrenOnly,Positioner:childrenOnly,Group:childrenOnly,Popup:'div',GroupLabel:'span',
  Item:({icon,endAdornment,...props})=><button {...props}/>,Separator:'hr'};
const offersNew=c=>opensHere(c)||!!otherMachines(c)?.length;
const NewButton=({controls})=>opensHere(controls)?<button data-terminals-new=""/>:null;
const NewItems=({controls})=><NewButton controls={controls}/>;
const useListWidth=()=>({measured:{min:0,max:50,now:0}}),usePopup=()=>({});
const useHereWords=()=>({text:'Here',full:'Here'}),useLocationWords=()=>undefined;
const useAction=()=>({}),useCommandTakes=()=>noop,useErrorText=()=>String;
const useFocusOnTap=noop,useFocusFromAround=noop,useFitOf=noop;
let data,told;
const useNarrowViewport=()=>data.narrow,useTouchScreen=()=>data.touch;
const useSessionWhere=()=>({kind:'somewhere',location:{machine:data.own}});
const useMachines=()=>data.loading?{kind:'loading'}:{kind:'ready',rows:data.machines};
const usePaneControls=controls=>({controls});
const useConnectionOf=()=>told,useViewConnection=()=>({offer:noop,tell:noop});
const useTitles=()=>new Map(data.screens.map(s=>[s.terminal,s.title]));
const useUnseen=()=>new Set();
const useReachable=id=>data.screens.find(s=>s.terminal===id)?.reachable!==false;
class TerminalSession {
  constructor(private opts){}
  start(){if(told==='failed')this.opts.onFailed('fixture');else this.opts.onState(told)}
  stop(){}
}
const query=(selector:string)=>document.querySelector(selector);
const check=(value,msg)=>{if(!value)throw new Error(msg)};
const item=id=>query('[data-terminals-item="'+id+'"]');
function describePane(){
  const pane=query('[data-terminals-pane]'),view=query('[data-terminal]');
  const attr=(name:string)=>view?.getAttribute(name)||'';
  const narrow=pane.hasAttribute('data-narrow');
  const shown=attr('data-terminal')||query('[data-terminals-footer]')?.getAttribute('data-terminals-footer')||'';
  return {shown,narrow,state:attr('data-terminal-state')||(shown?'waiting':'empty'),
    status:query('[data-terminals-state]')?.textContent||'',
    note:query('.main > [role="alert"]')?.textContent||'',
    watching:query('[data-terminals-watching]')?.textContent||'',
    input:!!view&&!query('[data-terminal-input]').readOnly&&attr('data-terminal-state')!=='ended',
    keys:!!query('[data-terminal-keys]'),again:!!query('[data-terminals-again]'),
    may_open:!!query('[data-terminals-new]'),
    list:!!query('[data-terminals-list]'),switcher:!!query('[data-terminals-switcher]'),
    kill:[...document.querySelectorAll('[data-terminals-kill]')].map(e=>e.getAttribute('data-terminals-kill')),
    names:[...document.querySelectorAll('[data-terminals-item]')].map(e=>e.querySelector('.rowLabel,.itemLabel').textContent)};
}

async function reference(){
  const cases=[];
  const w1={terminal:t1,number:1,machine:'m',name:'',ended:-1};
  const w2={...w1,terminal:t2,number:2};
  const ended={...w1,ended:43,code:7};
  const screens=[{terminal:t1,title:'zsh'},{terminal:t2,title:'node'}];
  const duplicate=[...screens.slice(0,1),{terminal:t2,title:'zsh'}];
  const narrow={narrow:true,touch:true};
  const group=[
    ['use','connecting',{windows:[],screens:[],route:''}],
    ['none','connecting',{loading:true,screens:[]}],
    ['none','failed',{screens:[]}],
    ['read','connected',{}],
    ['read','connected',narrow],
    ['use','connected',narrow],
    ['read','failed',{}],
    ['read','connecting',{screens:[{...screens[0],reachable:false}]}],
    ['use','connected',{route:'missing',screens:duplicate}],
    ['use','connected',{windows:[ended,w2],route:t1}],
    ['read','connected',{windows:[ended,{...w2,ended:100}],route:''}],
    ['use','connected',{windows:[{...w1,name:'Review'}, {...w2,ended:100}],route:''}],
    ['read','connected',{route:t2,windows:[w1,{...w2,machine:'remote'}],
      machines:[{machine:'m',access:'use'},{machine:'remote',access:'read'}]}],
    ['read','connecting',{route:'',screens:[]}]
  ];
  for(const [access,condition,overrides] of group){
    data={sequence:1,now:1,route:t1,own:'m',loading:false,narrow:false,touch:false,
      machines:[{machine:'m',access}],windows:[w1,w2],screens,...overrides};
    told=condition;
    const root=createRoot(query('#root'));
    const rows=data.windows.map(w=>({...w,location:{machine:w.machine},opener:{kind:'person'},
      run:w.ended<0?{kind:'running'}:{kind:'ended',exitCode:w.code??null}}));
    flushSync(()=>root.render(<Pane session="room" terminals={{}} rows={rows} action={{}}
      route={{value:data.route||undefined}}/>));
    if(query('[data-terminal]') && !rows.some(w=>w.terminal===describePane().shown&&w.ended>=0)){
      for(let i=0;i<30&&describePane().state!==condition;i++)await new Promise(r=>setTimeout(r,4));
      check(describePane().state===condition,'Pi view did not settle');
    }
    cases.push({snapshot:data,condition,expected:describePane()});
    flushSync(()=>root.unmount());
  }
  return cases;
}

window.replay=async()=>{
  const cases=await reference();
  return {cases,activity:playback?await checkShell(cases):'reference only'};
};

async function checkShell(cases){
  const css=document.createElement('style');
  css.textContent=layout;
  document.head.append(css);
  const root=query('#root');
  root.style.cssText='width:880px;height:520px;display:block';
  const {views,paints,keys,writes,width}=playback;
  const actions=[],presses=[];
  let active=false;
  const host={
    action:e=>actions.push(e),
    takes:e=>e.code==='KeyK'||e.code==='Equal',
    input:(stream,event)=>{
      if(!active||event.kind==='focus')return;
      check(stream===views[3].stream,'input stream');
      const expected=['KeyK','KeyR','Equal'][presses.length];
      check(expected===event.code && event.ctrl && event.command===(expected!=='KeyR'),'physical key route');
      return keys[presses.push(event.code)-1];
    },
    split:event=>{
      check(event.kind==='key'&&event.measured===160&&event.key==='ArrowLeft','splitter key');
      return width;
    },
    range:(w,total)=>({now:Math.round(w*100/total),min:0,max:50})
  };
  for(const [i,c] of cases.entries()){
    const m=playback.cases[i];
    const handle=VroomTerminalPane.mount(root,m.session,host);
    check(handle.update(m),'initial pane '+i);
    if(m.narrow)query('[data-terminals-switcher]').click();
    const actual=describePane();
    for(const [k,v] of Object.entries(c.expected))
      check(JSON.stringify(actual[k])===JSON.stringify(v),
        'case '+i+' '+k+' '+JSON.stringify(actual[k])+' expected '+JSON.stringify(v));
    if(m.narrow){
      item(t2).querySelector('button').click();
      const selected=actions.pop();
      check(selected.kind==='show'&&selected.terminal===t2&&selected.session===m.session,'phone switch');
    }
    handle.retire();
    check(!root.childElementCount&&!handle.update(m),'retired model');
  }
  root.style.width='375px';
  const shell=VroomTerminalPane.mount(root,views[0].session,host);
  const update=i=>check(shell.update(views[i]),'update '+i);
  const draw=i=>check(shell.paint(paints[i]),'draw '+i);
  const screen=()=>query('[data-terminal-screen]');
  const alert=()=>query('[data-terminal] [role=alert]');
  const input=()=>query('[data-terminal-input]');
  update(0);
  check(alert()&&input().readOnly,'must be denied');
  update(1);draw(0);
  check(!alert()&&input().readOnly&&query('[data-terminals-watching]'),'read after denial');
  check(screen().textContent.includes('seen-42'),'restored output');
  draw(1);
  check(screen().textContent.includes('later-42'),'later output');
  draw(2);
  const area=screen().parentElement;
  check(area.hasAttribute('data-pans') && area.scrollWidth>area.clientWidth && area.clientWidth===375,'phone geometry');
  const edge=()=>{
    const walk=document.createTreeWalker(screen(),NodeFilter.SHOW_TEXT);
    let node;
    while((node=walk.nextNode())&&!node.textContent.includes('EDGE')){}
    check(node,'missing edge');
    const range=document.createRange(),start=node.textContent.indexOf('EDGE');
    range.setStart(node,start);range.setEnd(node,start+4);
    const at=range.getBoundingClientRect(),box=area.getBoundingClientRect();
    return at.right<=box.right+1&&at.left>=box.left-1;
  };
  check(!edge(),'EDGE visible before pan');
  area.scrollLeft=area.scrollWidth;
  check(edge(),'EDGE missing after pan');
  const stale=input();
  update(2);
  check(alert()&&!screen().textContent&&!area.textContent&&!shell.paint(paints[2]),'revocation clears old display');
  update(3);draw(3);
  check(!alert()&&!input().readOnly&&screen().textContent==='typed-42','use after denial');
  check(query('[data-terminal-keys]').scrollWidth<=375,'phone keys fit');
  check(!shell.update(views[1])&&!shell.paint(paints[0]),'old read cannot replace use');
  check(!shell.update(playback.cases[0]),'cross-session model');
  input().focus();
  active=true;
  let menu=false;
  const page=e=>{
    if(e.code==='KeyK')menu=true;
    if(e.code==='Equal')document.documentElement.style.fontSize='110%';
  };
  document.addEventListener('keydown',page);
  const press=(target,key,code)=>target.dispatchEvent(new KeyboardEvent('keydown',{key,code,ctrlKey:true,
    bubbles:true,cancelable:true}));
  press(stale,'k','KeyK');
  check(presses.length===0,'stale input');
  check(!press(input(),'k','KeyK')&&!press(input(),'r','KeyR'),'kept Ctrl+K and Ctrl+R');
  check(!menu&&writes.slice(0,2).join('')==='0b12','terminal bytes, no menu');
  check(press(input(),'=','Equal')&&document.documentElement.style.fontSize==='110%','zoom command');
  document.removeEventListener('keydown',page);
  document.documentElement.style.fontSize='';
  active=false;
  root.style.width='880px';
  update(4);update(5);
  const field=input(),shown=item(t1),hidden=item(t2),stable=screen();
  const split=query('[data-terminals-splitter]'),list=query('[data-terminals-list]');
  split.focus();
  split.dispatchEvent(new KeyboardEvent('keydown',{key:'ArrowLeft',bubbles:true,cancelable:true}));
  check(list.offsetWidth===176&&split.getAttribute('aria-valuenow')==='20','splitter after storage failure');
  const observer=new MutationObserver(()=>{});
  observer.observe(list,{attributes:true,childList:true,subtree:true,characterData:true});
  const changed=()=>new Set(observer.takeRecords().flatMap(r=>[shown,hidden].filter(row=>row.contains(r.target))));
  update(6);
  const first=changed();
  check(first.size===1&&first.has(hidden)&&hidden.hasAttribute('data-terminals-unseen'),'one unread marker');
  for(let i=7;i<27;i++)update(i);
  check(changed().size===0,'steady output changed rows');
  update(27);
  const renamed=changed();
  check(renamed.size===1&&renamed.has(shown)&&shown.textContent.includes('vim'),'one title');
  update(28);
  check(changed().size===0&&query('[data-terminals-state]').textContent===cases[7].expected.status,'unreachable footer');
  check(field===input()&&screen()===stable&&document.activeElement===split,'focus and display continuity');
  observer.disconnect();
  const replacement=VroomTerminalPane.mount(root,views[0].session,host);
  check(!shell.update(views[0])&&!shell.paint(paints[3]),'old controller retired');
  replacement.retire();
  return '29 live pane updates, 4 paints, 375px pan, scoped keyboard, splitter, row identity and revocation';
}
