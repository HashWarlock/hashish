// Browser adapter for the stand-in hosts. The injected command() calls
// the local V process. No permission, ranking, grouping or mutation
// decisions live here. Reuse keyed DOM nodes across worker reports.
export function mountList(){
  const one=(selector,node=document)=>node.querySelector(selector);
  const parts=document.querySelector('main').innerHTML;
  const buttons=()=>one('[data-subagents-summary]');
  let state,after,work=Promise.resolve(),serial=0;
  const enqueue=fn=>{
    const prior=state;
    const next=work.then(fn);
    work=next.catch(error=>prior.errors.push(String(error)));
    return next;
  };
  function make(id='session',answers){
    clearTimeout(after);
    document.querySelector('main').innerHTML=parts;
    one('#commands').replaceChildren();
    one('main').setAttribute('data-coding-session','');
    one('main').removeAttribute('data-transcript-session');
    one('#side').replaceChildren();
    state={id,list:false,menu:false,expanded:false,query:'',errors:[],log:{calls:[],moves:[]},answers,
      rendered:{},last:{},serial:++serial};
    history.replaceState({index:0},'','/review');
    return state;
  }
  function mark(name,id=null){(state.rendered[name]??=[]).push(id);}
  function reconcile(parent,node){
    const old=new Map([...parent.querySelectorAll('li[data-conversation]')].map(r=>[r.dataset.conversation,r]));
    const focused=document.activeElement;
    const input=one('[data-subagents-filter]',parent);
    const newInput=one('[data-subagents-filter]',node);
    if(input&&newInput&&input.value===newInput.value)newInput.replaceWith(input);
    for(const li of node.querySelectorAll('li[data-conversation]')){
      const key=li.dataset.conversation,before=old.get(key);
      if(before&&before.isEqualNode(li)){li.replaceWith(before);continue;}
      mark('AgentRow',key);
      if(!before)continue;
      // A pending action keeps the pressed button and the keyboard focus.
      const previous=one('button+button',before),button=one('button+button',li);
      if(previous&&button&&previous.ariaLabel===button.ariaLabel){
        previous.setAttribute('aria-disabled',button.getAttribute('aria-disabled'));
        button.replaceWith(previous);
      }
    }
    parent.replaceChildren(node);
    if(focused.isConnected&&focused!==document.body)focused.focus({preventScroll:true});
    else if(node.isConnected)node.focus({preventScroll:true});
  }
  function draw(s,frame){
    const old=s.last;
    s.last=frame;
    if(old.summary!==frame.summary){
      mark('SubagentsBarView');mark('SummaryChip');
      one('#summary').innerHTML=frame.summary;
    }
    if(old.list!==frame.list){
      const parent=one('#list');
      if(frame.list){
        const temp=document.createElement('template');
        temp.innerHTML=frame.list;
        reconcile(parent,temp.content.firstElementChild);
      }else parent.replaceChildren();
    }
    if(!frame.summary)s.list=false;
    clearTimeout(after);
    if(frame.after_ms>0)after=setTimeout(()=>{if(state===s)enqueue(refresh);},frame.after_ms+1);
  }
  async function refresh(){
    const s=state;
    const frame=await command('view',{id:s.id,query:s.query,list:s.list,expanded:s.expanded,menu:s.menu});
    if(state!==s)return;
    draw(s,frame);
    if(s.menu)one('[data-choices]').innerHTML=frame.choices;
  }
  async function choose(key,index){
    const s=state;
    const result=index===undefined?await command('pane',{key,id:s.id}):await command('link',{index,id:s.id});
    if(state!==s)return;
    const {session,conversation}=result.target;
    s.open?.(session,conversation);
    s.returnTo=document.activeElement;
    one('#commands').replaceChildren();
    Object.assign(s,{list:false,menu:false,expanded:false,query:''});
    await refresh();
    if(state!==s)return;
    one('#side').innerHTML=result.markup;
    history.pushState({index:history.state.index+1},'','/review'+result.path);
    s.log.moves.push({kind:'push'});
    one('[data-subagents-pane]').focus();
  }
  window.addEventListener('popstate',()=>{
    one('#side').replaceChildren();
    if(state?.returnTo?.isConnected)state.returnTo.focus();
    else buttons()?.focus();
  });
  async function write(button){
    if(button.getAttribute('aria-disabled')==='true')return;
    const all=button.hasAttribute('data-subagents-archive-done');
    const key=button.closest('[data-conversation]')?.dataset.conversation;
    const s=state;
    let next=await command(all?'all':'begin',{id:s.id,key,archive:!button.hasAttribute('data-subagents-restore')});
    while(next&&state===s){
      await refresh();
      const {conversation,archived}=next;
      const call={method:'archiveAgent',args:{conversation,archived}};
      s.log.calls.push(call);
      await s.answers?.(call,{});
      if(state!==s)return;
      next=await command('apply',{id:s.id});
    }
    if(state===s)await refresh();
  }
  const clear=()=>Object.assign(state,{list:false,expanded:false,menu:false,query:''});
  async function close(){
    one('#commands').replaceChildren();
    clear();await refresh();buttons()?.focus();
  }
  async function keys(e){
    if(e.key==='Escape')return close();
    if(e.key.toLowerCase()!=='k'||!(e.ctrlKey||e.metaKey))return;
    e.preventDefault();
    if(one('[data-command-menu]'))return close();
    state.id=document.activeElement?.dataset.in||state.id;
    clear();await refresh();
    one('#commands').innerHTML='<div data-command-menu><input aria-label="Commands"><div data-choices>'+
      state.last.command+'<button data-command-row="Close">Close</button></div></div>';
    one('[data-command-menu] input').focus();
  }
  async function click(target){
    const button=target.closest('button');
    if(button?.hasAttribute('data-agent-link'))return choose(undefined,Number(button.dataset.agentLink));
    if(button?.hasAttribute('data-open'))return choose(button.dataset.open);
    if(button?.hasAttribute('data-open-subagent')){
      state.menu=true;state.query='';await refresh();one('[data-command-menu] input').focus();return;
    }
    if(button?.hasAttribute('data-subagents-summary')){
      if(state.list)return close();
      state.list=true;await refresh();one('[data-subagents-list]')?.focus();return;
    }
    if(button?.hasAttribute('data-subagents-archived-fold')){
      state.expanded=!state.expanded;await refresh();one('[data-subagents-archived-fold]')?.focus();return;
    }
    if(button?.matches('[data-subagents-archive],[data-subagents-restore],[data-subagents-archive-done]')){
      // A held archive must not block reading or a second press.
      const s=state;
      s.saving=write(button).catch(error=>s.errors.push(String(error)));
      return;
    }
    if(state.list&&!target.closest('[data-subagents-list]'))await close();
    if(button?.dataset.commandRow==='Close')await close();
  }
  document.addEventListener('click',e=>enqueue(()=>click(e.target)));
  document.addEventListener('keydown',e=>{
    if(e.key==='Escape'||((e.ctrlKey||e.metaKey)&&e.key.toLowerCase()==='k'))enqueue(()=>keys(e));
  });
  document.addEventListener('input',e=>{
    if(!e.target.matches('[data-subagents-filter],[data-command-menu] input'))return;
    const query=e.target.value;
    enqueue(async()=>{state.query=query;await refresh();});
  });
  const user={
    async click(el){el.focus();el.click();await work;},
    async keyboard(keys){
      const escape=keys==='{Escape}';
      if(!escape&&keys!=='{Control>}k{/Control}')throw Error('Unsupported key '+keys);
      document.activeElement.dispatchEvent(new KeyboardEvent('keydown',{key:escape?'Escape':'k',ctrlKey:!escape,bubbles:true}));
      await work;
    },
    async type(input,text){
      input.focus();
      for(const ch of text){
        input.value+=ch;
        input.dispatchEvent(new InputEvent('input',{data:ch,bubbles:true}));
        await work;
      }
    }
  };
  return {make,refresh,enqueue,user,drain:async()=>{await work;await state.saving;},
    stop:()=>{clearTimeout(after);state=null;}};
}
