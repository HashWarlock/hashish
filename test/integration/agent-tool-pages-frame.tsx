// Test-only stand-ins for the DOM kit, active language and in-memory holds.
// The pinned registrations, Settings, Make and four test callbacks run here.
import {Fragment,useState,useLayoutEffect,useMemo,useRef} from 'react';
import {createRoot} from 'react-dom/client';
import {flushSync} from 'react-dom';

const tests=[], suites=new Map(), observed=[], extra=[];
const it=(title,body)=>tests.push({title,body}), describe=(_,body)=>body();
const assert={
  ok(v,m='assertion failed'){if(!v)throw Error(m);},
  equal(a,b,m=''){if(a!==b)throw Error(m+': '+a+' != '+b);},
  deepEqual(a,b){assert.equal(JSON.stringify(a),JSON.stringify(b));}
};
const waitFor=fn=>fn(), id=x=>x,noop=()=>{},context={},BACKGROUND_CONTEXT=context;
const ids={workspace:id,person:id,kind:id,thing:id},Place={name:'place'},PHONE={width:390,height:844};
const RESOURCE=Symbol(),heldStoreOf=id,useHost=noop,siteOf=noop,reportWarning=noop;
const useErrorText=()=>e=>e.message, useWatch=store=>store?.value,constant=value=>({value});
const useMessages=m=>({t:key=>m.en[key]}),useMessageText=()=>id;
const useMakeState=(onState,value,deps)=>useLayoutEffect(()=>{onState(value());},deps);
const Stack=({gap,...props})=><section {...props}/>;
const RowHeading=({children})=><h3>{children}</h3>;
const RowNote=({children})=><p>{children}</p>;
const RowList=({children,data})=><ul {...data}>{children}</ul>;
const ErrorLine=({text})=><p role="alert">{text}</p>;
function Row({checkbox,checked,data,disabled,onChange,label,description}){
  const locked=!!disabled||!onChange;
  return <li><label><input type="checkbox" role={checkbox?'checkbox':'switch'} {...data}
    aria-label={label} checked={checked} data-unchecked={!checked?'':undefined}
    data-disabled={locked?'':undefined} disabled={locked}
    onChange={e=>onChange?.(e.target.checked)}/>{label}</label>{description&&<p>{description}</p>}</li>;
}
const SwitchRow=props=><Row {...props}/>,CheckRow=props=><Row checkbox {...props}/>;
const FolderIcon=noop,CallSplitIcon=noop,TerminalIcon=noop,ShapesIcon=noop,DescriptionIcon=noop,ForumIcon=noop;
const InboxSetting=()=>null;
const defineMessages={messages:({en})=>({en,message:key=>{assert.ok(key in en,key);return en[key];}})};
const harnessPlugin=defineMessages,vcsPlugin=defineMessages,terminalsPlugin=defineMessages,
  controlPlugin=defineMessages,docsPlugin=defineMessages,agentToAgentPlugin=defineMessages;
const thingPage=(_,kind,props)=>suites.set(kind.name,props);
const standIn=(_,fn)=>fn(),piKeysStandIn=noop;
let held,entry,latest;
const useThing=()=>({kind:'ready',held:{data:{disabled:held.can.read.disabled.value}}});
function ThingPart({readOnly}){
  const Settings=entry.settings.component;
  return <Settings held={held} readOnly={readOnly}/>;
}
function AddThing({workspace,start,blocked=false,prefill}){
  const Make=entry.make.component;
  return <Make workspace={workspace} overrides={start.overrides} blocked={blocked}
    prefill={prefill} onState={state=>{latest=state.input.disabled;}}/>;
}
function snapshot() {
  return [...document.querySelectorAll('[data-switches]')].map(ul=>({
    heading:ul.previousElementSibling?.matches('h3')?ul.previousElementSibling.textContent:'',
    rows:[...ul.querySelectorAll('input')].map(row=>({
      name:row.dataset.switch,label:row.getAttribute('aria-label'),
      line:row.closest('li').querySelector('p')?.textContent??'',
      checked:row.checked,disabled:row.disabled,role:row.getAttribute('role')
    }))
  }));
}
async function pageStandIns({kinds:[kind],serve:[service]}) {
  entry=suites.get(kind.name);
  held={can:{read:{disabled:service.disabled()},edit:{switchTool:()=>{throw Error('unexpected write')}}}};
  const root=createRoot(document.querySelector('#root'));
  const result={kind:kind.name,title:entry.title,frames:[],changes:[]};
  observed.push(result);
  const render=node=>{
    flushSync(()=>root.render(node));
    result.frames.push(snapshot());
  };
  return {errors:[],render,close(){
    // The original suite checks both roles. Also follow local changes,
    // a blocked draft and an explicit prefill on a fresh form.
    const inputs=[...document.querySelectorAll('input')];
    for (const input of [inputs[0],inputs.at(-1),inputs[0]]) {
      flushSync(()=>input.click());result.changes.push([...latest]);
    }
    render(<AddThing workspace="team" start={{overrides:"tools"}} blocked/>);
    render(<AddThing key="new" workspace="team" start={{overrides:"tools"}} prefill={{disabled:[inputs[1].dataset.switch]}}/>);
    result.note=document.querySelector('[data-switches-make] > p').textContent;
    root.unmount();
  }};
}
window.replay=async()=>{
  for(const test of tests)await test.body();
  for(const kind of extra){
    const page=await pageStandIns({kinds:[kind],serve:[inherited()]});
    page.render(<ThingPart readOnly/>);
    page.render(<AddThing workspace="team" start={{overrides:"tools"}}/>);
    page.close();
  }
  return {titles:tests.map(t=>t.title),observed};
};
