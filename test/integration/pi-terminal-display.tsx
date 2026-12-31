// Runs only in the comparison page. Pi supplies the renderer, provider,
// selection logic and hooks. The test controls the font measurement and
// event clock so those inputs are the same on every platform.
import {createContext,createElement,useContext,useLayoutEffect,useMemo,useState} from 'react';
import {createRoot} from 'react-dom/client';
import {flushSync} from 'react-dom';

const styles={rows:'rows',row:'row',cell:'cell',cursor:'cursor',block:'block',scrollbar:'scrollbar'};
const check=(ok:boolean,label:string)=>{if(!ok)throw new Error(label)};
const cell=(text:string,flags=0,fg=-1,bg=-1,width=1)=>({text,width,fg,bg,flags});
const row=(y:number,input:any,wrapped=false)=>({
  y,cells:typeof input==='string'?[...input].map(t=>cell(t)):input,wrapped
});
const dom=(row:HTMLElement)=>[...row.children].map((span:any)=>{
  const s=span.style;
  return [span.className,span.textContent,s.width,s.color,s.background,s.fontWeight,s.fontStyle,
    s.opacity,s.textDecoration];
});

// Apply V's patches to another DOM. A marker change must keep every
// existing box. Only allow the renderer's fixed span vocabulary.
let bound:any;
let pointer:number[]=[];
function compare(index:number,actual:HTMLElement,content:HTMLElement,changes:any[]){
  const reply=replies[index];
  check(!!reply && reply.rows===actual.children.length,'V height '+index);
  const decisions=reply.patches.map(({y,wrapped,replace}:any)=>({y,wrapped,replace}));
  check(JSON.stringify(decisions)===JSON.stringify(changes),'V decisions '+index);
  if(!bound||!reply.base){
    const old=bound;
    bound=(globalThis as any).VroomTerminalRows.mount(content,reply.stream,
      (x:number,y:number)=>{pointer=[x,y]});
    if(old)check(!old.paint(reply)&&!old.rows.children.length,'retired display');
  }
  const copy=bound.rows;
  const oldBoxes=[...copy.children].map(row=>row.firstChild);
  check(!bound.paint({...reply,stream:'old'}),'wrong stream accepted');
  check(!bound.paint({...reply,base:reply.base+2}),'unexpected base accepted');
  check(bound.paint(reply),'frame refused '+index);
  check(!bound.paint(reply),'duplicate frame accepted');
  if(reply.cursor.visible)check(pointer[0]===reply.left&&pointer[1]===reply.top,'input position');
  check(content.children[1].hidden===!reply.cursor.visible,'cursor visibility');
  check(content.children[2].hidden===!reply.scrolling,'scrollbar visibility');
  for(const p of changes)if(!p.replace)check(copy.children[p.y].firstChild===oldBoxes[p.y],'wrap replaced text');
  for(let y=0;y<reply.rows;y++){
    const a=actual.children[y] as HTMLElement,b=copy.children[y] as HTMLElement;
    check(a.hasAttribute('data-wrapped')===b.hasAttribute('data-wrapped'),'V wrap '+index);
    const left=dom(a),right=dom(b);
    if(JSON.stringify(left)!==JSON.stringify(right)){
      const at=left.findIndex((entry,j)=>JSON.stringify(entry)!==JSON.stringify(right[j]));
      throw new Error('V row mismatch '+JSON.stringify([index,y,at,left[at],right[at]]));
    }
  }
}

function selectionRange(screen:Screen,first:number,start:number,last:number,end:number){
  const range=document.createRange();
  const begin=screen.rows.children[first],finish=screen.rows.children[last];
  if(start===0)range.setStart(begin,0);
  else range.setStart(begin.firstChild!.firstChild!,start);
  if(end<0)range.setEnd(finish,finish.childNodes.length);
  else range.setEnd(finish.firstChild!.firstChild!,end);
  const selected=window.getSelection()!;
  selected.removeAllRanges();
  selected.addRange(range);
}

