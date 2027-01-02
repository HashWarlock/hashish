// Exercise Pi's own card, side-command and machine list components with
// deterministic host hooks. Buttons and text stand in for the style library.
// No browser hook supplies access, a network endpoint or a real machine.
import {memo,useMemo} from 'react';
import {createRoot} from 'react-dom/client';
import {flushSync} from 'react-dom';

const check=(ok:boolean,msg:string)=>{if(!ok)throw new Error(msg)};
const str=(rules:any)=>rules,int=()=>Number.isSafeInteger,obj=(rules:any)=>rules;
function checkValue(shape:any,v:any){
  const a=shape.terminal;
  if(v&&Object.keys(v).length===2&&typeof v.terminal==='string'&&v.terminal.length>=a.min&&
      v.terminal.length<=a.max&&new RegExp(a.pattern).test(v.terminal)&&shape.window(v.window))return;
  return 'invalid';
}
const styles={lines:'lines',line:'line'},nil=()=>null;
const TerminalToolsKind={name:'pi.terminals.tools'},agentKind=String,agentTool=(_:string,k:string)=>k;
const terminalsPlugin={id:(name:string)=>'pi.terminals.'+name};
const t=(key:string,...args:any[])=>en[key].replace(/\{([01])\}/g,(_:string,i:string)=>args[Number(i)]);
const messages={message:t},useMessages=()=>({t});
const TerminalIcon= nil,AddIcon=nil,OpenInFullIcon=nil;
const CodeSnippet=({children}:any)=><pre>{children}</pre>,Text=CodeSnippet;
const container=({children}:any)=><div>{children}</div>;
const FileCard={Root:container,Title:({children}:any)=><button>{children}</button>,Description:container,
 Actions:container,Icon:nil};
const IconButton=(p:any)=><button {...p}/>;
const Tooltip={Root:container,Trigger:({render}:any)=>render,Portal:nil,Positioner:nil,Popup:nil};
const TerminalsPane={},Terminals={},MachineTerminals={},tools=new Map();
const toolCard=(_:any,name:string,shape:any)=>tools.set(name,shape);
let side=false,selected='',scope:any,listing:any,commands=new Map(),request:any;
const useSessionSide=()=>side?{open:(_:any,id:string)=>{selected=id}}:undefined;
const useHeld=(type:any)=>type===Terminals?
  scope.held?{kind:'ready',held:{plain:{open:async (data:any)=>{request=data;return {terminal:'t9'}}}}}:{kind:'loading'}:
  {kind:'ready',held:{data:{terminals:{rows:listing.rows}},plain:{kill:()=>{}}}};
const useAction=()=>({run:(f:any)=>f({})}),schemeOf=()=>scope.scheme;
const useSessionWhere=()=>scope.machine?{kind:'somewhere',location:{machine:scope.machine,folder:scope.folder}}:{kind:'nowhere'};
const useMachines=()=>({kind:'ready',rows:scope.machines});
const useCommand=(command:any,run:any)=>{if(run)commands.set(command.id,{command,run})};
const useHome=()=>listing.home||undefined;
const useTargetNames=()=>({workspaces:listing.names});
const useLinks=()=>({href:({workspace}:any)=>'#'+workspace});
const useNarrowViewport=()=>true;
const formatTime=(ms:number)=>new Intl.DateTimeFormat('en',{timeZone:'UTC',hour:'numeric',minute:'2-digit'}).format(ms);
const Link=(p:any)=><a {...p}/>,RowHeading=container,RowList=container,RowNote=container,ErrorLine=nil;
const Button=(p:any)=><button aria-label={p['aria-label']}>{p.children}</button>;
const ConfirmPopover=({trigger,title,text}:any)=><div title={title} data-question={text}>{trigger}</div>;
const ValueRow=({data,label,control}:any)=><article {...data}>{label}{control}</article>;

