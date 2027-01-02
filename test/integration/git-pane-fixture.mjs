// A test-only page host. The V process decides what to read, which
// controls can take input, the current selection and the markup to display.
import {fileURLToPath} from 'node:url';
import {chromium,firefox,webkit} from 'playwright';

export async function replay(body,step){
  const engine=process.env.VROOM_PANE_BROWSER||'chromium';
  const browser=await {chromium,firefox,webkit}[engine].launch({
    headless:true,...(engine==='chromium'?{executablePath:process.env.CHROMIUM_PATH}:{}),
  });
  try{
    const page=await browser.newPage();
    await page.route('**/*',route=>route.abort());
    await page.addStyleTag({path:fileURLToPath(new URL('../../hashish/internal/roomgitpane/pane.css',import.meta.url))});
    await page.exposeFunction('hoverControl',key=>page.locator('[data-vkey="'+key+'"]').hover());
    await page.exposeFunction('nextFrame',step);
    await page.exposeFunction('casePassed',name=>console.log('PASS',name));
    page.on('pageerror',e=>console.error(e));
    return await page.evaluate(run,body);
  }finally{await browser.close();}
}

async function run(body){
  const cases=[],passed=[];
  let cleanup,visible,shift,active;
  const ids={epochMs:x=>x,person:x=>x};
  const describe=(_,fn)=>{cleanup=undefined;fn();};
  const it=(name,fn)=>cases.push({name,fn,cleanup});
  const afterEach=fn=>{cleanup=fn;};
  function normalized(v){
    if(Array.isArray(v))return v.map(normalized);
    return v&&typeof v==='object'?Object.fromEntries(Object.keys(v).sort().map(k=>[k,normalized(v[k])])):v;
  }
  const show=x=>JSON.stringify(normalized(x));
  function ok(x,msg='Assertion failed'){if(!x)throw new Error(msg);}
  const assert={ok,equal:(a,b)=>ok(a===b,show(a)+' differs from '+show(b)),
    notEqual:(a,b)=>ok(a!==b),deepEqual:(a,b)=>ok(show(a)===show(b),show(a)+' differs from '+show(b)),
    match:(a,b)=>ok(b.test(a),show(a)+' does not match '+b)};
  async function waitFor(check){
    const stop=performance.now()+6000;
    for(;;){
      if(active?.error)throw active.error;
      try{return check();}catch(e){if(performance.now()>stop)throw e;}
      await new Promise(r=>setTimeout(r,12));
    }
  }
  // Stable keyed reconciliation retains real browser controls, focus and
  // selections across a new V frame. Never replace an unchanged textarea.
  function paint(parent,next){
    const keys=new Map([...parent.children].filter(n=>n.hasAttribute('data-vkey')).map(n=>[n.dataset.vkey,n]));
    let cursor=parent.firstChild;
    for(const target of [...next.childNodes]){
      const key=target.dataset?.vkey;
      let here=key?keys.get(key):cursor;
      if(here?.nodeName!==target.nodeName||(!key&&here?.dataset?.vkey))here=null;
      if(!here){
        parent.insertBefore(target.cloneNode(true),cursor);
        continue;
      }
      if(cursor!==here)parent.insertBefore(here,cursor);
      if(here.nodeType===3)here.nodeValue=target.nodeValue;
      else{
        for(const a of here.getAttributeNames())if(!target.hasAttribute(a))here.removeAttribute(a);
        for(const a of target.getAttributeNames()){
          if(here.getAttribute(a)!==target.getAttribute(a))here.setAttribute(a,target.getAttribute(a));
        }
        if(here.tagName==='TEXTAREA'){
          if(here!==document.activeElement&&here.value!==target.value)here.value=target.value;
        }else if(here.tagName==='INPUT')here.checked=target.checked;
        else paint(here,target);
      }
      cursor=here.nextSibling;
    }
    while(cursor){const remove=cursor;cursor=cursor.nextSibling;remove.remove();}
  }

  function opened(stack,files=()=>({files:[],folders:[],cut:false}),patch,comments=[],saving){
    const page={log:{calls:[]},errors:[]};
    active=page;
    let pending=Promise.resolve(),closed=false;
    const seen=new Set();
    async function answer(c){
      const method=c.method;
      const at={machine:'slayer',folder:stack.root};
      const range={from:c.range.from,to:c.range.to};
      let args={at,range};
      if(c.folder)args.folder=c.folder;
      if(method==='patch')args={...args,path:c.path,full:c.full};
      if(method==='comment')args={at,body:c.body,anchor:{path:c.path,side:c.side,line:c.line,
        endLine:c.end_line,quote:c.quote,range}};
      if(['reply','edit'].includes(method))args={comment:c.comment,body:c.body};
      page.log.calls.push({method,args});
      const response={op:'result',id:c.id};
      try{
        if(method==='stack'){
          response.stack=stack;
          response.notes=comments.map(note=>({id:note.comment,path:note.anchor.path,
            body:note.body,parent:note.parent,mine:note.author.person==='anna'}));
        }else if(method==='files')response.files=await files(c.folder||undefined);
        else if(method==='patch')response.patch=await patch(c.full);
        else if(['reply','edit'].includes(method))await saving;
      }catch(e){response.failed=String(e.message);}
      if(!closed)post(response);
    }
    function post(event){
      pending=pending.then(async()=>{
        if(closed)return;
        const frame=await window.nextFrame(event);
        const template=document.createElement('template');
        template.innerHTML=frame.markup;
        paint(document.body,template.content);
        if(frame.focus)document.querySelector('textarea[data-key="'+frame.focus+'"]')?.focus();
        for(const c of frame.calls)void answer(c);
        if(visible){
          for(const node of document.querySelectorAll('[data-vcs-file]')){
            const path=node.dataset.vcsFile;
            if(seen.has(path))continue;
            seen.add(path);
            visible(entries=>{if(entries.some(e=>e.isIntersecting))post({op:'visible',path});}).observe(node);
          }
        }
      }).catch(error=>{page.error=error;page.errors.push(String(error));});
    }
    async function settle(){
      for(;;){
        const current=pending;
        await current;
        if(page.error)throw page.error;
        if(pending===current)return;
      }
    }
    function target(e){
      const node=e.target.closest('[data-action]');
      if(!node||node.disabled||node.closest('[inert]')||node.dataset.action==='type')return;
      post({op:node.dataset.action,path:node.dataset.path||'',key:node.dataset.key||'',shift});
    }
    document.body.addEventListener('click',target);
    page.render=()=>post({op:'refresh',key:'new'});
    page.close=async()=>{
      document.body.removeEventListener('click',target);
      await settle();
      closed=true;
      document.body.replaceChildren();
    };
    function matching(role,{name,pressed,checked}={}){
      const selector={button:'button',checkbox:'input[type=checkbox]',textbox:'textarea'}[role];
      return [...document.querySelectorAll(selector)].filter(n=>{
        const title=n.getAttribute('aria-label')||n.textContent;
        return (name===undefined||(name instanceof RegExp?name.test(title):title===name))&&
          (pressed===undefined||n.getAttribute('aria-pressed')===String(pressed))&&
          (checked===undefined||n.checked===checked);
      });
    }
    function byText(text){
      return [...document.querySelectorAll('body *')].find(n=>n.childElementCount===0&&getComputedStyle(n).display!=='none'&&
        (text instanceof RegExp?text.test(n.textContent):text===n.textContent))||null;
    }
    function requireNode(node,message){ok(node,message);return node;}
    const screen={
      getByRole:(r,o)=>requireNode(matching(r,o)[0],r+' '+String(o?.name)+' unavailable'),
      getAllByRole:matching,queryByRole:(r,o)=>matching(r,o)[0]||null,
      findByRole:(r,o)=>waitFor(()=>screen.getByRole(r,o)),queryByText:byText,
      getByText:t=>requireNode(byText(t),'Missing text '+t),findByText:t=>waitFor(()=>screen.getByText(t)),
    };
    page.screen=screen;
    const update=node=>post({op:'type',key:node.dataset.key,value:node.value});
    page.user={
      async click(node){ok(node,'Missing click target');node.click();await settle();},
      async hover(node){
        await window.hoverControl(CSS.escape(node.dataset.vkey));
        await waitFor(()=>ok(getComputedStyle(node.nextElementSibling).display==='block','Tooltip stayed hidden'));
      },
      async clear(node){node.focus();node.value='';update(node);await settle();},
      async type(node,text){node.focus();await page.user.keyboard(text);},
      async keyboard(text){
        if(text==='{Shift>}'||text==='{/Shift}'){shift=text==='{Shift>}';return;}
        const node=document.activeElement;
        ok(node instanceof HTMLTextAreaElement,'Editor did not retain focus');
        if(text.startsWith('{End}')){
          text=text.slice(5);node.setSelectionRange(node.value.length,node.value.length);
        }
        node.setRangeText(text,node.selectionStart,node.selectionEnd,'end');
        update(node);await settle();
      },
    };
    return page;
  }
  const api={assert,ids,describe,it,afterEach,opened,waitFor,context:{}};
  Function(...Object.keys(api),'"use strict";\n'+body)(...Object.values(api));
  for(const item of cases){
    visible=null;shift=false;
    const restore=[];
    try{
      const began=performance.now();
      await item.fn({mock:{method(obj,key,fn){
        const old=obj[key];restore.push(()=>obj[key]=old);obj[key]=fn;
        if(key==='IntersectionObserver')visible=fn;
      }}});
      if(active?.error)throw active.error;
      passed.push({name:item.name,elapsed_ms:Math.round(performance.now()-began)});
      await window.casePassed(item.name);
    }catch(e){throw new Error(item.name+' / '+e.stack+' / '+document.body.innerText.slice(0,250));}
    finally{for(const fn of restore)fn();await item.cleanup?.();}
  }
  return passed;
}