function timerChecks(screen:Screen){
  const realSet=window.setTimeout,realClear=window.clearTimeout;
  const pending=new Map<number,{at:number,fn:()=>void}>();
  let now=0,next=0;
  const hold=new SelectionHold(screen.rows,()=>{});
  window.setTimeout=((fn:()=>void,n:number)=>{
    pending.set(++next,{at:now+n,fn});
    return next;
  }) as typeof setTimeout;
  window.clearTimeout=(id)=>{pending.delete(Number(id))};
  const times=[];
  try {
    for(const [at,action] of [[1,'select'],[14800,'poll'],[14900,'select'],[15001,'poll'],
      [29899,'poll'],[29900,'poll'],[30100,'select'],[30101,'release'],
      [31000,'select'],[31001,'end']] as const){
      now=at;
      for(const [id,event] of pending)if(event.at<=now){pending.delete(id);event.fn()}
      if(action==='select'){selectionRange(screen,0,0,0,-1);hold.changed()}
      if(action==='release')hold.release();
      if(action==='end'){window.getSelection()!.removeAllRanges();hold.changed()}
      times.push({at,action,ready:!hold.held});
    }
    return times;
  } finally {
    hold.stop();
    window.getSelection()!.removeAllRanges();
    window.setTimeout=realSet;
    window.clearTimeout=realClear;
  }
}

