// Test-only page and permission fixtures for the pinned Transcript suite.
// Browser DOM and input events are real. The guest is the compiled V host.
// No imports, network requests, or plugin code outside the pinned files.
import assert from 'node:assert/strict';
import {transformSync} from 'esbuild';
import {chromium,firefox,webkit} from 'playwright';

function compile(source){
  const clean=source.replace(/^import [^;]+;/gm,'').replace(/^export /gm,'');
  const code=transformSync(clean,{loader:'tsx',jsxFactory:'mount',jsxFragment:'Fragment',target:'es2022'}).code;
  assert.doesNotMatch(code,/\bimport\s*[('"{}]|\brequire\s*\(/);
  return code;
}
const fixture=name=>'test/'+name+'.test.tsx';

export async function replay(path,step){
  const engine=process.env.HASHISH_READER_ENGINE||'chromium';
  const browser=await {chromium,firefox,webkit}[engine].launch(
    engine==='chromium'?{executablePath:process.env.CHROMIUM_PATH}:{});
  const errors=[];
  try{
    const page=await browser.newPage({serviceWorkers:'block'});
    page.on('pageerror',e=>errors.push(e.message));
    await page.route('**/*',r=>r.abort());
    await page.exposeFunction('eventToV',step);
    const passed=await page.evaluate(runPage,{
      store:compile(path('live-store.ts')),
      suites:['message-sender','live-rows','chat-mode','chat-access.stand-ins'].map(name=>compile(path(fixture(name)))),
    });
    assert.equal(passed.length,9);
    const roles=await runRoles(browser,step,compile(path('test/chat-access.test.ts')),errors);
    assert.deepEqual(errors,[]);
    return [...passed,...roles];
  }finally{await browser.close();}
}

async function runPage({store,suites}){
  function equal(a,b,why=''){
    if(a!==b)throw new Error(why+' expected '+JSON.stringify(b)+' got '+JSON.stringify(a));
  }
  const assert={equal,ok:(value,why)=>equal(!!value,true,why),
    deepEqual:(a,b,why)=>equal(JSON.stringify(a),JSON.stringify(b),why),
    async rejects(request,pattern){
      try{await request;}catch(e){equal(pattern.test(e.message),true,e.message);return;}
      throw new Error('Expected a rejected send');
    }};
  const id=x=>x,context={},ids={workspace:id,session:id,kind:id,person:id,group:id,conversation:id};
  const mount=(type,props,...children)=>({type,props:props||{},children:children.flat()});
  const load=(code,scope,out='undefined')=>Function(...Object.keys(scope),
    '"use strict";\n'+code+'\nreturn '+out+';')(...Object.values(scope));
  const LiveStore=load(store,{},'LiveStore');
  const ChatMember={name:'chat-member'},SessionPresence={name:'presence'};
  const errors=[],passed=[];
  let chain=Promise.resolve();
  function enqueue(fn){
    chain=chain.then(fn).catch(e=>{errors.push(String(e.stack||e));});
    return chain;
  }
  async function waitFor(check){
    const until=performance.now()+15000;
    for(;;){
      await chain;
      if(errors.length)throw new Error(errors.join('\n'));
      try{return check();}catch(e){if(performance.now()>=until)throw e;}
      await new Promise(resolve=>setTimeout(resolve,8));
    }
  }
  // Bind only the writable and derived values used by the test services.
  function service(config,contract){
    let method;
    for(const item of config.serve||[]){
      item.serve({serve:(name,serve)=>{if(name===contract)method=serve;}});
    }
    return (params,invalidate)=>{
      const self={
        writable(value){return {get:()=>value,set(next){value=next;invalidate();}};},
        derive(deps,fn){return {get:()=>fn(deps.map(dep=>dep.get()))};},
      };
      return method(params,{},null,self);
    };
  }
  function walk(node,name){
    if(!node?.children)return;
    if(node.type===name)return node;
    for(const child of node.children){const hit=walk(child,name);if(hit)return hit;}
  }
  async function pageStandIns(config){
    await eventToV({op:'reset'});
    const changed=[];
    let off;
    const root=document.body.appendChild(document.createElement('main'));
    function render(node){
      const line=walk(node,'SenderLine');
      if(line){
        assert.equal(typeof node.props.value,'function');
        enqueue(async()=>{
          root.innerHTML=(await eventToV({op:'sender',sender:line.props.sender})).markup;
          root.querySelector('button')?.addEventListener('click',e=>node.props.value(e.currentTarget.dataset.transcriptSenderOpen));
        });
        return;
      }
      if(node.type==='Transcript'){
        const live=node.props.value.model.live;
        const keys=new Set(node.children.filter(child=>child.type==='QueuedRow').map(child=>child.props.item));
        const nodes=new Map();
        const me=document.createElement('output');
        me.dataset.me='';
        me.textContent='person';
        root.append(me);
        const flush=()=>{
          const items=live.get('queued').filter(item=>keys.has(item.id))
            .map(({id,mode,content})=>({id,mode,parts:[{text:content}]}));
          enqueue(async()=>{
            const {queue}=await eventToV({op:'queue',reader:'anna',items});
            for(const id of queue.remove){
              nodes.get(id).remove();nodes.delete(id);changed.push(String(id));
            }
            for(const {id,markup} of queue.render){
              const tpl=document.createElement('template');
              tpl.innerHTML=markup;
              const next=tpl.content.firstElementChild;
              if(nodes.has(id))nodes.get(id).replaceWith(next);
              else root.append(next);
              nodes.set(id,next);
              changed.push(String(id));
            }
            assert.deepEqual([...root.querySelectorAll('[data-queued]')].map(x=>Number(x.dataset.queued)),queue.order);
            assert.equal(root.querySelectorAll('[data-queued-note]').length,1);
            assert.equal(root.querySelector('[data-queued-note]').parentElement,root.lastElementChild);
          });
        };
        off=live.subscribe('queued',flush);
        flush();
        return;
      }
      const {person:reader}=node.props;
      const button=document.createElement('button'),counter=document.createElement('p');
      root.append(counter,button);
      const presence=service(config,SessionPresence)({},()=>refresh(false));
      function refresh(toggle){
        const count=presence.count.get(),first=presence.first.get().map(p=>p.person);
        return enqueue(async()=>{
          const {composer}=await eventToV({op:'presence',reader,count,first,toggle});
          counter.dataset.count=String(count);
          button.dataset.mode=composer.toggle||'undecided';
        });
      }
      button.onclick=()=>refresh(true);
      refresh(false);
    }
    return {render,errors,rendered(name){assert.equal(name,'QueuedRow');return changed.splice(0);},
      user:{async click(button){button.click();await chain;}},
      async close(){off?.();await chain;root.remove();}};
  }

  async function transcriptWorld(config){
    const [key]=Object.keys(config.storage);
    const {value,version}=JSON.parse(config.storage[key]);
    await eventToV({op:'reset',slot:{key,version,value}});
    const open=service(config,ChatMember);
    const root=document.body.appendChild(document.createElement('main'));
    const field=document.createElement('div'),send=document.createElement('button');
    field.setAttribute('role','textbox');
    field.setAttribute('aria-label','Message');
    field.setAttribute('data-message','');
    field.setAttribute('contenteditable','true');
    send.textContent='Send';
    send.disabled=true;
    root.append(field,send);
    const active=new Map(),released=[],calls=[];
    let people=[],gated=false,current,custom,closed=false;
    for(const {facet} of config.facets||[]){
      facet({},{contribute(_,[fn]){custom=fn;}});
    }
    async function submit(requested){
      const reply=await eventToV({op:'submit',requested});
      if(reply.failure)throw new Error(reply.failure);
      calls.push({method:'submit',args:{to:reply.sent}});
      field.textContent='';
    }
    function paint(composer){
      current=composer;
      send.disabled=!composer.destination||field.textContent==='';
      field.setAttribute('aria-placeholder',composer.pending?'Loading':
        composer.destination==='people'?'Message the people here… @Pi asks Pi':'Message Pi…');
      if(custom){
        const child=custom({chat:composer.toggle?{on:composer.toggle==='on'}:undefined,
          send:(_,how)=>submit(how.to)});
        root.dataset.replacement=child.props['data-replacement'];
      }
    }
    function refresh(){
      return enqueue(async()=>{
        for(let pass=0;pass<18;pass++){
          const answers=gated?[]:[...active].map(([id,source])=>({id,result:source.get()}));
          const {plan,composer}=await eventToV({op:'chat',parties:people,answers});
          for(const id of plan.release){
            assert.ok(active.delete(id),'release must name a live lookup');
            released.push({kind:'release',id});
          }
          for(const {id,question} of plan.hold){
            assert.ok(!active.has(id));
            active.set(id,open(question,refresh).result);
          }
          paint(composer);
          if(gated||plan.access!=='loading')return;
        }
        throw new Error('Chat checks did not settle');
      });
    }
    field.oninput=()=>paint(current);
    field.onkeydown=e=>{
      if(e.key!=='Enter')return;
      e.preventDefault();
      if(!send.disabled)enqueue(()=>submit(current.destination));
    };
    const role=(kind,{name})=>{
      const element=kind==='textbox'?field:send;
      equal(element.getAttribute('aria-label')||element.textContent,name);
      return element;
    };
    const page={
      errors,log:{calls},host:{drain:()=>chain},
      behavior:{setPeople(_,list){people=list.map(({party})=>({kind:party.kind,id:party.group||party.person}));}},
      frames:{
        gate(name){equal(name,ChatMember.name);gated=true;},
        release(){if(gated&&!closed){gated=false;refresh();}},
        holds:()=>[...active.keys()].map(id=>({contract:ChatMember.name,id})),sent:()=>released,
      },
      screen:{async findByRole(...args){await chain;return role(...args);},getByRole:role},
      user:{
        async click(node){node.focus();node.click();},
        async keyboard(keys){
          for(const match of keys.matchAll(/\{(?:(Alt|Control)>\}\{)?Enter\}/g)){
            field.dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',bubbles:true,cancelable:true,
              altKey:match[1]==='Alt',ctrlKey:match[1]==='Control'}));
            await chain;
          }
        },
      },
    };
    return {page,show:refresh,async close(){closed=true;await chain;root.remove();}};
  }
  function insertText(field,text){
    field.textContent=text;
    field.dispatchEvent(new InputEvent('input',{data:text,bubbles:true}));
  }
  for(const code of suites){
    const cases=[];
    let cleanup;
    load(code,{assert,ids,context,waitFor,mount,Fragment:'fragment',LiveStore,ChatMember,SessionPresence,
      defineFacet:id,constant:value=>({get:()=>value}),allow:id,partyKey:p=>p.group||p.person,
      sessionOf:id,agentOf:()=> 'agent',heldProbe:id,...(code.includes('const ANNA =')?{}:{ANNA:'anna'}),party:(person,name)=>({name,party:{kind:'person',person}}),
      pageStandIns,transcriptWorld,insertText,Components:{},componentOf:(_,fn)=>fn,Composer:{},
      TranscriptContext:'Transcript',QueuedRow:'QueuedRow',Message:{Root:'Root'},OpenConversationProvider:'Open',
      MessageSenderLine:'SenderLine',describe:(_,fn)=>fn(),afterEach:fn=>{cleanup=fn;},
      it:(name,fn)=>cases.push({name,fn,cleanup})});
    for(const test of cases){
      try{
        await test.fn();
        await chain;
        assert.deepEqual(errors,[]);
        passed.push(test.name);
      }catch(e){throw new Error(test.name+' — '+String(e.message)+' '+String(e.stack));}
      finally{await test.cleanup?.();}
    }
  }
  return passed;
}

