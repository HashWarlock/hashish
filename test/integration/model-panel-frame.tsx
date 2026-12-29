// Browser-only adapters for the pinned settings and make components. The
// upstream suite supplies the fake server, assertions and interactions.
import {Fragment,useState,useLayoutEffect,useRef,useMemo,useSyncExternalStore} from 'react';
import {createRoot} from 'react-dom/client';
import {flushSync} from 'react-dom';

const tests=[];
let after,fixture;
const it=(title,body)=>tests.push({title,body});
const describe=(_,body)=>body(), afterEach=fn=>after=fn;
const assert={
  ok(v,msg='assertion failed'){if(!v)throw Error(msg);},
  equal(a,b,msg=''){if(a!==b)throw Error(msg+' '+String(a)+' != '+String(b));},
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
const ids={workspace:id,person:id,kind:id,thing:id},Place={name:'place'},ModelToolsKind={name:'pi.model-tools.tools'};
const modelToolsPlugin={messages:id},harnessPlugin=modelToolsPlugin;
const useMessages=messages=>({t:key=>messages.en[key]}), useErrorText=()=>e=>e.message;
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
const useOverriddenStart=()=>({start:fixture.service.disabled().value,source:'ready'});
const useMakeState=(onState,value,deps)=>useLayoutEffect(()=>{onState(value());},deps);
const Stack=({gap, ...props})=><section {...props}/>;
const RowNote=({children})=><p>{children}</p>;
const RowList=({data,children})=><ul {...data}>{children}</ul>;
const ErrorLine=({text})=><p role="alert" data-error-line="">{text}</p>;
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
  return <ModelToolsSettings held={fixture.held} readOnly={readOnly}/>;
}
function AddThing({workspace,start}){
  const [state,update]=useState(),[blocked,block]=useState(false);
  const make=async()=>{
    block(true);
    try{await fixture.send('makeThing',{input:state.input});}finally{block(false);}
  };
  return <><ModelToolsMake workspace={workspace} overrides={start.overrides} blocked={blocked} onState={update}/>
    {state && <button data-things-make-go="" onClick={make} disabled={blocked}>Make</button>}</>;
}
const controls=()=>[...document.querySelectorAll('input')];
const key=el=>el.dataset.modelToolsSwitch??el.dataset.switch??'make';
function capture(event){
  const rows=controls().map(el=>({name:key(el),text:el.closest('label').textContent,
    checked:el.hasAttribute('data-checked'),disabled:el.disabled,
    error:el.closest('li').nextElementSibling?.querySelector('[data-error-line]')?.textContent??''}));
  fixture.snapshots.push({event,busy:!!document.querySelector('[aria-busy="true"]'),rows});
}
function byRole(role){
  return role==='button'?[...document.querySelectorAll('button')]:[...document.querySelectorAll('[role='+role+']')];
}
function getByRole(role,{name}={}){
  const found=byRole(role).filter(el=>{
    const text=el.getAttribute('aria-label')??el.textContent;
    return name===undefined || (name instanceof RegExp ? name.test(text) : name===text);
  });
  assert.equal(found.length,1,'Unique '+role+' '+name);
  return found[0];
}
async function pageStandIns({tree,serve,answers}){
  const service=serve[0],log={calls:[]},root=createRoot(document.querySelector('#root'));
  let gate;
  const send=async(method,args)=>{
    log.calls.push({method,args});
    if(gate)await gate.promise;
    if(method==='makeThing')return answers({method,args});
    return service[method](args);
  };
  const held={can:{read:{disabled:service.disabled()},edit:tree.things[0].ticks.includes('edit')?
    {switchTool:args=>send('switchTool',args)}:undefined}};
  fixture={service,held,send,log,snapshots:[],off:[...service.disabled().value]};
  return {
    errors:[],log,
    render(node){flushSync(()=>root.render(node));capture('mounted');},
    close(){root.unmount();},
    screen:{getByRole,getAllByRole:byRole,findByRole:(...args)=>waitFor(()=>getByRole(...args))},
    user:{async click(el){
      capture('press-'+key(el));
      flushSync(()=>el.click());
    }},
    frames:{gate(){gate=Promise.withResolvers();},held:()=>gate?log.calls:[],release(){
      capture('release');gate.resolve();gate=undefined;
    }}
  };
}
window.replay=async()=>{
  const completed=[];
  for(const test of tests){
    try{
      await test.body();
      capture('settled');
      completed.push({title:test.title,off:fixture.off,form:!!document.querySelector('button'),
        calls:fixture.log.calls,snapshots:fixture.snapshots});
    }finally{await after();}
  }
  return completed;
};
