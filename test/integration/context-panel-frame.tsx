// Browser-only adapters for the pinned settings and make components. The
// upstream suite supplies the fake server, assertions and interactions.
import {Fragment,createContext,useContext,useId,useState,useLayoutEffect,useRef,useMemo,useSyncExternalStore} from 'react';
import {createRoot} from 'react-dom/client';
import {flushSync} from 'react-dom';

const tests=[];
let after,fixture;
const it=(title,body,phone)=>tests.push({title,body:phone??body,phone:!!phone});
const describe=(_,body)=>body(), afterEach=fn=>after=fn;
const assert={
  ok(v,msg='assertion failed'){if(!v)throw Error(msg);},
  equal(a,b,msg=''){if(a!==b)throw Error(msg+' '+String(a)+' != '+String(b));},
  match(text,re){assert.ok(re.test(text),text);},
  deepEqual(a,b){
    if(a===b)return;
    if(a && b && typeof a==='object' && typeof b==='object' && Array.isArray(a)===Array.isArray(b)){
      assert.equal(JSON.stringify(Object.keys(a).sort()),JSON.stringify(Object.keys(b).sort()));
      for(const key of Object.keys(a))assert.deepEqual(a[key],b[key]);
      return;
    }
    throw Error(JSON.stringify(a)+' differs from '+JSON.stringify(b));
  }
};
async function waitFor(probe){
  const start=performance.now();
  for(;;)try{return await probe();}catch(e){
    if(performance.now()-start>3000)throw e;
    await new Promise(resolve=>setTimeout(resolve,10));
  }
}
const id=x=>x,noop=()=>{},context={},BACKGROUND_CONTEXT=context,DESKTOP={},RESOURCE=Symbol();
const ids={workspace:id,person:id,kind:id,thing:id},Place={name:'place'},ContextToolsKind={name:'pi.context.tools'};
const formatNumber=String,contextPlugin={messages:id},harnessPlugin=contextPlugin;
const useMessages=messages=>({t:(key,...args)=>typeof messages.en[key]==='function'?messages.en[key](...args):messages.en[key]}), useErrorText=()=>e=>e.message;
const heldStoreOf=id,useHost=noop,siteOf=noop,reportWarning=noop;
const standIn=(_,fn)=>fn({self:{}});
function standInValue(value){
  const listeners=new Set();
  const store={get value(){return value;},watch:()=>store,set(next){
    value=next;for(const listener of listeners)listener();
  },subscribe:fn=>{listeners.add(fn);return ()=>listeners.delete(fn);}};
  return store;
}
const useWatch=store=>useSyncExternalStore(store.subscribe,()=>store.value);
const useOverriddenStart=()=>({start:current(),source:'ready'});
const useMakeState=(onState,value,deps)=>useLayoutEffect(()=>{onState(value());},deps);
const Stack=({gap, ...props})=><section {...props}/>;
const RowNote=({children})=><p>{children}</p>;
const RowList=({data,children})=><ul {...data}>{children}</ul>;
const ErrorLine=({text})=>text===undefined?null:<p role="alert" data-error-line="">{text}</p>;
function Row({checkbox,checked,data,disabled,onChange,label,description}){
  const locked=!!disabled||!onChange;
  return <li><label><input type="checkbox" role={checkbox?'checkbox':'switch'} {...data}
    aria-label={label} aria-checked={String(checked)} checked={checked}
    data-checked={checked?'':undefined} data-unchecked={!checked?'':undefined}
    data-disabled={locked?'':undefined} disabled={locked}
    onChange={e=>onChange?.(e.target.checked)}/>{label}{description}</label></li>;
}
const SwitchRow=props=><Row {...props}/>,CheckRow=props=><Row checkbox {...props}/>;
function ThingPart({readOnly}){
  return <ContextToolsSettings held={fixture.held} readOnly={readOnly}/>;
}
function AddThing({workspace,start}){
  const [state,update]=useState(),[blocked,block]=useState(false);
  const make=async()=>{
    block(true);
    try{await fixture.send('makeThing',{input:state.input});}finally{block(false);}
  };
  return <><ContextToolsMake workspace={workspace} overrides={start.overrides} blocked={blocked} onState={update}/>
    {state && <button data-things-make-go="" onClick={make} disabled={blocked}>Make</button>}</>;
}