const testCalls=[
 ['open',{name:'dev',command:'npm run dev',match:'ready'}],
 ['open',{}],['send',{window:1,keys:['C-c']}],['send',{window:'dev',keys:['ls -la','Enter','']}],
 ['read',{window:2,match:'tick 6'}],['capture',{window:2,scrollback:10}],['list',{}],['close',{window:3}],
 ['send','{"window":1,"keys":["q"]}'],['send','{"window":1,"keys":["very lo'],
 ['send',{keys:[false,'\t界','"quoted"',2,'a b','Enter'],match:'done'}],['read','[]'],['close','null'],
 ['send',{window:1.5,keys:'ignored'}],['read',{window:false}],
 ['open',{name:'<dev>'},{details:{terminal:'dev',window:3},output:'<b>output</b>'}],
 ['open',{},{details:{terminal:'bad id',window:1},subject:{terminal:'session',window:2},nested:true,reason:'Stopped'}],
 ['open',{},{details:{terminal:'dev'},subject:{terminal:'bad id',window:2}}],
 ['open',{},{details:{terminal:'dev',window:1},subject:{terminal:'other',window:2},output:'ready'}],
 ['open',{},{details:{terminal:'dev',window:'1'}}],
 ['open',{},{details:{terminal:'dev',window:1},hidden:true}],
 ['send',{window:2,keys:['<X>']},{details:{terminal:'dev',window:2}}],
 ['open',{name:'build'},{status:'error',diagnostics:[{severity:'error',message:'Could not open terminal\nNo window 2.'},
  {severity:'warning',message:'ignored'},{severity:'error',message:'Access denied.'}]}],
 ['read',{window:7},{status:'interrupted',output:'log',diagnostics:[{severity:'error',message:'ignored'}]}],
 ['capture',{window:8},{status:'error',nested:true,output:'log',reason:'ignored'}]
] as any[];