// The two role-change callbacks use the compiled native resolver for
// item, workspace, inherited, group and explicit deny decisions. The
// fixture only records synthetic writes and mounts each response.
async function runRoles(browser,step,body,errors){
  const tests=[];
  async function codingWorld(viewport){
    const page=await browser.newPage({viewport,serviceWorkers:'block'});
    page.on('pageerror',e=>errors.push(e.message));
    await page.route('**/*',r=>r.abort());
    await step({op:'reset'});
    const grants=new Map(),members=new Map();
    let opened=false;
    async function refresh(toggle=false){
      if(!opened)return;
      const parties=new Map();
      for(const {party} of grants.values())parties.set(party,{kind:members.has(party)?'group':'person',id:party});
      const {composer}=await step({op:'roles',toggle,parties:[...parties.values()],
        grants:[...grants.values()],members:Object.fromEntries(members)});
      await page.evaluate(({toggle,destination})=>{
        const field=document.querySelector('[data-message]');
        field.setAttribute('aria-placeholder',destination==='people'?'Message the people here… @Pi asks Pi':'Message Pi…');
        const button=document.querySelector('button');
        if(toggle)button.dataset.composerChatMode=toggle;
        else delete button.dataset.composerChatMode;
      },composer);
    }
    function role({workspace,thing,party,role}){
      const at=thing||workspace,id=party.group||party.person,key=JSON.stringify([at,id]);
      if(role)grants.set(key,{at,party:id,role});
      else grants.delete(key);
    }
    const commands={
      createPerson:({name})=>name.toLowerCase(),
      makeWorkspaceGroup:({name})=>{members.set(name,[]);return name;},
      addToGroup({group,person}){members.get(group).push(person);},
      removeFromGroup({group,person}){members.set(group,members.get(group).filter(p=>p!==person));},
      setRole:role,unsetRole:role,
    };
    await page.exposeFunction('toggleChat',()=>refresh(true));
    const api={
      evaluate:code=>page.evaluate(code),click:selector=>page.click(selector),
      wait:async code=>{const handle=await page.waitForFunction(code,null,{timeout:12000});await handle.dispose();},
    };
    return {deployFix:'deploy',p3:'product',pi:'pi',at:p=>p,
      page:{browser:api,server:{host:{}},async open(){
        await page.setContent('<button></button><div data-message></div><input data-composer-attach>');
        await page.evaluate(()=>{document.querySelector('button').onclick=()=>toggleChat();});
        opened=true;await refresh();
      }},
      async store(fn){const result=await fn(commands,{});await refresh();return result;},
      close:()=>page.close()};
  }
  const scope={assert,context:{},codingWorld,agentThingOf:()=> 'agent',BY:{},BROWSER_SKIP:false,
    DESKTOP:{width:1440,height:900},PHONE:{width:390,height:844},noErrors:()=>assert.deepEqual(errors,[]),
    describe:(_,config,fn)=>{assert.equal(config.skip,false);fn();},it:(name,fn)=>tests.push({name,fn})};
  Function(...Object.keys(scope),'"use strict";\n'+body)(...Object.values(scope));
  for(const {fn} of tests)await fn();
  return tests.map(test=>test.name);
}
