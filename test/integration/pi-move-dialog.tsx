import {memo,useRef,useState,useEffect,useEffectEvent,useMemo,useCallback,useContext,createContext} from 'react';
import {createRoot} from 'react-dom/client';
import {flushSync} from 'react-dom';

// The primitives have real buttons, flags and click events. The pinned
// components decide what is rendered, held, allowed, selected and sent.
const q=s=>document.querySelector(s),all=s=>[...document.querySelectorAll(s)];
const assert={
  equal(a,b,why='equal'){if(a!==b)throw Error(why+' '+JSON.stringify([a,b]))},
  ok(a,why='expected true'){if(!a)throw Error(why)},
  deepEqual(a,b,why){this.equal(JSON.stringify(a),JSON.stringify(b),why)}
};
const tick=()=>new Promise(done=>setTimeout(done,1));
async function waitFor(f){for(let i=0;i<100;i++){try{return await f()}catch{await tick()}}return f()}
const eventually=(f,ok)=>waitFor(async()=>assert.ok(ok(await f())));
const root=createRoot(q('#root')),Refresh=createContext(0),tests=[],traces=[];
let after=[],state;
function describe(name,opts,body){const previous=after;after=[...previous];(body??opts)();after=previous}
const it=(name,run)=>tests.push({name,run,after}),afterEach=f=>after.push(f);
const id=x=>x,none=()=>null,context={},PHONE={phone:true},BROWSER_SKIP=false;
const ids={person:id,kind:id,workspace:id,thing:id},PI='pi',PI_WORKSPACE=PI,TEAM='team',PLACE='test.area';
const Place={name:PLACE},SessionWorkspace={name:'test.session'},DocumentKind={name:'test.board'};
const Workspace={},PageRoot={},Translations={},MoveOptions={},MovePreview={},PlaceNeeds={},moveProbe={};
const moveProbePlugin={name:'test.move-probe',messages:({en})=>({message:k=>en[k]})},INFO=['info'],own={},thingsPlugin={messages:({en})=>en},formatNumber=String,formatTime=String;
let stored;
const serveThingReferences=(_,r)=>{stored=r},workspaceServer=none,Desk={},Room={};
const messages={translations:{},message:id},NEEDS_RUNG={admin:'Admin'};
const useMessages=table=>({t:(name,...args)=>typeof table[name]==='function'?table[name](...args):table[name]});
const useMessageText=()=>v=>v?.key??v;
const useKindIcon=()=>()=>none,useNames=()=>({place:(k,n)=>n}),useNarrowViewport=()=>state.phone;
const ArrowUpwardIcon=none,CheckIcon=none,ChevronRightIcon=none;
const RowHeading=({children})=><h2>{children}</h2>,RowList=({children})=><div>{children}</div>;
const RowNote=({children,data})=><p {...data}>{children}</p>;
const ErrorLine=({text})=>text?<p data-err="">{text}</p>:null;
const SheetFrame=({children,title})=><section aria-label={title}>{children}</section>,FramedSheet=SheetFrame;
const ChoiceRow=({data,name,disabled,current,onChoose})=><button {...data} data-row="" aria-current={!!current} disabled={disabled} onClick={onChoose}>{name}</button>;
const Button=({hierarchy,...props})=><button {...props}/>;
const Stack=({align,gap,...props})=><div {...props}/>;
const CheckRow=({checked,data,label,onChange})=><button {...data} data-checked={checked?'':undefined} onClick={()=>onChange(!checked)}>{label}</button>;
const useRegistry=token=>token===PageRoot?state.Probe:state.options;
const useRoute=()=>{},useHost=()=>state.host,withTicks=ref=>ref,withAbortSignal=(signal,ctx)=>({...ctx,signal});
const defineFacet=mount=>mount({}, {contribute(){}}),moveOption=(_,offer)=>state.options.push(offer);
function useDialog(close){state.back=close;return {open:true,sheet:{close}}}
function useAction(){
  const [pending,set]=useState(false),[error,fail]=useState(undefined),busy=useRef(false);
  const run=async f=>{
    if(busy.current)return;
    busy.current=true;set(true);fail(undefined);
    try{await f(context)}catch(e){fail(e.message)}finally{busy.current=false;set(false)}
  };
  const overlap=async f=>{try{return {kind:'done',value:await f(context)}}catch(e){return {kind:'failed',error:e.message}}};
  return {pending,error,run,overlap}
}
function useWorkspace(w){
  useContext(Refresh);
  const hold=state.levels.get(w);
  if(!hold)return {kind:w?'unavailable':'loading'};
  state.holds.push({contract:'pi.things.workspace',params:w});
  return {kind:'ready',held:hold}
}
function useHeld(token,params){
  useContext(Refresh);
  if(!params)return {kind:'loading'};
  if(token===Workspace)return {kind:'ready',held:state.levels.get(params.workspace)};
  if(token===PlaceNeeds)return {kind:'ready',held:{data:{needs:state.need??null}}};
  return {kind:'ready',held:{data:{report:state.report}}}
}
const empty=()=>({things:[],parties:[],unseenThings:0,unseenParties:0,groupUses:{roles:0,invites:0},choices:[],archivedLeftOut:false});
function capture(s,action,id=''){
  const visible=all('[data-row]').map(node=>{
    const key=['up','here','into','destination'].find(n=>node.hasAttribute('data-things-move-'+n));
    return [({into:'enter',destination:'pick'})[key]??key,node.getAttribute('data-things-move-'+key),
      node.disabled?'off':'on',node.getAttribute('aria-current')==='true'?'yes':'no'].join('|')
  });
  const options=all('[data-things-move-option]').map(b=>b.dataset.thingsMoveOption+(b.hasAttribute('data-checked')?'+':'-'));
  s.trace.steps.push({action,id,rows:visible,confirm:q('[data-things-move-confirm]')?.disabled===false,options,
    closed:!q('[data-things-move]'),error:q('[data-err]')?.textContent??'',lost:q('[data-things-move-lost]')?.textContent??''})
}
async function click(s,node){
  assert.ok(node&&!node.disabled,'disabled or missing control');
  let action='confirm',value='';
  for(const key of ['here','up','into','destination','option']){
    const attr='data-things-move-'+key;
    if(node.hasAttribute(attr)){action=({into:'enter',here:'choose',destination:'choose',option:'toggle'})[key]??key;value=node.getAttribute(attr)}
  }
  flushSync(()=>node.click());
  await tick();
  if(action==='choose'&&s.trace.workspace)await waitFor(()=>assert.ok(q('[data-things-move-report]')));
  if(action==='confirm')await waitFor(()=>assert.ok(!q('[data-things-move]')||q('[data-err]')));
  capture(s,action,value);
}
function service(tree,params,phone,report,workspace=true){
  const trace={workspace,phone,from:params.w,id:params.ws,option:params.option??'',levels:[],steps:[]};
  const s=state={phone,report,trace,levels:new Map,options:[],log:{calls:[]},errors:[],holds:[],rev:0};
  const add=(p,parent=null)=>{
    const {workspace:id,name,kind=PLACE,children=[],move=true}=p;
    const rows=children.map(c=>({workspace:c.workspace,kind:c.kind??PLACE,name:c.name,leaf:c.kind===SessionWorkspace.name,
      presence:{kind:c.present===false?'inert':'present'}}));
    const info={workspace:id,parent,kind,name};
    const level={id,kind,name,parent:parent??'',move,children:rows.map(r=>({id:r.workspace,kind:r.kind,name:r.name,
      leaf:r.leaf,present:r.presence.kind==='present'}))};
    trace.levels.push(level);
    s.levels.set(id,{can:move?{move:{}}:{},data:{info,children:{rows}}});
    for(const c of children)add(c,id)
  };
  add(tree);
  s.host={get:async(_,params)=>{
    const send=(method,args)=>{
      s.log.calls.push({method,params,args});
      if(s.fail)throw Error('Write failed');
      if(method==='moveWorkspace')s.levels.get(args.workspace).data.info.parent=args.to;
    };
    return {moveWorkspace:args=>send('moveWorkspace',args),moveThing:args=>send('moveThing',args),release(){}}
  }};
  const address=new URL('https://pi.test/?'+new URLSearchParams({probe:'dialog',...params}));
  s.Probe=makeProbe(address);
  s.render=node=>{s.node=node;flushSync(()=>root.render(<Refresh.Provider value={++s.rev}>{node}</Refresh.Provider>))};
  s.refresh=()=>s.render(s.node);
  s.close=async()=>{flushSync(()=>root.render(null));traces.push(trace);state=undefined};
  s.user={click:node=>click(s,node)};
  s.frames={holds:()=>s.holds};
  const evaluate=expr=>Function('return ('+expr+')')();
  s.browser={errors:s.errors,evaluate,text:sel=>q(sel).textContent,wait:expr=>waitFor(()=>assert.ok(evaluate(expr),expr)),
    click:sel=>click(s,q(sel)),back:async()=>{flushSync(()=>s.back());await tick();capture(s,'back')}};
  return s
}
function pageStandIns({tree,address,serve,viewport}){
  const params=Object.fromEntries(new URL(address,'https://pi.test').searchParams);
  let report;
  serve[0].serve({serve:(_,provide)=>{report=provide().report}});
  const s=service(tree,params,viewport.phone,report),render=s.render;
  s.render=node=>{render(node);capture(s,'open')};
  return s
}
const allow=id,constant=id;
async function pageWorld(){
  const top={workspace:TEAM,name:'Team',children:[]},tree={workspace:PI,name:'Root',children:[top]};
  const rows=new Map([[TEAM,top]]),report=empty();
  let s;
  return {team:TEAM,get page(){return s},
    async workspace(name,parent){const workspace=name.toLowerCase();const row={workspace,name,children:[]};
      rows.get(parent).children.push(row);rows.set(workspace,row);return workspace},
    async thing(name,{kind}){report.things.push({thing:'notes',kind,name})},
    async person(name){report.parties.push({name})},
    async store(fn){return fn({workspace:id=>s.levels.get(id).data.info,setArchived:({parent,workspace})=>{
      const row=rows.get(parent);row.children=row.children.filter(x=>x.workspace!==workspace);report.archivedLeftOut=true
    }},context)},
    async probe(_,params){report.choices=await stored.references(report.things.map(t=>t.thing));
      s=service(tree,params,false,report);s.render(<s.Probe/>);capture(s,'open')},
    shows:sel=>waitFor(()=>assert.ok(q(sel),sel)),gone:sel=>!q(sel),close:()=>s.close()
  }
}

