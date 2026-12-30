// Disposable browser frame for the pinned Pi command tests. No access
// to a signed-in session, external endpoints, device or product data.
import {createContext,useContext,useLayoutEffect,useEffect,useEffectEvent,useRef,useState,useMemo} from 'react';
import {createRoot} from 'react-dom/client';
import {flushSync} from 'react-dom';

const tests=[], it=(title,body)=>tests.push({title,body});
const assert={
  ok(x,m='assertion failed'){if(!x)throw Error(m)},
  equal(x,y,m){if(x!==y)throw Error(m??JSON.stringify({x,y}))},
  deepEqual(x,y,m){assert.equal(JSON.stringify(x),JSON.stringify(y),m)}
};
const all=selector=>[...document.querySelectorAll(selector)];
const textOf=e=>[...e.childNodes].filter(n=>n.nodeType===3).map(n=>n.textContent).join('');
async function waitFor(check){
  for(let i=0;i<300;i++){
    try{return check()}catch(e){if(i===299)throw e}
    await new Promise(resolve=>setTimeout(resolve,8));
  }
}
const id=x=>x,noop=()=>{},context={},BACKGROUND_CONTEXT=context,RESOURCE=Symbol();
const ids=new Proxy({},{get:()=>id}),allow=id,constant=id,piKeysStandIn=()=>({});
const Commands={},SessionSearch={},Pi={name:'pi'},Translations={};
const heldStoreOf=id,useHost=noop,siteOf=noop,reportWarning=noop,useErrorText=()=>e=>e.message;
const withAbortSignal=signal=>({signal});
const untilAborted=({signal})=>signal.aborted?Promise.resolve():
  new Promise(resolve=>signal.addEventListener('abort',resolve,{once:true}));
const useMessages=messages=>({t:(key,...args)=>typeof messages.en[key]==='function'?messages.en[key](...args):messages.en[key]});
const searchPlugin={id:name=>'pi.search.'+name,messages:dict=>({...dict,message:useMessages(dict).t})};
let hold,declared,fixture;
const defineFacet=fn=>fn({}, {contribute:noop});
const command=(_,cmd)=>declared=cmd;
const pageHold=(_,component)=>hold=component;
const componentOf=(_,render)=>render;
const useComponent=()=>fixture.link;
const useCommand=(cmd,action)=>{fixture.action=action};
const useHeld=(kind,params)=>params?{kind:'ready',held:fixture.held}:{kind:'idle'};
const Query=createContext('');
const useCommandMenuQuery=()=>useContext(Query);
const TranscriptEntryLink=props=>fixture.link(props);
const Strong='strong',Stack=({children})=><div>{children}</div>;
const Button=({onClick,children})=><button onClick={onClick}>{children}</button>;
const Marker={Label:'span'}, Text=({render,...props})=><span {...props}/>;
const ChatBubbleIcon=()=>null,CommandResultContent=({children,timestamp})=><div>{!!timestamp&&<time/>}{children}</div>;
const SearchDialog={Message:'div',Status:'p',ResultContext:'span',ResultExcerpt:'span',Result:'a'};
const menuRows=()=>all('[data-choice]').map(e=>e.textContent);
function menuClosed(){assert.ok(!document.querySelector('[data-command-menu]'))}
function snapshot(action){
  const status=document.querySelector('[role=status],p');
  fixture.steps.push({action,input:fixture.value,status:status?textOf(status):'',choices:menuRows(),
    chip:document.querySelector('[data-command-chip]')?.textContent??'',
    rows:all('[data-search-hit]').map(e=>({href:e.getAttribute('href'),title:e.querySelector('[data-search-title]').textContent,
      snippet:e.querySelector('[data-search-excerpt]').textContent,bold:[...e.querySelectorAll('strong')].map(el=>el.textContent)}))});
}
function Shell(){
  const Hold=hold;
  return <><Hold/><Surface/></>;
}
function Surface(){
  const f=fixture;
  if(!f.open)return null;
  const value=f.value.trim(),base=declared.title;
  const typed=value&&!base.toLowerCase().startsWith(value.toLowerCase());
  return <div data-command-menu="" onClick={e=>{
    const a=e.target.closest('a');
    if(a){e.preventDefault();f.history.url=a.getAttribute('href')}
  }}>
    {f.page&&<span data-command-chip="">{base.replace(/…$/,'')}</span>}
    <input value={f.value} onInput={e=>{f.value=e.currentTarget.value;f.draw()}}/>
    <button onClick={()=>{f.open=false;f.draw()}}>Close</button>
    <Query.Provider value={value}>{f.page??(f.action&&<button data-choice="" onClick={()=>{
      f.value=typed?value:'';f.page=f.action().page;f.draw();
    }}>{typed?declared.forQuery.title(value):base}</button>)}</Query.Provider>
  </div>;
}
async function openMenu(page){
  fixture.page=null;fixture.value='';fixture.open=true;fixture.draw();snapshot('open');
}
async function pickRow(page,title){
  const row=all('[data-choice]').find(e=>e.textContent===title);
  assert.ok(row,title);
  await page.user.click(row);
}
async function pageStandIns({components,serve}){
  const f=fixture;
  const root=createRoot(document.getElementById('root'));
  f.link=components?.[0]; f.held=undefined;
  f.history={url:'/'};f.open=false;f.value='';f.page=null;
  for(const adapter of serve)adapter.serve?.({serve(kind,builder,options){
    assert.equal(kind,SessionSearch);
    options.admit({},{kind:'person',person:'reader'});
    const service=builder();
    f.held={plain:{search:async(q,ctx)=>{
      f.calls.push(q);
      return service.search(q,ctx);
    }}};
  }});
  f.draw=()=>{
    flushSync(()=>root.render(<Shell/>));
    document.querySelector('[data-command-menu] input')?.focus();
  };
  const matches=(text,selector='*')=>all(selector).filter(e=>textOf(e)===text);
  const screen={
    queryByText:text=>matches(text)[0]??null,
    getAllByText:text=>matches(text),
    getByRole(role,{name}){const e=matches(name,role)[0];assert.ok(e,name);return e},
    async findByText(text,{selector}={}){
      const found=await waitFor(()=>{const e=matches(text,selector)[0];assert.ok(e,'missing '+text);return e});
      snapshot('show');return found;
    }
  };
  function enter(input,value){
    input.value=value;
    input.dispatchEvent(new Event('input',{bubbles:true}));
    snapshot('edit');
  }
  const user={
    async click(elem){flushSync(()=>elem.click());snapshot('click')},
    async type(input,s,{initialSelectionStart:start,initialSelectionEnd:end}={}){
      input.focus();enter(input,input.value.slice(0,start??input.value.length)+s+input.value.slice(end??input.value.length));
    },
    async clear(input){enter(input,'')},
    async keyboard(key){
      if(key==='{Escape}')f.open=false;
      if(key==='{Backspace}'&&!f.value)f.page=null;
      f.draw();snapshot('key');
    }
  };
  return {render:f.draw,close:()=>root.unmount(),errors:[],screen,user,history:f.history,
    host:{registry:async()=>({value:new Map([[declared.id,{plugin:'search'}]])})}};
}
window.replay=async()=>{
  const result=[];
  for(const {title,body} of tests){
    fixture={steps:[],calls:[]};
    let timer;
    try{
      await Promise.race([body(),new Promise((_,reject)=>{timer=setTimeout(()=>reject(Error('timeout')),7000)})]);
    }catch(e){throw Error(title+' '+e.stack)}
    finally{clearTimeout(timer)}
    result.push({title,calls:fixture.calls,steps:fixture.steps});
  }
  return result;
};
