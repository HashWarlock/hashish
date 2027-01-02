import {createContext,createElement,useContext,useEffect,useInsertionEffect,useCallback,useMemo,useRef} from 'react';
import {createRoot} from 'react-dom/client';
import {flushSync} from 'react-dom';

const root=createRoot(document.getElementById('root'));
const pi='pi', NONE={kind:'none'}, FolderIcon=()=>null, Translations={};
const plugin=name=>({app:s=>name+'.'+s,messages:()=>({message:s=>s})});
const apps=new Map();
const appView=(_,entry)=>apps.set(entry.id,entry);
const defineFacet=run=>run({}, {contribute(){}});
const NamedCommandScope=({name,children})=><section data-command={name}>{children}</section>;
const navigate=()=>{throw Error('a correction must never push')};
let moves=[];
const redirect=to=>moves.push(to);
let props;
let calls=0;
function Probe({route,focus,path,root}){
  calls++;
  props={value:route.value??'',inner:route.inner,focused:!!focus,root:root?.workspace??''};
  return <div data-probe=""/>;
}

window.replay=()=>{
  const traces=[];
  const target={kind:'workspace',workspace:pi}, row={workspace:pi}, path=[row];
  for(const [id,home,steps] of [
    [APP,false,[['bad',true],['bad',true],['',true]]],
    [APP,false,[['bad',false],['bad',false],['bad',true],['bad',true]]],
    [APP,false,[['ok',false],['bad',true],['',true]]],
    [APP,false,[['bad',false],['bad',false]]],
    [APP,false,[['',true],['',true],['',true],['',true],['ok',true]]],
    [GEAR,false,[['',true],['~settings',true],['~settings/team',true],['bad',true]]],
    [GEAR,true,[['~settings/prefs',true],['bad',false],['bad',true]]],
    [APP,true,[['ok',true],['bad',true],['ok',true]]],
  ]){
    const app={...apps.get(id),component:Probe};
    const page={kind:'app',target:home?undefined:target,path:home?[]:path,app,
      focus:undefined,root:home?undefined:row};
    const frames=[];
    let mounted;
    for(const [piece,current] of steps){
      const before=calls;
      moves=[];
      const value={...page,piece:piece?piece.split('/'):[]};
      flushSync(()=>root.render(<PageViewPart page={value} current={current}/>));
      const el=document.querySelector('[data-probe]');
      if(!el||calls-before>1||moves.length>1)throw Error('unexpected commit');
      const command=el.parentElement.getAttribute('data-command');
      frames.push({piece:value.piece,current,redraw:calls>before,kept:mounted===el,
        drawing:command.slice(4),replacement:moves[0]??'',...props});
      mounted=el;
    }
    traces.push({id,home,frames});
    flushSync(()=>root.render(null));
  }
  return traces;
};
