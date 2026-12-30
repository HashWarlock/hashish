// This file is compiled together with the pinned TSX callbacks in an
// isolated Chromium context. Supply the test's host, DOM queries and
// stand-in transport. Production V and provider_page.js own the UI.
const registered=[];
const context={},fragment=Symbol(),SignInFormView=Symbol(),SignInPressView=Symbol(),SignInResume=Symbol();
const CredentialSignIn={name:'CredentialSignIn'},ids={thing:name=>name};
const OAUTH_CALLBACK_PATH='/x/pi.auth/callback';
const view=(type,props,...children)=>({type,props:props||{},children});
const describe=(_,run)=>run(),it=(name,run)=>registered.push({name,run});
let cleanup;
const afterEach=fn=>{cleanup=fn};
const allow=value=>value,constant=value=>({value}),invalid=(_,text)=>Error(text);
const messages={message:key=>window.labels[key]};
const delay=ms=>new Promise(resolve=>setTimeout(resolve,ms));
function same(a,b){
  if(Object.is(a,b))return true;
  if(!a||!b||typeof a!=='object'||typeof b!=='object'||Object.getPrototypeOf(a)!==Object.getPrototypeOf(b))return false;
  const keys=Object.keys(a);
  return keys.length===Object.keys(b).length && keys.every(k=>Object.hasOwn(b,k)&&same(a[k],b[k]));
}
const assert={
  ok(value,why){if(!value)throw Error(why||'condition failed')},
  equal(a,b,why){if(!Object.is(a,b))throw Error((why||'value')+' expected '+String(b)+' received '+String(a))},
  match(text,re){if(!re.test(text))throw Error('expected '+re+' received '+text)},
  deepEqual(a,b,why){if(!same(a,b))throw Error((why||'structure')+' expected '+JSON.stringify(b)+' received '+JSON.stringify(a))},
};
async function waitFor(fn){
  const end=performance.now()+4500;
  for(;;){
    try{return await fn()}catch(e){
      if(performance.now()>end)throw e;
      await delay(10);
    }
  }
}
function standInValue(value){
  const listeners=new Set();
  return {get value(){return value},watch(){return this},subscribe(fn){listeners.add(fn)},
    set(next){value=next;for(const fn of listeners)fn(next)}};
}
function within(scope){
  function query(selector,test,what,optional=false){
    if(scope.hasAttribute('data-mounting'))throw Error('mount pending');
    const hits=[...scope.querySelectorAll(selector)].filter(test);
    if(!hits.length&&optional)return null;
    if(hits.length!==1)throw Error('found '+hits.length+' for '+what+' in '+scope.textContent?.slice(0,240));
    return hits[0];
  }
  const direct=el=>[...el.childNodes].filter(n=>n.nodeType===Node.TEXT_NODE).map(n=>n.textContent).join('').trim();
  const matches=(s,name)=>name instanceof RegExp ? name.test(s) : name===s;
  const getByRole=(role,{name})=>query({button:'button',textbox:'input[type=text]',link:'a[href]',region:'section[aria-label]'}[role],node=>{
    const label=node.getAttribute('aria-label')||node.labels?.[0]?.textContent||direct(node);
    return matches(label,name);
  },role+' '+name);
  const getByLabelText=name=>query('input',node=>matches(node.labels?.[0]?.textContent,name),name);
  const getByText=(name,optional)=>query('*',node=>matches(direct(node),name),name,optional);
  return {getByRole,getByLabelText,queryByText:name=>getByText(name,true),
    findByRole:(...args)=>waitFor(()=>getByRole(...args)),findByText:name=>waitFor(()=>getByText(name)),
    findByLabelText:name=>waitFor(()=>getByLabelText(name))};
}

