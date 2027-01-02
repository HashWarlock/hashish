'use strict';

// DOM adapter for the authorized V tree. Edits refer to the original tab
// and group IDs. No labels, dataTransfer content or CSS paths become IDs.
class VroomTabGroups {
  constructor(view) {
    this.view=view;
    this.slots=new Map();
    this.positions=new Map();
    this.bars=[];
    this.number=0;
  }
  // Retain only product and room views while the same catalog is active.
  // Never detach a kept panel just to change active tabs. Even a very
  // short detach can reset a nested frame or lose a control's state.
  mobile(fresh) {
    const v=this.view;
    if(!v.grid.hasAttribute('data-mobile-tabs')) {
      v.grid.replaceChildren();
      this.slots.clear();this.positions.clear();this.bars=[];
      this.shape=null;
      v.grid.dataset.mobileTabs='';
    }
    let chosen;
    for(const panel of [...v.grid.children]) {
      const id=panel.dataset.id;
      if(id===v.selected)chosen=panel;
      else if(v.index.has(id)&&v.catalog.get(id)?.keepMounted) {
        panel.hidden=true;panel.dataset.paneKept=id;
        panel.removeAttribute('aria-current');delete panel.dataset.paneBody;
      } else panel.remove();
    }
    chosen??=fresh;
    chosen.hidden=false;delete chosen.dataset.paneKept;
    chosen.dataset.paneBody='';chosen.setAttribute('aria-current','true');
    if(chosen!==fresh)return;
    v.grid.append(chosen);
  }
  display(panel,id,selected) {
    const v=this.view,tile=v.catalog.get(id);
    panel.hidden=!selected;
    if(!selected) {
      if(tile.keepMounted&&panel.firstChild)panel.dataset.paneKept=id;
      else panel.replaceChildren();
      return;
    }
    delete panel.dataset.paneKept;
    if(panel.firstChild)return;
    const card=v.drawTile(tile,'large');
    card.draggable=false;
    card.onpointerdown=e=>{
      if(e.isPrimary&&e.button===0)v.select(id);
      else if(e.button!==0)e.preventDefault();
    };
    card.onfocus=()=>v.select(id);
    panel.append(card);
  }
  draw(layout,zoom) {
    const v=this.view;
    delete v.grid.dataset.mobileTabs;
    const shape=JSON.stringify(zoom||layout.tree,(key,value)=>key==='active'?undefined:value);
    if(this.shape===shape && v.grid.firstElementChild) {
      this.positions.clear();
      for(const [id,panel] of this.slots) {
        const chosen=v.index.get(id).active===id;
        const tab=v.root.getElementById(panel.getAttribute('aria-labelledby'));
        tab.setAttribute('aria-selected',String(chosen));
        tab.tabIndex=chosen?0:-1;
        if(chosen)this.positions.set(id,tab);
        this.display(panel,id,chosen);
      }
      return;
    }
    this.shape=shape;
    const previous=this.slots;
    this.slots=new Map();
    this.positions.clear();
    this.bars=[];
    this.number=0;
    let cut=0;
    const branch=(node,root=false)=>{
      if (node.kind==='group') return this.band(node,previous);
      const horizontal=node.direction==='row';
      const centered=root&&!horizontal;
      const box=v.el('div','division');
      box.dataset.axis=horizontal?'x':'y';
      const sizes=[...node.sizes], extent=horizontal?'width':'height';
      const children=[],lines=[];
      const tracks=()=>{
        const tracks=[];
        for (const [i,child] of children.entries()) {
          if (i) {
            tracks.push('12px');
            if (i===1 && centered) tracks.push('auto');
          }
          tracks.push('minmax('+child[extent]+'px,'+sizes[i]*100+'fr)');
        }
        box.style[horizontal?'gridTemplateColumns':'gridTemplateRows']=tracks.join(' ');
      };
      for (const [i,part] of node.children.entries()) {
        if (i) {
          const edge=layout.dividers[cut++];
          const bar=this.divider(edge,node,i,box,sizes,tracks);
          lines.push(bar);
          box.append(bar);
          if (centered && i===1) box.append(v.dock);
        }
        const child=branch(part);
        children.push(child);
        box.append(child.dom);
      }
      tracks();
      const span=d=>d===extent?children.reduce((a,b)=>a+b[d],12*lines.length):Math.max(...children.map(c=>c[d]));
      return {dom:box,width:span('width'),height:span('height')};
    };
    const tree=branch(zoom||layout.tree,true);
    tree.dom.style.minWidth=tree.width+'px';
    tree.dom.style.minHeight=v.centeredGroups?'calc('+tree.height+'px + var(--dock-height))':tree.height+'px';
    v.grid.replaceChildren(tree.dom);
  }
  band(group,previous) {
    const v=this.view, label='Tab group '+(++this.number);
    const box=v.el('div','tab-group'), bar=v.el('div','tab-band'), list=v.el('div','tab-list');
    box.dataset.paneGroup=group.paneGroup;
    box.setAttribute('role','group');box.setAttribute('aria-label',label);
    bar.dataset.paneTabs='';
    list.setAttribute('role','tablist');list.setAttribute('aria-label',label+' · '+v.label('openTabs','Tabs · {count}').replace('{count}',group.tabs.length));
    const body=v.el('div','leaf tab-body');
    body.dataset.paneBody='';
    const menu=v.button('⋯',()=>v.groupMenu(v.index.get(group.tabs[0])),'tab-menu');
    menu.setAttribute('aria-label',v.label('groupMenu','Tab actions'));menu.setAttribute('aria-haspopup','dialog');
    bar.append(list,menu);box.append(bar,body);
    const focusTab=id=>v.showTab(id,'tab');
    for (const [i,id] of group.tabs.entries()) {
      const tile=v.catalog.get(id), label=v.tileLabel(tile);
      const selected=group.active===id;
      const head=v.el('span','tab-item'),tab=v.button('',()=>focusTab(id),'group-tab');
      head.dataset.paneTab=id;
      head.classList.toggle('preview',group.pending===id);
      tab.append(v.icon(tile.kind==='rooms'?'room':tile.kind),v.el('span','',tile.title));
      tab.id='tab-'+this.number+'-'+i;tab.title=label;
      tab.setAttribute('role','tab');
      tab.setAttribute('aria-label',label+(group.pending===id?', preview':''));
      tab.setAttribute('aria-selected',String(selected));
      tab.tabIndex=selected?0:-1;
      tab.onkeydown=e=>{
        if (e.shiftKey || e.altKey || e.ctrlKey || e.metaKey || v.armed || e.isComposing) return;
        const plan={ArrowLeft:15,ArrowRight:16,Home:17,End:18}[e.key];
        if (!plan) return;
        e.preventDefault();e.stopPropagation();
        const at=e.key==='End'?group.tabs.length-1:VroomTabControls.target(plan,i,group.tabs.length);
        if (at>=0) focusTab(group.tabs[at]);
      };
      tab.ondblclick=()=>{if(group.pending===id)v.edit({kind:'keep',pane:id},id)};
      tab.onauxclick=e=>{if(e.button===1){e.preventDefault();v.closeTabs([id])}};
      tab.onpointerdown=e=>this.drag(e,tab,id);
      head.append(tab);
      if(v.state.tiles.length>1) {
        const close=v.button('×',()=>v.closeTabs([id]),'tab-close');
        close.setAttribute('aria-label',v.closeLabel(label));
        head.append(close);
      }
      list.append(head);
      let panel=previous.get(id);
      if (!panel) {
        panel=v.el('section','tab-content');
        panel.setAttribute('role','tabpanel');
        panel.dataset.pane=id;
      }
      this.slots.set(id,panel);
      panel.id='panel-'+this.number+'-'+i;
      this.display(panel,id,selected);
      panel.setAttribute('aria-labelledby',tab.id);
      tab.setAttribute('aria-controls',panel.id);
      body.append(panel);
      if (selected) this.positions.set(id,tab);
    }
    return {dom:box,width:180,height:160};
  }
  // Capture a gesture on its source. Release outside this exact layout,
  // capture loss and any intervening refresh discard it.
  drag(e,tab,id) {
    if(e.button!==0 || !e.isPrimary || this.view.saving)return;
    const v=this.view, start=v.snapshot;
    const x=e.clientX,y=e.clientY,pointer=e.pointerId;
    let moved=false,over;
    tab.setPointerCapture(pointer);
    const clear=()=>{if(over)delete over.dataset.drop;over=null};
    const stop=()=>{
      clear();tab.onpointermove=tab.onpointerup=tab.onpointercancel=tab.onlostpointercapture=null;
      if (moved) {
        const cancel=event=>{event.preventDefault();event.stopImmediatePropagation()};
        tab.addEventListener('click',cancel,{once:true,capture:true});
        setTimeout(()=>tab.removeEventListener('click',cancel,true),0);
      }
    };
    const locate=event=>{
      clear();
      const hit=v.root.elementFromPoint(event.clientX,event.clientY);
      const group=hit?.closest('[data-pane-group]');
      if (!group || hit.closest('[data-pane-layout]')!==v.grid ||
          group.closest('[data-pane-layout]')!==v.grid || v.snapshot!==start) return;
      const paneGroup=group.dataset.paneGroup;
      const bar=hit.closest('[data-pane-tabs]');
      if(bar) {
        const anchor=[...bar.querySelectorAll('[data-pane-tab]')].find(t=>{
          const rect=t.getBoundingClientRect();
          return event.clientX<rect.left+rect.width/2;
        });
        over=anchor||bar;over.dataset.drop=anchor?'before':'last';
        return {kind:'move',pane:id,paneGroup,before:anchor?.dataset.paneTab??null};
      }
      const body=group.querySelector(':scope > [data-pane-body]'),r=body.getBoundingClientRect();
      if(!r.width || !r.height)return;
      const edge=VroomTabControls.drop(Math.round(10000*(event.clientX-r.left)/r.width),
        Math.round(10000*(event.clientY-r.top)/r.height));
      if(edge<0)return;
      over=body;over.dataset.drop=['center','left','right','top','bottom'][edge];
      return edge?{kind:'split',pane:id,paneGroup,edge:over.dataset.drop}:{kind:'move',pane:id,paneGroup,before:null};
    };
    tab.onpointermove=event=>{
      if(event.pointerId!==pointer || (!moved && Math.hypot(event.clientX-x,event.clientY-y)<6))return;
      moved=true;locate(event);
    };
    tab.onpointerup=event=>{
      if(event.pointerId!==pointer)return;
      const command=moved && locate(event);
      stop();
      if(command)v.edit(command,v.selected);
    };
    tab.onpointercancel=tab.onlostpointercapture=stop;
  }
  divider(edge,node,i,box,sizes,tracks) {
    const v=this.view, hor=node.direction==='row', bar=v.el('div','divider');
    const a=sizes[i-1],b=sizes[i],label=v.el('span','percent');
    const tag=this.bars.length;
    const ctls=VroomTabControls;
    this.bars.push({edge,node,i,adjust:d=>send(d)});
    bar.dataset.cut=String(tag);bar.tabIndex=edge.fixed?-1:0;
    bar.setAttribute('role','separator');
    bar.setAttribute('aria-label',hor?'Resize columns':'Resize rows');
    bar.setAttribute('aria-orientation',hor?'vertical':'horizontal');
    bar.setAttribute('aria-disabled',String(edge.fixed));bar.title=v.label('resize','Resize');
    const percent=n=>String(Number((n*100).toFixed(8)));
    bar.setAttribute('aria-valuemin',percent(edge.min));
    bar.setAttribute('aria-valuemax',percent(edge.max));
    bar.append(label);
    const draw=before=>{
      label.textContent=percent(before)+'%';
      bar.setAttribute('aria-valuenow',percent(before));
      bar.setAttribute('aria-valuetext',label.textContent+(hor?' left':' above'));
    };
    draw(a);
    const ratio=d=>ctls.share(a,b,d,edge.min,edge.max);
    const send=delta=>{
      const share=ratio(delta);
      if(share<0 || edge.fixed || Math.abs(share-a/(a+b))<1e-12)return;
      v.edit({kind:'resize',direction:node.direction,first:edge.first,second:edge.second,share},
        v.selected,bar===v.root.activeElement?tag:'body');
    };
    if (edge.fixed)return bar;
    bar.onkeydown=e=>{
      if(e.altKey || e.ctrlKey || e.metaKey || v.armed || e.isComposing)return;
      const by=e.shiftKey ? 0.1 : 0.05;
      const delta={Home:-1,End:1,Enter:(b-a)/2,...(hor?{ArrowLeft:-by,ArrowRight:by}:{ArrowUp:-by,ArrowDown:by})}[e.key];
      if(delta===undefined)return;
      e.preventDefault();e.stopPropagation();send(delta);
    };
    bar.ondblclick=()=>send((b-a)/2);
    bar.onpointerdown=e=>{
      if(e.button!==0 || !e.isPrimary || v.saving)return;
      bar.focus();bar.setPointerCapture(e.pointerId);
      const side=hor?'clientX':'clientY',length=hor?'offsetWidth':'offsetHeight';
      const extent=Array.from(box.children).filter(c=>c.matches('.division,.tab-group')).reduce((n,c)=>n+c[length],0);
      const delta=event=>(event[side]-e[side])/Math.max(1,extent);
      const cancel=()=>{
        bar.onpointerup=bar.onpointermove=bar.onpointercancel=bar.onlostpointercapture=null;
        sizes[i-1]=a;sizes[i]=b;draw(a);tracks();
      };
      bar.onpointermove=event=>{
        if(event.pointerId!==e.pointerId)return;
        const share=ratio(delta(event));
        if(share<0)return;
        sizes[i-1]=(a+b)*share;sizes[i]=(a+b)*(1-share);
        draw(sizes[i-1]);tracks();
      };
      bar.onpointerup=event=>{
        if(event.pointerId!==e.pointerId)return;
        cancel();if(bar.isConnected)send(delta(event));
      };
      bar.onpointercancel=bar.onlostpointercapture=cancel;
    };
    return bar;
  }
}