(window as any).replay=async()=>{
  const host=document.getElementById('root')!,root=createRoot(host);
  const draw=(element:any)=>flushSync(()=>root.render(element));
  const cards=[],menus=[],panels=[];
  terminalToolCards({});
  for(const [tool,args,props={}] of testCalls){
    side=!props.hidden;selected='';
    const cut=typeof args==='string';
    const call={status:'done',output:'',diagnostics:[],...props,error:props.reason,args:cut?{kind:'cut',text:args}:{kind:'object',value:args}};
    const spec=tools.get(tool);
    const label=spec.describe(call);
    check(spec.running(call).object===label.object,'running');
    const Detail=props.nested?spec.callDetail:spec.detail;
    const Item=props.nested?nil:spec.item??nil;
    draw(<><Detail call={call}/><Item call={call}/></>);
    const action=host.querySelector('[data-terminals-open]') as HTMLButtonElement;
    if(action)action.click();
    const failed=['error','interrupted'].includes(call.status);
    const expected={line:label.object,verb:label.verb,body:host.querySelector('pre')?.textContent??'',failed,
      status:failed?en.statusError:'',standalone:!!spec.standalone,terminal:selected,
      title:action?host.querySelector('button')!.textContent:'',label:action?.getAttribute('aria-label')??'',
      description:action?en.itemOpened:''};
    const input={tool,args:cut?args:JSON.stringify(args),status:call.status,output:call.output,diagnostics:call.diagnostics,
      nested:!!props.nested,reason:props.reason??'',details:JSON.stringify(props.details)??'',subject:JSON.stringify(props.subject)??''};
    cards.push({input,side,expected});
  }
  for(const [held,at,access,scheme] of [
    [true,true,'use','dark'],[true,true,'read','dark'],[true,false,'use','light'],
    [false,true,'use','dark'],[true,true,'none','light'],[true,true,'use','light']
  ]){
    commands.clear();selected='';request=null;
    scope={held,machine:at?'dev':'',folder:at?'/home/test':'',epoch:1,scheme,
      machines:[{machine:'dev',access},{machine:'other',access:'use'}]};
    draw(<TerminalsCommands session="s" open={(id:any)=>{selected=id??'focus'}}/>);
    const expected=[...commands.values()].map(({command:c})=>({id:c.id,title:c.title,key:c.keys?.[0]??''}));
    commands.get('pi.terminals.open').run();
    check(selected==='focus','show side');
    if(commands.has('pi.terminals.new')){
      await commands.get('pi.terminals.new').run();
      check(selected==='t9'&&request.at.folder===scope.folder&&request.scheme===scheme,'new');
    }
    const {scheme:chosen,...input}=scope;
    menus.push({input,expected,scheme:chosen,cols:request?.size.cols??0,rows:request?.size.rows??0});
  }
  const programs=[
    {id:'orphan',name:'',folder:'/cache/a/b/c',started:0,exit_code:4},
    {id:'build',name:'Build',number:2,session:'session1',session_name:'Deploy fix',folder:'/home/test/work/project/service',started:3600000},
    {id:'hidden',number:3,session:'private',folder:'/home/test',started:7200000},
    {id:'old',name:'Legacy',session:'gone',archived:true,folder:'C:\\Projects\\one\\two',started:0,exit_code:0}
  ];
  for(const [editable,rows,home] of [[true,programs,'/home/test'],[false,programs,'/home/test'],[true,[],''],
    [true,[{id:'win',name:'Build',session:'s',session_name:'Builds',folder:'C:\\Dev\\one\\two\\three',started:0}],'C:\\Dev'],
    [true,[{id:'other',name:'Runner',folder:'/',started:3600000},{id:'free',name:'',started:0}],'/']] as any){
    listing={home,names:new Map(),rows:rows.map((r:any)=>{
      return {kept:r.id,name:r.name??'',number:r.number,folder:r.folder,startedAt:r.started,exitCode:r.exit_code??null,
        owner:r.session?{kind:'session',session:r.session,live:!r.archived}:{kind:'lost'}};
    })};
    for(const r of rows)if(r.session_name)listing.names.set(r.session,{name:r.session_name});
    draw(<MachineTerminalsPart workspace="w" machine="dev" readOnly={!editable}/>);
    const items=[...host.querySelectorAll('article')].map(a=>{
      const id=a.getAttribute('data-terminals-kept')!;
      const row=rows.find((r:any)=>r.id===id);
      const second=a.querySelector('.line')!,name=a.querySelector('.lines')!.firstElementChild!.textContent;
      const full=second.getAttribute('title')??'',link=a.querySelector('a');
      const pair=second.textContent!.split(' · ');
      const label=row.session?pair.shift():'';
      const kill=a.querySelector('button')?.getAttribute('aria-label')??'';
      const question=a.querySelector('[data-question]');
      return {id,name,full,group:row.session?'session':'lost',label,session:link?.getAttribute('data-terminals-kept-session')??'',
        state:pair.join(' · '),kill,title:question?.getAttribute('title')??'',explanation:question?.getAttribute('data-question')??''};
    });
    if(!rows.length)check(host.textContent!.includes(t('noKept')),'empty settings');
    panels.push({input:{machine:'dev',epoch:1,home,editable,programs:rows},expected:{items,empty:rows.length?'':en.noKept}});
  }
  root.unmount();
  if(views)await checkBrowser(host);
  return {cards,menus,panels};
};