// The browser shell supplies the dropdown primitive. Pi's own PickRow
// controls reconciliation, pending picks, the option list and read-only mode.
const PHONE={},BROWSER_SKIP=false,OneThing={},THINGS_PROBE={},within=noop,until=v=>v;
let narrow=false;
const useNarrowViewport=()=>narrow;
function usePopup(){const [open,onOpenChange]=useState(false);return {open,onOpenChange}}
const ValueRow=({label,control,value,data})=><li {...data}>{label}{control??value}</li>;
const DropdownState=createContext(null);
function Root({children,...props}){
  const trigger=useRef(null),wasOpen=useRef(false),initial=useRef(props.value);
  useLayoutEffect(()=>{
    if(props.open){
      const selected=document.querySelector('[data-open] [aria-selected="true"]');
      if(!selected)props.onValueChange(initial.current,{reason:'reset'});
      else selected.focus();
    }else if(wasOpen.current)trigger.current?.focus();
    wasOpen.current=props.open;
  },[props.open,props.value]);
  return <DropdownState.Provider value={{...props,trigger}}>{children}</DropdownState.Provider>;
}
function Trigger({children,variant,...attrs}){
  const p=useContext(DropdownState);
  return <button {...attrs} role="combobox" ref={p.trigger} aria-expanded={p.open} aria-readonly={!!p.readOnly}
    onClick={()=>!p.readOnly&&p.onOpenChange(!p.open)}
    onKeyDown={e=>{if(e.key==='Enter')e.currentTarget.click()}}>{children}</button>
}
function Item({value,children,...attrs}){
  const p=useContext(DropdownState);
  return <button {...attrs} role="option" aria-selected={p.value===value}
    onClick={()=>{p.onValueChange(value,{reason:'item-press'});p.onOpenChange(false)}}>{children}</button>
}
const Empty=()=>null,wrap=({children})=><>{children}</>;
const Dropdown={Root,Trigger,Item,Positioner:wrap,List:wrap,Popup:wrap,Icon:Empty,ItemText:wrap,ItemIndicator:Empty,
  Value:()=>{const p=useContext(DropdownState);return p.items.find(x=>x.value===p.value)?.label},
  Portal:({children})=>useContext(DropdownState).open?<section data-open="">{children}</section>:null};
const current=()=>({disabled:fixture.service.disabled().value,searchLimit:fixture.service.searchLimit().value});
function snap(action,data={}){
  const combo=document.querySelector('[role=combobox]');
  const selected=combo?.textContent??document.querySelector('[data-context-search-limit]')?.textContent?.match(/\d+ results?$/)?.[0];
  fixture.steps.push({action,...data,selected,editable:!!combo,pending:combo?.ariaReadOnly==='true',
    expanded:combo?.ariaExpanded==='true',error:!!document.querySelector('[data-error-line]'),
    disabled:[...document.querySelectorAll('input:not(:checked)')].map(el=>el.dataset.contextSwitch??el.dataset.switch)});
}
async function pageStandIns({tree,serve,answers}){
  const service=serve[0],log={calls:[]},root=createRoot(document.querySelector('#root'));
  const send=async(method,args)=>{
    log.calls.push({method,args});
    if(method==='makeThing')return answers({method,args});
    return service[method](args);
  };
  const edit={switchTool:args=>send('switchTool',args),configure:args=>send('configure',args)};
  const held={can:{read:{disabled:service.disabled(),searchLimit:service.searchLimit()},edit}};
  fixture={service,held,send,log,steps:[]};
  const render=node=>{flushSync(()=>root.render(node));snap('mount')};
  return {errors:[],log,render,close(){root.unmount()},
    behavior:{setTicks(_,ticks){
      held.can.edit=ticks.includes('edit')?edit:undefined;
      flushSync(()=>root.render(<ThingPart readOnly={!held.can.edit}/>));snap('grant');
    }},
    user:{
      async click(el){
        if(!el)throw Error('Control missing');
        snap('before');
        const action=el.dataset.pickOption?'pick':el.role==='combobox'?'open':el.matches('input')?'flip':'make';
        const value=el.dataset.pickOption??el.dataset.contextSwitch??el.dataset.switch;
        flushSync(()=>el.click());snap(action,value?{value}:{});
      },
      async keyboard(key){
        assert.equal(key,'{Enter}');
        flushSync(()=>document.activeElement.dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',bubbles:true})));
        snap('open');
      }
    }};
}
async function pageWorld({viewport}){
  assert.equal(viewport,PHONE);
  let p=await open([]);
  const mount=()=>p.render(<ThingPart readOnly={false}/>);
  const server={errors:[],host:{get:()=>({thing:'context'})}};
  const browser={errors:[],click:s=>p.user.click(document.querySelector(s)),
    settled:s=>waitFor(()=>assert.ok(document.querySelector(s))),
    evaluate:src=>Function('return '+src)(),wait:src=>waitFor(()=>assert.ok(browser.evaluate(src))),
    async reload(){
      snap('saved');
      const saved=current(),prev=fixture;
      p.close();
      p=await open(saved.disabled,saved.searchLimit);
      fixture.steps=prev.steps;fixture.log=prev.log;
      mount();snap('reload');
    },
    text:s=>document.querySelector(s).textContent};
  return {page:{server,browser},role:noop,probe:mount,close:noop};
}
window.replay=async()=>{
  const completed=[];
  for(const test of tests){
    narrow=test.phone;
    try{
      await test.body();
      await waitFor(()=>assert.ok(!document.querySelector('[aria-busy="true"]')));
      snap('settled');
      completed.push({title:test.title,phone:narrow,steps:fixture.steps,calls:fixture.log.calls});
    }finally{await after()}
  }
  return completed;
};