// Convert only the provider's messages and prompt shape. No page
// action, retry, visibility or callback decision is made by this shim.
function asStep(attempt,provider){
  const text=said=>said?.kind==='known'?window.labels[said.key].replace('{provider}',provider):said?.text||'';
  const options=values=>(values||[]).map(({option,label})=>({id:option,label:text(label)}));
  const prompt=attempt?.prompt;
  const notes=attempt?.notices||[];
  return {
    url:notes.find(n=>n.type==='auth_url')?.url||'',
    failure:attempt?.failure?.detail||'',
    notice:text(notes.find(n=>n.type==='info')?.said),
    question:prompt?.type||'',label:text(prompt?.said),
    return_to:prompt?.returnTo||'',
    choices:options(prompt?.options),alternatives:options(attempt?.chose?.others),
  };
}
async function pageStandIns({serve,address='http://localhost:8788/'}){
  const log={calls:[]},errors=[];
  const record=call=>log.calls.push(call);
  let provider,holdFailed=false;
  serve[0].serve({serve(contract,factory){
    assert.equal(contract,CredentialSignIn);
    try{provider=factory({},null,null,{})}catch(e){holdFailed=true}
  }},{record});
  const root=document.createElement('div');
  const forms=[],retire=[];
  function attach(el,parent,startedHere=false){
    if(el.type===SignInPressView || el.type===SignInFormView){
      const node=document.createElement('div');
      node.dataset.key='fixture';
      parent.append(node);
      forms.push({el,node,startedHere});
      return;
    }
    let next=parent;
    if(el.type===SignInResume){
      assert.equal(el.props.value,'started-here');
      startedHere=true;
    }else if(el.type!==fragment){
      assert.ok(['section','div'].includes(el.type));
      next=document.createElement(el.type);
      for(const [name,value] of Object.entries(el.props))next.setAttribute(name,value);
      parent.append(next);
    }
    for(const child of el.children)attach(child,next,startedHere);
  }
  document.body.replaceChildren(root);
  let started=false,disposed=false,opened=false,idle=Promise.resolve();
  let current;
  const calls=new Map();
  const rpc=window.providerFixture;
  function dispose(){if(!disposed){disposed=true;for(const leave of retire)leave(new Event('pagehide'))}}
  let activeRequest=Promise.resolve();
  function render(element){
    if(element===null){dispose();return}
    assert.ok(!started);started=true;
    root.setAttribute('data-mounting','');
    attach(element,root);
    const {flow,name}=forms[0].el.props;
    const step=attempt=>asStep(attempt,name);
    const remember=e=>errors.push(String(e));
    function action(c,op,body={}){
      return rpc({op,id:c.id,serial:c.serial,...body});
    }
    async function publish(c,attempt){
      if(attempt.status==='done')return action(c,'finish');
      const shown=step(attempt);
      if(c.published)return action(c,'notice',{value:{step:shown}});
      if(!shown.url&&!shown.question&&!shown.notice)return;
      c.published=true;
      return action(c,'reply',{value:{step:shown}});
    }
    async function invoke(out){
      const c={id:out.id,serial:out.serial,published:false,handling:true};
      current=c;
      const answering=!!out.question;
      if(answering)c.external=calls.get(c.id).external;
      calls.set(c.id,c);
      try{
        if(answering){
          await provider.answer({prompt:provider.attempt.value.prompt.prompt,value:out.value});
        } else {
          const way=out.option?{kind:'option',option:out.option}:{kind:'default'};
          c.external=await provider.start({flow,method:out.method,way});
        }
      }catch(e){
        c.handling=false;
        return action(c,'reply',{value:{rejected:true}});
      }
      c.handling=false;
      if(c.cancelled){
        if(!answering)await provider.cancel({attempt:c.external});
        return;
      }
      return publish(c,provider.attempt.value);
    }
    async function transport(index,_,init){
      if(holdFailed)return new Response('',{status:403});
      const event=JSON.parse(init.body);
      const result=await rpc({op:'event',event,index});
      if(result.cancel){
        const c=calls.get(result.cancel);
        c.cancelled=true;
        if(c.external)await provider.cancel({attempt:c.external});
      }
      if(result.id){
        const pending=invoke(result);
        const ready=await Promise.race([pending,delay(60)]);
        if(ready?.frame?.version)result.frame=ready.frame;
      }
      return new Response(JSON.stringify(result.frame),{status:200});
    }
    function configure({el,startedHere}){
      const {props,children,type}=el;
      const {flow,name,forThing}=props;
      const card=type===SignInPressView;
      const label=card?children[0]({kind:'rest'}).children[0]:(props.label||'Sign in');
      const offered=provider.flows.value.find(item=>item.flow===flow);
      const methods=offered.methods.filter(m=>!props.methods||props.methods.includes(m.method))
        .map(m=>({id:m.method,label:m.label,browser:!!m.browser}));
      return {page:new URL(address).origin,flow,name,label,style:card?'card':(props.press||'button'),methods,
        origins:['https://openrouter.ai','https://claude.ai','https://provider.invalid'],
        started_here:startedHere,thing:forThing?.thing||'',target:forThing?.target||''};
    }
    async function update(attempt){
      if(!current||!attempt)return;
      const c=[...calls.values()].findLast(item=>item.external===attempt.attempt);
      // A provider state broadcast may arrive after V retired its
      // action. Ask the V host which observers may see that signal.
      // It never completes or revives the cancelled local credential.
      if(attempt.status==='done' && c?.cancelled){
        const {watchers}=await action(c,'signal');
        for(const index of watchers)forms[index].el.props.onDone(attempt.attempt);
      }else if(!current.handling&&!current.cancelled){
        await publish(current,attempt);
      }
    }
    async function mount(){
      if(provider){
        const [form,...others]=forms.map(configure);
        const attempt=provider.attempt.value;
        const mounted=await rpc({op:'open',form,others,method:attempt?.method||'',value:{step:step(attempt)}});
        opened=true;
        if(mounted.id){
          current={id:mounted.id,serial:1,external:attempt.attempt,published:true};
          calls.set(current.id,current);
        }
        provider.attempt.subscribe(a=>update(a).catch(remember));
      }
      // The TSX render commits all sibling forms together. Wait until
      // each controller's initial mount has produced its DOM.
      const mounting=[];
      for(const [index,{node,el}] of forms.entries()){
        node.addEventListener('vroom-sign-in',ev=>{
          if(ev.detail)el.props.onDone(calls.get(ev.detail).external);
        });
        // Each real bridge has its own root, lifecycle, and connection.
        const scope={open:(...args)=>window.open(...args),addEventListener:(kind,fn)=>{
          assert.equal(kind,'pagehide');retire.push(fn);
        }};
        const dom={querySelector:s=>{assert.equal(s,'#controls');return node},
          get activeElement(){return document.activeElement},
          createElement:tag=>document.createElement(tag)};
        const send=(...args)=>{
          const promise=transport(index,...args);
          activeRequest=promise;
          promise.catch(e=>{if(!holdFailed)remember(e)});
          return promise;
        };
        Function('window','document','fetch',window.bridge)(scope,dom,send);
        mounting.push(activeRequest);
      }
      await Promise.all(mounting);
      await delay(0);
      root.removeAttribute('data-mounting');
    }
    idle=mount().catch(remember);
  }
  async function settled(){await idle;await activeRequest;await delay(0)}
  function type(field,value){
    field.focus();field.value+=value;
    field.dispatchEvent(new Event('input',{bubbles:true}));
  }
  return {
    log,errors,render,screen:within(root),
    user:{
      async click(el){assert.ok(el);el.focus();el.click();await settled()},
      async type(el,value){type(el,value)},
      async paste(value){type(document.activeElement,value)},
      async clear(el){el.focus();el.value=''},
      async keyboard(text){
        assert.equal(text,'{Escape}');
        document.activeElement.dispatchEvent(new KeyboardEvent('keydown',{key:'Escape',bubbles:true,cancelable:true}));
        await settled();
      },
    },
    async close(){
      dispose();
      await settled();
      if(opened)await rpc({op:'close'});
      assert.deepEqual(errors,[]);
      root.remove();
    },
  };
}
Object.defineProperty(window,'providerCases',{get:()=>registered.map(entry=>entry.name)});
window.providerCase=async i=>{
  try{await registered[i].run()}finally{await cleanup?.()}
};
