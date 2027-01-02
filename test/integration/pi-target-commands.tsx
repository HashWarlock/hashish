import {useLayoutEffect,createContext,useContext,useCallback,useEffect,useMemo,useState,useRef,memo} from 'react';
import {createRoot} from 'react-dom/client';
import {flushSync} from 'react-dom';

// No open network, browser clipboard, actual grant, or real invitation.
const root=createRoot(document.querySelector('#root')),menu=createRoot(document.body.appendChild(document.createElement('aside')));
const id=x=>x,ids={kind:id,workspace:id,person:id},context={},testApp={},TestApp={},TestChild={};
const tests=[],groups=[],assert={
  equal(x,y,note='equal'){if(x!==y)throw Error(note+' '+JSON.stringify([x,y]))},
  ok(x,note='expected true'){if(!x)throw Error(note)},
  deepEqual(x,y,note){this.equal(JSON.stringify(x),JSON.stringify(y),note)}
};
let suite={before:[],after:[]};
function describe(_,run){
  const old=suite;
  suite={before:[...old.before],after:[...old.after]};
  run();suite=old;
}
const it=(name,run)=>tests.push({...suite,name,run}),beforeEach=f=>suite.before.push(f),afterEach=f=>suite.after.push(f);
const tick=()=>new Promise(done=>setTimeout(done,1));
async function waitFor(f){
  for(let n=0;n<150;n++){try{return await f()}catch{await tick()}}
  return f();
}
const location={origin:'https://pi.test',href:'https://pi.test/'};
let clip='',state;
const navigator={clipboard:{async writeText(value){clip=value},async readText(){return clip}}};
const formatTime=(ms,options)=>new Intl.DateTimeFormat('en-US',options).format(ms);
const formatNumber=n=>String(n);
const thingsPlugin={id:name=>'pi.things.'+name,messages:({en})=>({en,message:k=>en[k]})};
const translate=(k,...args)=>typeof page.en[k]==='function'?page.en[k](...args):page.en[k];
const useMessages=()=>({t:translate}),useNames=()=>({place:(_,v)=>v}),useSetterText=()=>by=>by.name;
const PublicBase={name:'PublicBase'},Apps={},PI_WORKSPACE='pi',INFO=[];
const Base=createContext('ready');
const useHeld=()=>({kind:useContext(Base),held:{data:{base:state.base}}});
const useRegistry=()=>({byId:new Map(state.apps.map(id=>[id,{value:{id,title:id}}]))});
const useRoute=()=>state.route,useLinkHref=()=>id,useMessageText=()=>id;
const none=()=>null,shell=({children,data})=><div {...data}>{children}</div>;
const onPlatform=none,piKeysStandIn=none,LinkIcon=none,DeleteIcon=none,GroupIcon=none,PersonAddIcon=none,ChevronLeftIcon=none;
const SheetFrame=shell,Text=shell,RowNote=shell,RowHeading=shell,RowList=shell,CommandGroup=shell,CommandScopeProvider=shell;
const makeStyles={},styles={},useMainCommandScope=()=>({}),useNarrowViewport=()=>false;
const HoldError=none,PickRow=none,NameInPlace=none,LinkToCopy=none,Button='button';
const ButtonLink=({href,children,...props})=><a {...Object.fromEntries(Object.entries(props).filter(([k])=>k.startsWith('data-')))} href={href}>{children}</a>;
const ErrorLine=({text})=>text?<p data-error-line="">{text}</p>:null;
const PersonRow=({name,data})=><div {...data}>{name}</div>;
const CheckRow=({data,label,onChange,checked})=><label><input type="checkbox" {...data} checked={checked} onChange={e=>onChange(e.target.checked)}/>{label}</label>;
const RowSheet=({children,onClose,data})=><article {...data}>{children({close:onClose})}</article>;
const ValueRow=({data,label,value,description,onChoose,act})=><div {...data} onClick={onChoose}>
  {label}{value}{description}
  {act&&<button {...act.data} onClick={e=>{e.stopPropagation();act.onChoose()}}>{act.label}</button>}
</div>;
const ActRow=ValueRow,ActionRow=ValueRow;
const ConfirmSheet=({children,onConfirm,onClose,data})=><section {...data}>{children}
  <button data-things-confirm-go="" onClick={async()=>{await onConfirm(context);onClose()}}/>