function displayCases(){
  const host=document.createElement('div');
  document.body.append(host);
  const target=document.createElement('div');
  document.body.append(target);
  const screen=new Screen(host);
  const draws:any[]=[],copies:any[]=[];
  let sequence=0;
  let box={width:800,height:400,cell_width:8,cell_height:16};
  let cols=3,rows=2;
  const copy=(first:number,start:number,last:number,end:number)=>{
    selectionRange(screen,first,start,last,end);
    let text:string|undefined;
    new SelectionHold(screen.rows,()=>{}).copy({
      clipboardData:{setData:(type:string,value:string)=>{if(type==='text/plain')text=value}},
      preventDefault:()=>{},
    } as any);
    window.getSelection()!.removeAllRanges();
    check(text!==undefined,'clipboard range');
    copies.push({frame:draws.length-1,first,start,last,end,text});
  };
  const measure=HTMLSpanElement.prototype.getBoundingClientRect;
  HTMLSpanElement.prototype.getBoundingClientRect=function(){
    if(this.parentElement===host && this.textContent==='W'.repeat(100))
      return new DOMRect(0,0,box.cell_width*100,box.cell_height);
    return measure.call(this);
  };
  function draw(changed:any[],options:any={}){
    if(options.clear){screen.clear();sequence=0}
    rows=options.rows??rows;
    cols=options.cols??cols;
    box={...box,...options.box};
    host.style.cssText='width:'+box.width+'px;height:'+box.height+'px;line-height:'+box.cell_height+'px';
    screen.measure();
    screen.scaleTo(cols,rows);
    const before=[...screen.rows.children].map(e=>({first:e.firstChild,wrap:e.hasAttribute('data-wrapped')}));
    const scroll=options.scroll??{total:rows,offset:0,length:rows};
    const cursor=options.cursor;
    const full=changed.length===rows;
    const frame={sequence:++sequence,full,cols,rows,box,changed,scroll,
      cursor:cursor?{visible:true,color:-1,...cursor}:{visible:false}};
    let left=0,top=0;
    screen.draw({cols,rows,changed,cursor} as any,{rows,scrollbar:()=>scroll} as any,
      (x,y)=>{left=x;top=y});
    const changes=[];
    for(const {y,wrapped} of changed){
      const element=screen.rows.children[y];
      const replace=!before[y]||before[y].first!==element.firstChild;
      if(replace||before[y].wrap!==wrapped)changes.push({y,wrapped,replace});
    }
    const origin=screen.rows.getBoundingClientRect();
    const shown=screen.shownCell;
    const hits=[...screen.rows.children].map((_row,y)=>Array.from({length:cols},(_,x)=>
      screen.textAt(origin.left+(x+.5)*shown.width,origin.top+(y+.5)*shown.height)?'1':'0').join(''));
    const scrollbar=host.querySelector('.scrollbar') as HTMLElement;
    const caret=host.querySelector('.cursor') as HTMLElement;
    const expected={
      changes,grid:screen.size(),hits,text:[...screen.rows.children].map(e=>e.textContent),
      scale:shown.width/box.cell_width,inline_width:parseFloat(screen.rows.style.inlineSize)||0,
      visible:!caret.hidden,style:caret.hidden?'':caret.dataset.style,
      color:caret.hidden?'':caret.style.getPropertyValue('--cursor'),
      left,top,scrolling:!scrollbar.hidden,
      scroll_top:scrollbar.hidden?0:parseFloat(scrollbar.style.top),
      scroll_height:scrollbar.hidden?0:parseFloat(scrollbar.style.height),
    };
    if(replies)compare(draws.length,screen.rows,target,changes);
    draws.push({clear:!!options.clear,frame,expected});
  }
  try {
    const both=()=>[row(0,'abc'),row(1,'def')];
    draw(both());
    copy(0,1,1,2);
    draw([row(0,'abc',true),row(1,'deg')]);
    copy(0,0,1,-1);
    draw([row(0,'abc',false)]);
    draw(both());
    draw(both(),{box:{cell_width:9}});
    draw(both(),{clear:true});
    draw([],{rows:1});
    draw([row(1,'def')],{rows:2});
    draw(both(),{box:{cell_height:18}});
    draw([row(0,'go  ',true),row(1,'on  '),row(2,'fin ')],{cols:4,rows:3});
    copy(0,0,2,-1);
    copy(0,0,0,-1);
    draw([row(0,[cell('A'),cell('界',0,-1,-1,2),cell('',0,-1,-1,0),cell('B')]),
      row(1,[cell('🚀',0,-1,-1,2),cell('',0,-1,-1,0),cell('e\u0301'),cell(' ')]),
      row(2,[cell('s',INVISIBLE),cell(' '),cell(''),cell('z',INVERSE)])]);
    copy(1,0,1,2);
    draw([row(0,'<b>&"'),row(1,' t  '),row(2,'ok')],{cols:5});
    const style=[BOLD,ITALIC,FAINT,UNDERLINE,STRIKETHROUGH,OVERLINE,INVERSE,
      BOLD|ITALIC|FAINT|UNDERLINE|STRIKETHROUGH|OVERLINE,INVISIBLE,BLINK,0];
    draw([row(0,style.map((flags,i)=>cell('a',flags,i===6?-1:0x0123fe,i===6?0x432100:-1))),
      row(1,[cell('x',0,0,0xffffff),cell('y',0,0,0xffffff),cell('é'),cell('z')])],{cols:11,rows:2});
    const blocks=Array.from({length:32},(_,i)=>cell(String.fromCharCode(0x2580+i),0,
      i%2?0x113366:-1,i%3?0xececec:-1));
    draw([row(0,blocks),row(1,' status ')],{cols:32,box:{cell_width:8.25}});
    draw([row(1,' status ')],{box:{width:132,height:400},cursor:{x:4,y:1,style:'bar',color:0x0010aa},
      scroll:{total:1000,offset:100,length:2}});
    draw([],{cursor:{x:13,y:0,style:'underline'},scroll:{total:10,offset:7,length:2}});
    draw([],{box:{height:9},cursor:{x:31,y:1,style:'hollow',color:0xff8800}});
    draw([],{box:{width:9000,height:20000},cursor:{x:2,y:1,style:'block'}});
    draw([row(1,' status ',true)],{box:{width:375,height:320,cell_width:9}});
    draw([row(0,blocks)],{box:{cell_width:8.25}});
    draw([row(0,'abc'),row(1,'def')],{cols:3,clear:true});
    return {draws,copies,timers:timerChecks(screen)};
  }finally{
    HTMLSpanElement.prototype.getBoundingClientRect=measure;
    if(bound){
      bound.retire();
      check(!target.children.length,'display cleanup');
    }
    target.remove();
    host.remove();
  }
}

