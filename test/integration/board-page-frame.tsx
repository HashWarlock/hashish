// Page shell for original Pi canvas callbacks. UI services, fake schema
// declarations, owner, transport and scheduler only. The Pi implementation
// and V implementation both run the supplied gestures and assertions.
import {createRoot} from 'react-dom/client';
import {flushSync} from 'react-dom';
import {mountBoard} from '../../hashish/internal/roomboard/screen.mjs';
import {BoardScreen} from 'pinned:board-view.tsx';
import {newItemOf} from 'pinned:drawn.ts';

import {bindViewer,context} from './board-page-host.tsx';
export {context,ids,BACKGROUND_CONTEXT} from './board-page-host.tsx';
export const tests=[];
let finishCase;
export const describe=(name,fn)=>fn(),it=(title,run)=>tests.push({title,run}),afterEach=fn=>finishCase=fn;
export const assert={
  ok(v,msg='Expected truthy value'){if(!v)throw Error(msg)},
  equal(a,b,msg=''){if(a!==b)throw Error(msg+' '+JSON.stringify(a)+' != '+JSON.stringify(b))},
  notEqual(a,b,msg=''){if(a===b)throw Error(msg||'Expected values to differ')},
  match(s,re){this.ok(re.test(s),s+' did not match '+re)},
  deepEqual(a,b){
    if(a===b)return;
    if(a&&b&&typeof a==='object'&&typeof b==='object'&&Array.isArray(a)===Array.isArray(b)){
      this.equal(JSON.stringify(Object.keys(a).sort()),JSON.stringify(Object.keys(b).sort()));
      for(const k of Object.keys(a))this.deepEqual(a[k],b[k]);return;
    }
    this.equal(a,b);
  }
};
const pause=ms=>new Promise(resolve=>setTimeout(resolve,ms));
export async function waitFor(probe) {
  const start=performance.now();
  for(;;){
    await settling;
    try{return await probe()}catch(e){
      if(performance.now()-start>4000)throw e;
      await pause(15);
    }
  }
}
let settling=Promise.resolve(), native, react, bridge, record;
const host=()=>document.querySelector('[data-host]');
const events=[];
async function drop(){
  await bridge?.idle();bridge?.close();bridge=undefined;
  if(native){await window.nativeCall({op:'close'});native=false}
  if(react){react.unmount();react=undefined}
  bindViewer(undefined);host().replaceChildren();
}
async function vScreen(rows,role,peer,identity,held){
  await drop();
  const {view}=await window.nativeCall({op:'open',items:rows,role,identity,peer,
    width:innerWidth,height:innerHeight-72});
  native=true;
  host().innerHTML=window.assets.shell;
  bridge=mountBoard(document.querySelector('[data-canvas]'),view,async input=>{
    const reply=await window.nativeCall(input);
    if(reply.refused)throw Error('Refused');
    for(const call of reply.calls){
      events.push(call.method);
      const tick=call.method==='clear'?held?.can.wipe:held?.can.draw;
      if(tick)await tick[call.method](call.args);
    }
    return reply.view;
  },{resize:!identity});
  if(peer){
    const chip=document.querySelector('[data-canvas-present]');
    // Pi names this fixture's person directly. The V view intentionally
    // uses a per-screen opaque key. Map the synthetic selector at the test
    // boundary without ever exposing a real principal to the DOM.
    window.peerKey=chip.dataset.canvasPresent;
  }
}
export async function pageStandIns(){
  const errors=[];
  return {errors,render(element){
    record=element.props.calls;
    if(window.target==='pi'){
      react??=createRoot(host());flushSync(()=>react.render(element));
    }else{
      const {held}=element.type(element.props).props;
      return settling=settling.then(()=>vScreen(held.data.items.rows,
        held.can.wipe?'admin':held.can.draw?'editor':'viewer',held.data.here.length>0,true,held));
    }
  },user:{
    async click(el){await settling;el.click();await bridge?.idle();await pause(5)},
    async pointer(steps){
      for(const {target,coords,keys} of steps){
        const type=keys==='[MouseLeft>]'?'pointerdown':keys?'pointerup':'pointermove';
        target.dispatchEvent(new PointerEvent(type,{...coords,bubbles:true,cancelable:true,
          pointerId:1,pointerType:'mouse',isPrimary:true,buttons:type==='pointerup'?0:1,button:0}));
        await pause(type==='pointerup'?5:22);
      }
      await bridge?.idle();
    },
    async type(el,text){
      el.focus();
      const setter=Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype,'value').set;
      for(const ch of text){
        setter.call(el,el.value+ch);
        el.dispatchEvent(new InputEvent('input',{inputType:'insertText',data:ch,bubbles:true}));
        await bridge?.idle();await pause(22);
      }
      await pause(55);
    },
    async keyboard(key){
      assert.equal(key,'{Escape}');
      document.activeElement.dispatchEvent(new KeyboardEvent('keydown',{key:'Escape',bubbles:true,cancelable:true}));
      await bridge?.idle();
    }
  },async close(){await settling;await drop()}};
}

window.replayBoards=async()=>{
  const results=[];
  // Stand-ins use board-local coordinates and a saved identity camera. A synthetic pointer
  // cannot capture a physical pointer. Real browser cases use neither shim.
  const bounds=Element.prototype.getBoundingClientRect;
  Element.prototype.getBoundingClientRect=function(){
    if(this.matches('[data-canvas-surface]')||this.querySelector(':scope > [data-canvas-surface]'))return new DOMRect(0,0,innerWidth,innerHeight-72);
    return bounds.call(this);
  };
  const capture=Element.prototype.setPointerCapture;
  Element.prototype.setPointerCapture=()=>{};
  try{
    for(const test of tests){
      try{
        await test.run();
        const actions=record.filter(c=>!['point','sketch'].includes(c.method)).map(c=>c.method);
        results.push({title:test.title,actions});
      }catch(e){throw Error(test.title+' — '+e.message+' '+e.stack?.slice(0,460))}
      finally{await finishCase()}
    }
  }finally{Element.prototype.getBoundingClientRect=bounds;Element.prototype.setPointerCapture=capture}
  return results;
};

// A local projection supplies the six upstream seed shapes. For Pi only,
// report the session's acknowledged edits back to React. The V path
// uses live SQLite operations and membership from a separate V process.
window.boardIn=async shapes=>{
  const seed=shapes.map((shape,i)=>({...newItemOf(shape),z:i,author:{kind:'server'}}));
  if(window.target==='v'){await vScreen(seed,'admin',false,false);return}
  let rows=seed,here=[];
  const erased=new Map();
  const draw={
    sketch:async()=>null,
    add:async({items})=>{rows=rows.concat(items);render();return items.map(x=>x.id)},
    erase:async({items})=>{rows=rows.filter(x=>{if(!items.includes(x.id))return true;erased.set(x.id,x);return false});render();return items},
    restore:async({items})=>{rows=rows.concat(items.map(id=>erased.get(id)));render();return items}
  };
  const read={point:async()=>null};
  function render(){
    react.render(<BoardScreen workspace="w1" thing="b1" held={{data:{items:{rows},here},can:{read,draw}}}/>);
  }
  bindViewer((tab,look)=>{here=[{tab,name:'Ann',by:{kind:'person',person:'ann'},since:0,...look}];render()});
  react=createRoot(host());render();
};
window.vOpen=role=>{events.length=0;return vScreen([],role,false,false)};
window.vRefresh=()=>bridge.refresh();
window.disposeBoard=drop;
window.boardIdle=()=>bridge?.idle();
window.boardActions=events;