</section>;
const useInviteLinks=()=>({kind:'ready',rows:state.rows});
const useInviteLink=(_,invite)=>({kind:'ready',rows:state.rows.find(r=>r.invite===invite)?.people??[]});
function useDialog(close){
  state.back=close;
  return {sheet:{close},open:true};
}
function ManageDialog({onClose,workspace}){
  useLayoutEffect(()=>{state.log.moves.push({kind:'push'});state.back=onClose},[]);
  return <section data-things-manage="share">{workspace}</section>;
}
function useLinks(){
  const s=state;
  const href=(target,to)=>s.frame+atPath(arrival(target,to,s.drawing));
  return {href,open:target=>s.log.moves.push({kind:'replace',to:href(target)})};
}
function useWorkspace(workspace){
  const s=state;
  const call=method=>async args=>{
    const op={method,params:{workspace},args};
    s.log.calls.push(op);
    const out=await s.answers?.(op);
    if(out===undefined)throw Error('refused');
    return out;
  };
  const share=s.share?Object.fromEntries(['setPrivate','makeGroup','setRole','invite'].map(k=>[k,call(k)])):undefined;
  return {kind:'ready',held:{can:{share},data:{info:s.tree}}};
}
function useAction(){
  const busy=useRef(false),[pending,set]=useState(false),[error,fail]=useState(undefined);
  return {pending,error,async run(fn){
    if(busy.current)return {kind:'busy'};
    busy.current=true;set(true);fail(undefined);
    try{await fn(context);return {kind:'done'}}
    catch(e){fail(e.message);return {kind:'failed'}}
    finally{busy.current=false;set(false)}
  }};
}
const useCommandMenuQuery=()=>'',rankLabel=(q,name)=>Number(name.toLowerCase().includes(q));
const TargetCommands=props=><TargetCommandsView {...props}/>,HostedView=TargetCommands;
function useCommand(command,run){
  if(run)state.commands.set(command.title,{...command,run});
  else state.commands.delete(command.title);
}
function CommandItem({title,onPick}){
  state.roles.set(title,{id:title,title,run:onPick});
  return <button>{title}</button>;
}
const menuRows=()=>[...(state.sub?state.roles:state.commands).keys()];
function openMenu(_,label){
  if(label!=='Log key presses')assert.ok(menuRows().includes(label),label+' among '+menuRows().join(','));
  state.open=true;
}
function menuClosed(){assert.ok(!state.open)}
function pickRow(_,label){
  const s=state,cmd=(s.sub?s.roles:s.commands).get(label);
  assert.ok(cmd,'missing '+label);
  const result=cmd.run();
  if(result?.page){s.sub=true;flushSync(()=>menu.render(result.page));return}
  s.open=false;s.sub=false;s.roles.clear();s.log.moves.push({kind:'traverse'});
  flushSync(()=>menu.render(null));
  const done=Promise.resolve(result).then(r=>{
    if(r?.kind!=='failed')return;
    const note=document.createElement('p');note.dataset.commandFailure=cmd.id;
    note.textContent=cmd.title+" didn't work: action refused";document.body.appendChild(note);
  });
  s.pending.push(done);
}
function pageStandIns({tree,publicBase,answers}){
  clip='';
  const place=tree.children?.[0].children[0]??tree;
  const button=name=>[...document.querySelectorAll('button')].find(n=>n.textContent===name)??null;
  const s=state={tree,rows:tree.invites??[],apps:[],frame:'',baseState:'ready',base:publicBase??null,
    commands:new Map,roles:new Map,log:{calls:[],moves:[]},errors:[],answers,pending:[],share:place.ticks?.includes('share')??false,
    user:{async click(node){assert.ok(node);flushSync(()=>node.click());await tick()}},
    screen:{findByRole:(_,o)=>waitFor(()=>{const b=button(o.name);assert.ok(b);return b}),
      getByRole:(_,o)=>button(o.name),queryByRole:(_,o)=>button(o.name),
      findByText:text=>waitFor(()=>assert.ok(document.body.textContent.includes(text)))},
    frames:{gate(){s.baseState='loading'},held:()=>s.held?[{kind:'hold',contract:PublicBase.name}]:[],
      release(){s.baseState='ready';s.held=false;flushSync(()=>root.render(<Base.Provider key={sequence} value={s.baseState}>{s.node}</Base.Provider>))}},
    render(node){s.node=node;s.held=s.baseState==='loading';flushSync(()=>root.render(<Base.Provider key={++sequence} value={s.baseState}>{node}</Base.Provider>))},
    async close(){
      await Promise.all(s.pending);
      if(s.log.calls.some(c=>c.method==='makeGroup')){
        const move=s.log.moves.find(m=>m.kind==='replace');
        const href=document.querySelector('[data-things-make-group-made]')?.getAttribute('href')??'';
        groups.push({name:s.log.calls[0].args.name,role:s.log.calls[1].args.role,href,
          kind:move?'open':href?'partial':'dismissed',path:move?.to??'',step:move?.kind??''});
      }
      flushSync(()=>{root.render(null);menu.render(null)});
      document.querySelectorAll('[data-command-failure]').forEach(n=>n.remove());
    }
  };
  return s;
}
let sequence=0;
window.replay=async()=>{
  const checks=[];
  for(const test of tests){
    try{for(const init of test.before)await init();await test.run();checks.push(test.name)}
    catch(e){throw Error(test.name+' / '+e.message+' / '+e.stack)}
    finally{for(const end of test.after)await end()}
  }
  assert.equal(groups.length,3);
  const menus=[],offers=[],lists=[],up=[];
  for(const [kind,workspace,key] of [['workspace','pi',''],['workspace','child',''],['thing','child','plan'],
      ['person','child','pat'],['group','child','kids']]){
    const target={kind,workspace,...(key?{[kind]:key}:{})};
    for(const share of [false,true])for(const [base_state,base='',frame=''] of [
      ['loading'],['failed'],['unavailable'],['ready'],['ready','https://public.test/team'],
      ['ready','https://public.test/team','https://shell.test/project']]){
      const s=pageStandIns({tree:{workspace,ticks:share?['share']:[]},publicBase:base||undefined});
      s.baseState=base_state;s.frame=frame;
      s.render(<TargetCommandsView target={target}/>);
      const copy=s.commands.has(CopyLink.title),shared=s.commands.has(ShareTarget.title),invite=s.commands.has(CopyInviteLink.title);
      if(copy)await s.commands.get(CopyLink.title).run();
      menus.push({target:{kind,workspace,id:key},share,base_state,base,frame,copy,shared,invite,href:clip});
      await s.close();
    }
  }
  for(const kind of ['workspace','thing'])for(const role of RUNGS){
    const s=pageStandIns({tree:{workspace:'child',ticks:['share']},answers:()=>({url:'/_pi-roam/invite#synthetic'})});
    s.render(<TargetCommandsView target={{kind,workspace:'child',thing:kind==='thing'?'plan':undefined}}/>);
    pickRow(s,CopyInviteLink.title);
    const roles=menuRows().map(x=>x.toLowerCase());
    pickRow(s,translate(RUNG_WORD[role]));
    await Promise.all(s.pending);
    const {args,params}=s.log.calls[0];
    offers.push({kind,roles,workspace:params.workspace,role:args.role,unlimited:args.uses==='unlimited',
      expires:args.expires,thing:args.target?.thing??'',path:clip.split('#')[0]});
    await s.close();
  }
  const clock=Date.now;
  try{
    const rows=[
      ['z','',2,1,300,'plan','kids'],['b','Open',0,3,300,'plan',''],['c','',1,1,400,'','kids'],
      ['d','Late',2,1,100,'plan','kids'],['e','',1,0,200,'',''],['a','',0,0,300,'other','kids']
    ].map(([invite,note,uses,used,expiresAt,thing,group])=>({invite,note,uses:uses||'unlimited',used,expiresAt,
      role:'viewer',target:thing?{thing,name:thing.toUpperCase()}:null,group:group?{group,name:'Kids'}:null,
      by:{name:'Anna'},people:[]}));
    for(const now of [99,100,300,401])for(const thing of ['','plan'])for(const group of ['','kids']){
      Date.now=()=>now;
      const s=pageStandIns({tree:{workspace:'child',invites:rows}});
      s.render(<LinkRows workspace="child" thing={thing||undefined} group={group||undefined} share={{}}/>);
      const read=bucket=>[...document.querySelectorAll('[data-things-'+bucket+'] [data-things-link]')].map(n=>({
        id:n.dataset.thingsLink,title:n.querySelector('[data-things-link-note]').textContent}));
      const active=read('links'),used=read('used-links'),ids=[...active,...used].map(x=>x.id);
      lists.push({now,thing,group,active,used,next:nextExpiry(rows.filter(r=>ids.includes(r.invite)))??0});
      await s.close();
    }
  }finally{Date.now=clock}
  for(const kind of ['workspace','thing'])for(const from of ['','lab.app','gone.app'])for(const present of [true,false]){
    const s=pageStandIns({tree:{workspace:'child'}});
    const target={kind,workspace:'child',thing:kind==='thing'?'plan':undefined};
    s.route={kind:'target',target,face:{kind:'settings',from:from||undefined}};s.apps=['lab.app'];
    s.render(<SettingsUp target={target} to={{workspace:kind==='thing'?'child':'pi',name:'Place',present}}/>);
    const a=document.querySelector('a');
    up.push({kind,from,present,app:a?.dataset.thingsSettingsBack??'',parent:a?.dataset.thingsSettingsUp??'',
      href:a?.getAttribute('href')??''});
    await s.close();
  }
  return {checks,groups,menus,offers,lists,up};
};
