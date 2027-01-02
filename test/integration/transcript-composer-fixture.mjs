// Only the test adapter can load source callbacks or create simulated
// keyboard events. Send, queue, alternate destination, IME, stop and
// redraw decisions go to the same WebAssembly shipped to session hosts.
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {transformSync} from 'esbuild';
import {chromium,firefox,webkit} from 'playwright';

export async function replay(read,keyBindings){
  const cases=['keys','sends','notice'].map(name=>{
    const code=read('test/composer-'+name+'.test.tsx').replace(/^import [^;]+;/gm,'');
    const js=transformSync(code,{loader:'tsx',jsxFactory:'mount',target:'es2022'}).code;
    assert.doesNotMatch(js,/\bimport\s*[('"{}]|\brequire\s*\(/);
    return js;
  });
  const engine=process.env.HASHISH_READER_ENGINE||'chromium';
  const browser=await {chromium,firefox,webkit}[engine].launch(engine==='chromium'?{executablePath:process.env.CHROMIUM_PATH}:{});
  try {
    const page=await browser.newPage({serviceWorkers:'block'});
    const errors=[];
    page.on('pageerror',error=>errors.push(error.message));
    await page.route('**/*',route=>route.abort());
    const code=readFileSync(new URL('../../hashish/internal/canvas/prompt.js',import.meta.url),'utf8');
    await page.addScriptTag({content:code});
    const results=await page.evaluate(run,{cases,keyBindings});
    assert.deepEqual(errors,[]);
    return results;
  } finally {await browser.close();}
}

async function run({cases,keyBindings}){
  const id=x=>x,ids={workspace:id,session:id,kind:id,person:id},context={};
  function equal(a,b,why=''){
    if(a!==b)throw new Error(why+' expected '+JSON.stringify(b)+' got '+JSON.stringify(a));
  }
  const assert={equal,ok:(check,why)=>equal(!!check,true,why),
    deepEqual:(a,b,why)=>equal(JSON.stringify(a),JSON.stringify(b),why)};
  const mount=(type,props,...children)=>({type,props:props||{},children});
  const fireEvent={keyDown(field,init){
    const e=new KeyboardEvent('keydown',{...init,bubbles:true,cancelable:true});
    if(init.keyCode!==undefined)Object.defineProperty(e,'keyCode',{value:init.keyCode});
    return field.dispatchEvent(e);
  }};
  function insertText(field,text){
    field.textContent+=text;
    field.dispatchEvent(new InputEvent('input',{data:text,bubbles:true}));
  }
  async function waitFor(check){
    const until=performance.now()+6000;
    for(;;){
      try{return check();}catch(e){if(performance.now()>until)throw e;}
      await new Promise(r=>setTimeout(r,8));
    }
  }
  const recorded=[];
  // The test page supplies matches from the actual command declarations
  // and key rule contributions. Only Win32 is selected by these cases.
  const KeyRules={};
  function registry(config){
    const entries=new Map(Object.entries(keyBindings).map(([name,keys])=>[name,new Set(keys)]));
    for(const {facet} of config.facets||[]){
      facet({},{contribute(target,{person}){
        equal(target,KeyRules);
        for(const [name,{add,remove}] of person){
          const keys=entries.get(name);
          for(const key of remove)keys.delete(key);
          for(const key of add)keys.add(key);
        }
      }});
    }
    return e=>{
      const key=(e.ctrlKey?'mod+':'')+(e.altKey?'alt+':'')+(e.shiftKey?'shift+':'')+e.key.toLowerCase();
      const matches=name=>entries.get('pi.transcript.'+name).has(key);
      return {send:matches('send'),queue:matches('queue'),other:matches('send-other'),
        toggle:matches('chat-mode'),stop:matches('stop')};
    };
  }
  function pageStandIns(config){
    const matches=registry(config),errors=[],renders=[];
    const panel=document.createElement('main'),header=document.createElement('section');
    const field=document.createElement('div'),button=document.createElement('button');
    field.dataset.message='';
    field.contentEditable='true';
    field.setAttribute('role','textbox');
    field.setAttribute('aria-label','Message');
    panel.append(header,field,button);
    document.body.append(panel);
    let props,mode='solo',toggle;
    const state=()=>({mode,empty:field.textContent.length===0,running:!!props?.stop,
      content:field.textContent.trim().length>0,pending:false,failed:false,grant:true});
    const host=VroomPrompt.session(state);
    function refresh(){
      const view=state();
      const action=VroomPrompt.sessionKey({key:'Escape'},{stop:true},view);
      button.removeAttribute('data-composer-stop');
      button.removeAttribute('data-composer-send');
      if(action==='stop'){
        button.dataset.composerStop='';button.textContent='Stop';button.disabled=false;
      }else{
        button.dataset.composerSend='';button.textContent='Send';button.disabled=!VroomPrompt.delivery('send',view);
      }
      if(toggle)toggle.dataset.composerChatMode=mode==='chat'?'on':'off';
    }
    function submit(command){
      if(command==='toggle'){
        mode=mode==='chat'?'direct':'chat';
      }else if(command==='stop'){
        host.stop()?.catch(e=>errors.push(String(e)));
      }else{
        const request=host.send(command,[field.textContent]);
        if(request){
          field.textContent='';
          request.catch(e=>errors.push(String(e)));
        }
      }
      refresh();
    }
    button.onclick=()=>submit(button.hasAttribute('data-composer-stop')?'stop':'send');
    field.oninput=refresh;
    field.onkeydown=e=>{
      const action=VroomPrompt.sessionKey(e,matches(e),state());
      if(action==='pass')return;
      e.preventDefault();
      if(action!=='consume')submit(action);
    };
    function render(view){
      if(view.type.name==='WithChat'&&!toggle){
        mode='chat';
        toggle=document.createElement('button');
        toggle.onclick=()=>submit('toggle');
        panel.append(toggle);
      }
      props=view.props;
      if(!host.update(props))return;
      renders.push(props.draft);
      header.replaceChildren();
      if(props.header){
        const slot=document.createElement('div');
        slot.dataset.composerState='';
        slot.textContent=props.header.children[0].children.join('');
        header.append(slot);
      }
      if(props.notice){
        const box=document.createElement('div'),close=document.createElement('button');
        box.dataset.notice='negative';
        close.setAttribute('aria-label','Dismiss');
        close.onclick=()=>host.dismiss();
        box.append(props.notice.text,close);
        header.append(box);
      }
      refresh();
    }
    return {errors,render,rendered(name){equal(name,'DraftRoot');return renders.splice(0);},
      screen:{findByRole(role,{name}){
        equal(field.getAttribute('role'),role);equal(field.getAttribute('aria-label'),name);return field;
      }},
      user:{async click(target){target.focus();target.click();},
        async keyboard(keys){
          const ctrlKey=keys.includes('{Control>}'),shiftKey=keys.includes('{Shift>}'),altKey=keys.includes('{Alt>}');
          const key=keys.includes('[Period]')?'.':keys.includes('{Escape}')?'Escape':'Enter';
          assert.ok(keys.includes('{Enter}')||key!=='Enter',keys);
          const pass=fireEvent.keyDown(field,{key,code:key==='.'?'Period':key,ctrlKey,shiftKey,altKey});
          if(pass&&key==='Enter'&&!ctrlKey&&!altKey)insertText(field,'\n');
        }},
      async close(){host.detach();panel.remove();await Promise.resolve();assert.deepEqual(errors,[]);}};
  }
  for(const body of cases){
    const tests=[];
    let setup,cleanup;
    const scope={assert,context,ids,waitFor,mount,insertText,fireEvent,KeyRules,
      pageStandIns,MessageComposer:{},Notice:{Root:{},Title:{}},defineFacet:id,
      onPlatform:name=>equal(name,'Win32'),beforeEach:fn=>{setup=fn;},afterEach:fn=>{cleanup=fn;},
      describe:(_,fn)=>fn(),it:(name,fn)=>tests.push({name,fn})};
    Function(...Object.keys(scope),'"use strict";\n'+body)(...Object.values(scope));
    for(const {name,fn} of tests){
      try{await setup?.();await fn();recorded.push(name);}
      catch(e){throw new Error(name+' — '+e.message+' '+e.stack);}
      finally{await cleanup?.();}
    }
  }
  return recorded;
}