async function checkBrowser(parent:HTMLElement){
  const ui=(globalThis as any).VroomTerminalUI;
  for(const width of [390,1280]){
    const iframe=document.createElement('iframe');
    iframe.width=String(width);
    parent.append(iframe);
    const doc=iframe.contentDocument!;
    check(doc.documentElement.clientWidth===width,'viewport '+width);
    const css=doc.createElement('style');
    css.textContent=terminalCSS;
    doc.head.append(css);
    const host=document.createElement('div');
    doc.body.append(host);
    const log:any[]=[];
    const listen=(op:string,id:string)=>log.push([op,id]);
    let uiView=ui.mount(host,listen);
    const key=(el:any,key:string,opts:any={})=>el.dispatchEvent(new KeyboardEvent('keydown',
      {key,bubbles:true,cancelable:true,...opts}));
    uiView.card(views.cards[15]);
    const buttons=host.querySelectorAll('button');
    check(buttons[0].textContent==='Terminal 3'&&buttons[1].getAttribute('aria-label')==='Open Terminal 3','card label');
    check(!host.querySelector('b,dev')&&host.querySelector('pre')!.textContent==='<b>output</b>','literal output');
    buttons[0].focus();buttons[1].focus();
    const hint=host.querySelector('[role=tooltip]') as HTMLElement;
    check(!hint.hidden&&hint.textContent==='Open Terminal 3','focus hint');
    key(buttons[1],'Escape');
    check(hint.hidden&&doc.activeElement===buttons[1],'Escape keeps focus');
    buttons[0].click();buttons[1].click();
    check(JSON.stringify(log)==='[["open","dev"],["open","dev"]]','title and icon open');
    uiView.card(views.cards[22]);
    buttons[0].click();
    check(log.length===2&&host.textContent!.includes('Failed')&&host.textContent!.includes('No window 2.'),'diagnostic');
    uiView.card(views.cards[20]);
    check(!host.querySelector('button'),'no link outside side scope');
    for(const mac of [true,false]){
      uiView=ui.mount(host,listen,{mac});
      uiView.commands(views.menus[0]);
      const b=host.querySelector('button')!;
      b.focus();b.click();
      check(log.at(-1)[1]==='pi.terminals.open','Open command');
      const mod=mac?{metaKey:true}:{ctrlKey:true};
      check(!key(b,'T',{...mod,shiftKey:true})&&log.at(-1)[1]==='pi.terminals.new','New shortcut');
      const before=log.length;
      check(key(b,'T',{shiftKey:true,ctrlKey:mac,metaKey:!mac})&&key(b,'t',mod),'unrelated key');
      uiView.commands(views.menus[1]);
      check(key(b,'T',{...mod,shiftKey:true})&&key(host,'t',{...mod,shiftKey:true})&&log.length===before,'read only');
    }
    uiView.settings(views.panels[0]);
    check(!host.textContent!.includes('private')&&!host.querySelector('a'),'no hidden session target');
    const rows=host.querySelectorAll('section');
    check(rows.length===4&&rows[1].querySelectorAll('button').length===1,'hidden session text only');
    rows[0].querySelector('button')!.click();
    check(log.at(-1)[0]==='session'&&log.at(-1)[1]==='session1','session');
    const ask=rows[0].querySelector('[aria-label]') as HTMLButtonElement;
    ask.click();
    check(log.at(-1)[0]==='ask'&&log.at(-1)[1]==='build','ask before dispatch');
    uiView.settings(views.questions[0]);
    check(doc.activeElement!.textContent==='Cancel','safe initial focus');
    key(doc.activeElement,'Escape');
    check(log.at(-1)[0]==='cancel','cancel');
    uiView.settings(views.panels[0]);
    check(doc.activeElement!.getAttribute('aria-label')==='Kill Build · 2','return focus');
    uiView.settings(views.questions[0]);
    const action=host.querySelectorAll('[role=group] button')[1] as HTMLButtonElement;
    action.click();
    check(log.at(-1)[0]==='confirm'&&log.at(-1)[1]===views.questions[0].ticket,'confirmation ticket');
    const last=log.length;
    uiView.settings(views.panels[1]);action.click();ask.click();
    check(!host.querySelector('[role=group],[aria-label]')&&log.length===last,'revoke and remove old commands');
    uiView.settings(views.panels[2]);
    check(host.textContent!.includes(en.noKept),'empty');
    uiView.retire();uiView.card(views.cards[15]);
    check(!host.children.length,'retired UI');
    iframe.remove();
  }
}
