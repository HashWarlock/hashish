// Browser harness for Pi's original TraceSection and its assertions.
// Only design-system primitives, the host, and the test driver are local.
import {createRoot} from 'react-dom/client';
import {flushSync} from 'react-dom';
import {useCallback,useEffect,useState,useLayoutEffect,useRef,useMemo} from 'react';

const tests=[],it=(title,body)=>tests.push({title,body});
const id=x=>x,noop=()=>{},context={},ids={conversation:id};
const debugPlugin={messages:id},styles={},RESOURCE=Symbol(),BACKGROUND_CONTEXT=context;
const heldStoreOf=id,useHost=noop,siteOf=noop,reportWarning=noop;
const errorText=e=>e.message,useErrorText=()=>errorText;
const formatNumber=(n,opts)=>new Intl.NumberFormat('en',opts).format(n);
const formatTime=n=>String(n),formatBytes=n=>n+' bytes';
const useMessages=({en})=>({t:(k,...args)=>typeof en[k]==='function'?en[k](...args):en[k]});
const ErrorLine=({text})=><span>{text}</span>;
const ExpandLessIcon=()=>null,ExpandMoreIcon=ExpandLessIcon,ChevronRightIcon=ExpandLessIcon,CopyButton=ExpandLessIcon;
const Text=({children})=><span>{children}</span>;
const Button=({onClick,children,'aria-expanded':expanded})=>
  <button onClick={onClick} aria-expanded={expanded}>{children}</button>;
const Collapsible={Root:Text,Trigger:Text,Panel:Text};
const assert={
  ok(x,msg){if(!x)throw Error(msg??'assertion failed');},
  equal(a,b){if(a!==b)throw Error(JSON.stringify([a,b]));},
  deepEqual(a,b){this.equal(JSON.stringify(a),JSON.stringify(b));},
};
const sleep=()=>new Promise(resolve=>setTimeout(resolve,10));
async function waitFor(fn){
  for(let i=0;i<300;i++){
    const x=fn();
    if(x)return x;
    await sleep();
  }
  throw Error('Unmet condition '+document.body.textContent.slice(0,320));
}
const find=(role,{name,expanded})=>[...document.querySelectorAll(role)].find(b=>{
  const text=b.getAttribute('aria-label')??b.textContent;
  return (name instanceof RegExp?name.test(text):name===text) &&
    (expanded===undefined||b.getAttribute('aria-expanded')===String(expanded));
});
const textNode=name=>[...document.querySelectorAll('#root *')].find(e=>
  name instanceof RegExp?name.test(e.textContent):name===e.textContent);
let events;
async function pageStandIns(){
  const root=createRoot(document.querySelector('#root'));
  return {
    errors:[],
    render(node){flushSync(()=>root.render(node));},
    close(){root.unmount();},
    screen:{
      findByRole:(...args)=>waitFor(()=>find(...args)),
      getByRole:(...args)=>{const b=find(...args);assert.ok(b);return b;},
      findByText:async name=>{
        const node=await waitFor(()=>textNode(name));
        events.push({event:'text',value:typeof name==='string'?name:document.querySelector('pre').textContent});
        return node;
      },
      queryByText:name=>textNode(name)??null,
    },
    user:{async click(el){
      const expanded=el.getAttribute('aria-expanded');
      const event=el.textContent==='Show entry'?'show':el.textContent==='Hide entry'?'hide':'select';
      flushSync(()=>el.click());
      events.push({event,expanded:expanded==='true',visible:document.querySelector('pre')!==null});
    }}
  };
}
window.replay=async()=>{
  const cases=[];
  for(const test of tests){
    events=[];
    const dispose=[];
    try{
      await test.body({after:fn=>dispose.push(fn)});
      cases.push({title:test.title,events});
    } finally {for(const fn of dispose)await fn();}
  }
  return cases;
};
