// Browser adapter. Mount a single authenticated V projection. The supplied
// transport must resolve to a fresh projection from that same held screen.
// Keep credentials, permissions, board state and edit decisions on the host.
export function mountBoard(root, initial, dispatch, options = {}) {
  const get = selector => root.querySelector(selector);
  const surface = get('[data-canvas-surface]'), layer = surface.querySelector('g');
  const preview = get('.vb-preview polyline'), tools = get('.vb-tools'), stage = get('.vb-stage');
  const people = get('[data-canvas-who]'), dialog = get('dialog');
  const life = new AbortController(), {signal} = life;
  const listen = (node, name, fn, opts = {}) => node.addEventListener(name, fn, {...opts, signal});
  let state, closed = false, editor, finishing = false, moving = false, task = Promise.resolve();
  const active = new Map();
  const widths = {thin:2, medium:4, thick:8};
  const paths = {
    pen:'M4 16 16 4a2.8 2.8 0 0 1 4 4L8 20l-5 1zM14 6l4 4',
    text:'M5 7V4h14v3M12 4v16M8 20h8',
    eraser:'M9 20 3 14l11-11 7 7-10 10H9zm-1-11 7 7m-5 4h11',
    undo:'M9 5 3 11l6 6m-6-6h11q7 0 7 8',
    redo:'M15 5l6 6-6 6m6-6H10q-7 0-7 8'
  };
  function buildTools() {
    const separator = () => tools.append(Object.assign(document.createElement('span'), {className:'vb-sep'}));
    function button(key, value, title) {
      const b = document.createElement('button');
      b.type='button'; b.dataset[key]=value; b.title=title; b.setAttribute('aria-label',title);
      tools.append(b);return b;
    }
    for (const [key,title] of [['pen','Pen (P)'],['text','Text (T)'],['eraser','Eraser (E)']]) {
      button('tool',key,title).innerHTML='<svg viewBox="0 0 24 24"><path d="'+paths[key]+'"/></svg>';
    }
    separator();
    for (const color of ['ink','gray','red','orange','yellow','green','blue','violet']) {
      const b=button('color',color,'Color · '+color);
      b.className='vb-'+color;b.append(document.createElement('i'));
    }
    separator();
    for (const stroke in widths) {
      const b=button('stroke',stroke,'Stroke · '+stroke);
      b.style.setProperty('--size',(widths[stroke]+2)+'px');b.append(document.createElement('i'));
    }
    separator();
    for (const key of ['undo','redo']) {
      const b=button(key==='undo'?'canvasUndo':'canvasRedo','',key==='undo'?'Undo':'Redo');
      b.innerHTML='<svg viewBox="0 0 24 24"><path d="'+paths[key]+'"/></svg>';
    }
  }
  function finish() {
    if (!editor || finishing) return;
    finishing=true;
    send({action:'finish', text:editor.value});
  }
  function syncEditor(info) {
    if (!info) {
      const focus=editor && editor===document.activeElement;
      const old=editor;editor=undefined;old?.remove();finishing=false;
      if (focus) surface.focus({preventScroll:true});
      return;
    }
    if (!editor) {
      finishing=false;
      const field=editor=document.createElement('textarea');
      field.setAttribute('aria-label',info.shared?'Edit board text':'Board text');
      field.setAttribute('data-canvas-text-editor','');
      if (info.shared) field.setAttribute('data-canvas-shared-text',info.id);
      field.className='vb-'+info.color;field.value=info.text;
      field.rows=2;field.cols=22;field.maxLength=4000;
      field.addEventListener('input',()=>{ if(!finishing && field===editor) send({action:'type',text:field.value}); });
      field.addEventListener('blur',()=>{ if(field===editor) finish(); });
      field.addEventListener('keydown',event=>{
        if (event.key==='Escape' && !event.isComposing) {event.preventDefault();finish();}
      });
      stage.append(field);field.focus({preventScroll:true});
    }
    editor.style.left=info.x+'px';editor.style.top=info.y+'px';editor.style.fontSize=info.size+'px';
  }
  function show(next) {
    if (closed) return;
    if (!next || !next.tab || (state && (state.tab!==next.tab || next.serial<state.serial))) throw Error('Expired screen');
    const prev=state; state=next;
    const {x,y,zoom:z}=next.camera;
    layer.setAttribute('transform','scale('+z+') translate('+(-x)+' '+(-y)+')');
    if (next.items!==prev?.items) layer.innerHTML=next.items;
    if (next.people!==prev?.people) people.innerHTML=next.people;
    let step=24*z;while(step<12)step*=2;
    surface.style.backgroundSize=step+'px '+step+'px';
    surface.style.backgroundPosition=(-x*z-step/2)+'px '+(-y*z-step/2)+'px';
    surface.style.cursor=next.tool==='hand'?'grab':next.tool==='text'?'text':'crosshair';
    get('[data-zoom=reset]').textContent=Math.round(z*100)+'%';
    get('[data-count]').textContent=next.count+(next.count===1?' item':' items');
    const empty=get('.vb-empty');
    empty.hidden=!!next.count || !!next.editor;
    empty.textContent=next.draw?'Draw with the pen, or write a text.':'This board is empty. You have view access.';
    if (next.draw && !tools.childElementCount) buildTools();
    if (!next.draw) tools.replaceChildren();
    tools.hidden=!next.draw;
    if (next.draw) {
      for (const k of ['tool','color','stroke']) for (const b of tools.querySelectorAll('[data-'+k+']')) {
        b.setAttribute('aria-pressed',String(b.dataset[k]===next[k]));
      }
      get('[data-canvas-undo]').disabled=!next.undo;
      get('[data-canvas-redo]').disabled=!next.redo;
    }
    get('[data-canvas-clear]').hidden=!next.wipe;
    if (next.confirmation && !dialog.open) dialog.showModal();
    if (!next.confirmation && dialog.open) dialog.close();
    if (prev && next.revision!==prev.revision) get('.vb-announce').textContent='Board updated. '+get('[data-count]').textContent+'.';
    syncEditor(next.editor);
  }
  function close() {
    if (closed) return;
    closed=true;life.abort();observer.disconnect();active.clear();
    editor=undefined;
    if(dialog.open)dialog.close();
    root.replaceChildren();
    state=undefined;
  }
  function fail() {
    close();
    root.setAttribute('role','alert');
    root.textContent='Board unavailable. Reopen the board to check your access.';
  }
  function send(event) {
    task=task.then(async()=>{
      if (closed) return;
      const value=await dispatch({tab:state.tab,serial:state.serial,event});
      show(value);
    }).catch(fail);
    return task;
  }
  const center=()=>({x:surface.clientWidth/2,y:surface.clientHeight/2});
  const zoom=key=>send({action:'zoom',factor:key==='reset'?1/state.camera.zoom:key==='in'?1.25:0.8,...center()});
  listen(root,'click',event=>{
    const b=event.target.closest('button');
    if (!b || b.disabled || !root.contains(b)) return;
    const d=b.dataset;
    for(const action of ['tool','color','stroke']) if(action in d) return send({action,value:d[action]});
    if('zoom' in d) return zoom(d.zoom);
    if('canvasPresent' in d) return send({action:'follow',value:d.canvasPresent});
    if('thingsConfirmGo' in d) return send({action:'clear',confirmation:state.confirmation});
    for(const [k,action] of [['fit','fit'],['canvasUndo','undo'],['canvasRedo','redo'],['canvasClear','ask'],['cancel','cancel']]){
      if(k in d)return send({action});
    }
  });
  listen(dialog,'cancel',e=>{e.preventDefault();send({action:'cancel'});});
  listen(root,'keydown',e=>{
    if (e.target===editor || dialog.open || e.isComposing || e.altKey) return;
    const k=e.key.toLowerCase(), mod=e.metaKey||e.ctrlKey;
    if (k===' ' && !e.target.closest('button')) {e.preventDefault();moving=true;return;}
    if (k==='escape') {active.clear();preview.removeAttribute('points');return;}
    const tool={p:'pen',t:'text',e:'eraser'}[k];
    if (state.draw && tool && !mod) send({action:'tool',value:tool});
    else if (mod && state.draw && (k==='z'||k==='y')) {
      const action=k==='y'||e.shiftKey?'redo':'undo';
      if(state[action])send({action});
    } else if(e.shiftKey && (e.code==='Digit1'||k==='!'))send({action:'fit'});
    else if (['+','=','-','0'].includes(k))zoom(k==='0'?'reset':k==='-'?'out':'in');
    else return;
    e.preventDefault();
  });
  listen(root,'keyup',e=>{if(e.key===' ')moving=false;});
  listen(window,'blur',()=>{moving=false;active.clear();preview.removeAttribute('points');});
  function point(e) {
    const box=surface.getBoundingClientRect();
    return [e.clientX-box.left,e.clientY-box.top];
  }
  let pan=false;
  listen(surface,'pointerdown',e=>{
    if (e.button>1 || active.size>=2) return;
    e.preventDefault();
    if (editor) {finish();return;}
    surface.focus({preventScroll:true});
    if(e.isTrusted)surface.setPointerCapture(e.pointerId);
    active.set(e.pointerId,point(e));
    if(active.size===1) pan=moving || e.button===1;
    if(active.size===2)preview.removeAttribute('points');
    preview.setAttribute('stroke','var(--'+state.color+')');
    preview.setAttribute('stroke-width',widths[state.stroke]*state.camera.zoom);
  });
  function add(e) {
    const path=active.get(e.pointerId);
    if (!path) return;
    const [x,y]=point(e);
    if (x!==path.at(-2)||y!==path.at(-1))path.push(x,y);
    if (path.length>32768){active.clear();preview.removeAttribute('points');return;}
    return path;
  }
  listen(surface,'pointermove',e=>{
    const path=add(e);
    if(path && !pan && active.size===1 && state.tool==='pen')preview.setAttribute('points',path.join(' '));
  });
  listen(surface,'pointerup',e=>{
    if (!add(e))return;
    const [points,second]=active.values();
    active.clear();preview.removeAttribute('points');
    send({action:'gesture',points,pan,fingers:second?2:1,...(second?{second}:{})});
  });
  for (const type of ['pointercancel','lostpointercapture']) listen(surface,type,e=>{
    if(!active.has(e.pointerId))return;
    active.clear();preview.removeAttribute('points');
  });
  listen(surface,'wheel',e=>{
    e.preventDefault();const [x,y]=point(e);
    if(e.ctrlKey || e.metaKey) send({action:'wheel',x,y,delta:Math.max(-2000,Math.min(2000,e.deltaY))});
    else send({action:'pan',x:-e.deltaX,y:-e.deltaY});
  },{passive:false});
  const observer=new ResizeObserver(()=>{
    const w=surface.clientWidth,h=surface.clientHeight;
    if (w && h && !closed)send({action:'resize',w,h});
  });
  show(initial);
  if(options.resize!==false)observer.observe(surface);
  return {close,refresh:()=>send({action:'refresh'}),idle:()=>task};
}