// Extra traces exercise the item branch, a live report refresh, and a
// committed workspace move whose first selected plugin step fails.
async function itemCase(){
  const tree={workspace:PI,name:'Root',children:[{workspace:'a',name:'A'},
    {workspace:'z',name:'Z',kind:SessionWorkspace.name},{workspace:'x',name:'Á',kind:SessionWorkspace.name,present:false},
    {workspace:'b',name:'B',children:[]}]};
  const s=service(tree,{w:'a',ws:'item'},true,empty(),false);
  s.need='admin';
  function Item(){
    const [open,set]=useState(true);
    return open?<MoveDialog moving="thing" thing="item" from="a" kind="test.guard" name="Guard" onClose={()=>set(false)}/>:null
  }
  s.render(<Item/>);capture(s,'open');
  await s.browser.click('[data-things-move-up]');
  await s.browser.click('[data-things-move-destination="z"]');
  assert.equal(q('[data-things-move-confirm]').disabled,true);
  s.need=null;s.refresh();capture(s,'granted');
  await s.browser.click('[data-things-move-confirm]');
  assert.deepEqual(s.log.calls,[{method:'moveThing',params:{workspace:'z'},args:{thing:'item',from:'a'}}]);
  await s.close()
}
async function optionsCase(fail){
  const tree={workspace:PI,name:'Root',children:[{workspace:'a',name:'A',children:[{workspace:'w',name:'W'}]},{workspace:'b',name:'B'}]};
  const s=service(tree,{w:'a',ws:'w',option:fail?'fail':'refresh'},false,empty());
  s.options.push({kinds:[PLACE],offer:async()=>({label:{key:'check'},byDefault:true,run:async()=>{if(fail)throw Error('Follow-up failed')}})});
  s.render(<s.Probe/>);capture(s,'open');
  await s.browser.click('[data-things-move-up]');
  await s.browser.click('[data-things-move-into="b"]');
  await s.browser.click('[data-things-move-here="b"]');
  if(!fail){
    await s.browser.click('[data-things-move-option="check"]');
    s.report={...empty(),things:[{thing:'x',name:'Plan'}]};s.refresh();capture(s,'changed');
    assert.ok(!q('[data-things-move-option="check"]').hasAttribute('data-checked'));
    await s.browser.click('[data-things-move-up]');
    await s.browser.click('[data-things-move-into="b"]');
    await s.browser.click('[data-things-move-here="b"]');
    assert.ok(q('[data-things-move-option="check"]').hasAttribute('data-checked'))
  }
  await s.browser.click('[data-things-move-confirm]');
  if(fail){
    assert.equal(s.log.calls.length,1);assert.equal(q('[data-things-move-confirm]').disabled,true);
    await s.browser.back()
  }
  await s.close()
}
window.replay=async()=>{
  const callbacks=[];
  for(const test of tests){
    try{await test.run();callbacks.push(test.name)}catch(e){throw Error(test.name+' / '+e.stack)}
    finally{for(const f of test.after)await f()}
  }
  await itemCase();
  await optionsCase(false);await optionsCase(true);
  return {callbacks,traces}
};