function paneCases(){
  let clock=0;
  const visits:any[]=[];
  const root=createRoot(document.querySelector('#root')!);
  let titles:any,unseen:any,reading:any;
  function Reader({rows,shown}:any){
    const names=useTitles(),marks=useUnseen(rows,shown);
    const a=useReachable('a'),b=useReachable('b'),c=useReachable('c');
    useLayoutEffect(()=>{
      reading={shown,titles:Object.fromEntries(names),titles_changed:titles!==names,unseen:[...marks],
        unseen_changed:unseen!==marks,unavailable:[...(!a?['a']:[]),...(!b?['b']:[]),...(!c?['c']:[])]};
      titles=names;unseen=marks;
    });
    return null;
  }
  const saved=Object.getOwnPropertyDescriptor(performance,'now');
  Object.defineProperty(performance,'now',{configurable:true,value:()=>clock});
  const step=(at:number,shown:string,values:any[],end=-1)=>{
    clock=at;
    const rows=values.map(([terminal])=>({terminal,
      run:terminal==='b'&&end>=0?{kind:'ended',at:end}:{kind:'running'}}));
    const screens=values.filter(v=>v.length>1).map(([terminal,title,outputAt,reachable=true])=>
      ({terminal,title,outputAt,reachable}));
    flushSync(()=>root.render(<PaneScreensProvider screens={screens}>
      <Reader rows={rows} shown={shown}/></PaneScreensProvider>));
    visits.push({at,shown:shown??'',windows:rows.map(r=>({terminal:r.terminal,ended:r.run.at??-1})),
      screens:screens.map(({terminal,title,outputAt,reachable})=>({terminal,title,output_at:outputAt,reachable})),
      expected:reading});
  };
  try{
    step(0,'a',[['a','vim',2000],['b','node',2000]]);
    step(1,'a',[['a','vim',3000],['b','node',3000]]);
    step(2,'a',[['a','vim',3000]]);
    step(3000,'b',[['a','vim',3000],['b','node',3100]]);
    step(3100,'c',[['a','vim',3000],['b','node',3200],['c','',3400]]);
    step(5000,'c',[['a','git',3700],['b','node',3200],['c','',3500]],3800);
    step(5001,'c',[['a','git',3700,false],['b','node',3200],['c','',3500]],3800);
    step(5100,'a',[['a','git',3700,false],['b','node',3200],['c','',3500]],3800);
    step(5101,'b',[['a','git',3700],['b','node',3200],['c','',3500]],3800);
    step(5102,'c',[['a'],['c','',3500]]);
    step(5200,'c',[['a','',4100],['c','zsh',4101]]);
    step(5201,'c',[['c','zsh',4200],['a','',4100]]);
    step(5202,undefined,[]);
    return visits;
  }finally{
    root.unmount();
    if(saved)Object.defineProperty(performance,'now',saved);
    else delete (performance as any).now;
  }
}
(window as any).replay=async()=>{
  // Keep browser isolation and the canvas's own policy in force during
  // rendering. The compiled test was loaded on a blank page beforehand.
  const violations:string[]=[];
  window.addEventListener('securitypolicyviolation',event=>violations.push(event.violatedDirective));
  const meta=document.createElement('meta');
  meta.httpEquiv='Content-Security-Policy';
  meta.content=policy;
  document.head.append(meta);
  new WebAssembly.Module(new Uint8Array([0,97,115,109,1,0,0,0]));
  const data={...displayCases(),visits:paneCases()};
  await new Promise(done=>setTimeout(done,0));
  check(!violations.length,'Unexpected CSP event '+violations.join(','));
  return data;
};
