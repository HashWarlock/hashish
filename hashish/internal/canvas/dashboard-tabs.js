'use strict';

// Signed-in dashboards share the existing tile renderer, mobile gestures,
// command bar and voice controls. Grouped tabs have a separate V revision.
window.VroomTabDashboard = class extends window.VroomDashboard {
  label(id,english){return webText('pi.layout.'+id,english)}
  closeLabel(name) {
    const key=/^[\p{Script=Latin}\p{Nd}]/u.test(name)?'closeLatin':'close';
    return this.label(key,'Close {pane}').replace('{pane}',()=>name);
  }
  async boot() {
    this.turn=0;
    this.tabButton=this.button('Tabs',()=>this.readTabs(),'tabs-mode');
    this.tabButton.setAttribute('aria-pressed','false');
    this.tabButton.title='Group tiles into tabs';
    this.$('.mode').append(this.tabButton);
    this.tabButton.hidden=!this.options.tabsAllowed();
    this.tabButton.textContent=this.label('tabs','Tabs');
    const {signal}=this.cancel;
    window.addEventListener('blur',()=>this.disarm(),{signal});
    for(const event of ['focusin','focusout','pointerdown','compositionstart']) {
      this.root.addEventListener(event,()=>this.disarm(),{signal});
    }
    await super.boot();
    if(this.alive && this.state)this.loadKeys();
    if(this.alive && this.state && this.remember())await this.readTabs();
  }
  // This bit only restores the mode in the same browser tab. IDs, layouts
  // and contents are always read from the authenticated V host.
  remember(value) {
    try {
      if(value!==undefined)sessionStorage.setItem('vroom.tabs',value?'1':'0');
      return sessionStorage.getItem('vroom.tabs')==='1';
    } catch {return false}
  }
  get grouped(){return !!this.snapshot}
  get tiled(){return this.grouped||super.tiled}
  get centeredGroups(){return !this.zoomed&&this.snapshot.tree.direction==='column'}
  get current(){return this.index?.get(this.selected)}
  disarm(){
    this.armed=false;
    clearTimeout(this.expire);
    this.keyStart=null;
    this.keyTarget=null;
    this.keyPrompt?.remove();
  }
  closeMode() {
    this.turn++;this.disarm();this.drag=null;
    if(!this.grouped)return;
    this.state=this.flat;
    this.flat=this.groups=this.index=this.snapshot=this.zoomGroup=null;
    this.selected=this.previous;
    this.zoomed=false;
    this.$('.frame').classList.remove('grouped');
    delete this.grid.dataset.paneLayout;delete this.grid.dataset.mobileTabs;
    this.tabButton.setAttribute('aria-pressed','false');
    this.$('.split-down').disabled=this.$('.split-right').disabled=false;
    this.$('.remove').setAttribute('aria-label','Remove selected tile');
    this.$('.split-right').title='Split right (H)';
    this.$('.split-down').title='Split down (V)';
    this.$('.saved').textContent=this.state.revision?'Saved':'Personal layout';
  }
  update(tiles) {
    // Retire the old rendering, including kept panels, on every refreshed
    // catalog. A write already in flight settles before the new read.
    const was=this.grouped||this.opening;
    if(was) {
      this.closeMode();this.saving=this.opening=false;
      this.options.models?.cancel();
    }
    super.update(tiles);
    this.loadKeys();
    this.tabButton.hidden=!this.options.tabsAllowed();
    this.tabButton.textContent=this.label('tabs','Tabs');
    if(was && !this.tabButton.hidden)this.readTabs();
  }
  destroy(){this.disarm();this.shortcuts=null;this.closeMode();super.destroy()}
  allowed(answer) {
    const collect=node=>{
      if (node.kind==='split')return node.children.flatMap(collect);
      if (node.kind!=='group' || !Array.isArray(node.tabs))throw Error('Invalid group');
      return [node];
    };
    const groups=collect(answer.tree);
    return groups.every(g=>g.tabs.every(id=>this.catalog.has(id)));
  }
  accept(token,result,expected,write) {
    const received=Number.isInteger(result?.revision)&&result.revision>=0&&result.revision<=2147483647?
      result.revision:-1;
    return VroomTabControls.reply(this.alive,token===this.turn,this.options.tabsAllowed()&&received>=0&&this.allowed(result),
      write,expected,received);
  }
  async readTabs() {
    if(!this.alive || !this.state || this.saving || !this.options.tabsAllowed())return;
    const token=++this.turn;
    this.saving=this.opening=true;
    this.$('.saved').textContent='Loading…';
    this.alert();
    try {
      await this.writing?.catch(()=>{});
      if(!this.alive||token!==this.turn)return;
      const result=await this.options.readGroups();
      const state=this.accept(token,result,this.snapshot?.revision||0,false);
      if(state!==1)throw Error('Stale layout');
      if(!result.revision && this.state.tiles.length) {
        const tabs=this.state.tiles.map(t=>t.id);
        return await this.send(token,0,{kind:'seed',tabs},tabs[0],'body');
      }
      this.install(result,this.selected,'body');
    } catch {
      if (token!==this.turn || !this.alive)return;
      this.saving=this.opening=false;
      this.closeMode();this.render();
      this.$('.saved').textContent='Tabs unavailable';
      this.alert('Could not load tabs. Select Tabs to retry.');
    } finally {
      if(token===this.turn)this.saving=this.opening=false;
    }
  }
  edit(edit,preferred=this.selected,focus='body') {
    if(!this.grouped || !this.alive)return;
    if(this.saving)return this.blocked('Wait for the current tab change to save.');
    this.saving=true;this.alert();
    this.$('.saved').textContent='Saving…';
    const token=++this.turn;
    this.send(token,this.snapshot.revision,edit,preferred,focus)
      .catch(()=>{
        if(token!==this.turn||!this.alive)return;
        this.closeMode();this.render();
        this.alert('Could not confirm your tabs. Select Tabs to reload.');
      })
      .finally(()=>{if(token===this.turn)this.saving=false});
  }
  // A refresh may need to wait for a write, but must never retain its
  // snapshot after a catalog change, even if the old scope is revoked.
  async track(request) {
    const pending=request.then(()=>{},()=>{});
    this.writing=pending;
    try {return await request}
    finally {if(this.writing===pending)this.writing=null}
  }
  async send(token,expected,edit,preferred,focus) {
    let result;
    try { result=await this.track(this.options.editGroup(expected,edit)) } catch {}
    const action=this.accept(token,result,expected,true);
    if(!action)return;
    if(action===1)return this.install(result,result.focus||preferred,focus);
    // A transport failure may follow a successful commit. Never resend
    // an edit automatically, particularly a close or preview replacement.
    const latest=await this.options.readGroups();
    if(this.accept(token,latest,expected,false)!==1)throw Error('Cannot recover tabs');
    this.install(latest,this.selected,'body');
    this.alert('Tabs reloaded. Check the latest layout before retrying.');
  }
  install(snapshot,preferred,focus) {
    if(!this.grouped) {
      this.previous=this.selected;this.flat=this.state;
      this.groups=new VroomTabGroups(this);
    }
    this.snapshot=snapshot;this.index=new Map();this.zoomGroup=null;
    const visit=node=>{
      if(node.kind==='split')return node.children.forEach(visit);
      for(const id of node.tabs)this.index.set(id,node);
      if(node.zoomed)this.zoomGroup=node;
    };
    visit(snapshot.tree);
    this.state={...this.flat,tiles:Array.from(this.index.keys(),id=>({id,size:'large'}))};
    const shown=this.index.get(preferred);
    this.selected=this.mobile&&shown?preferred:this.zoomGroup?.active||shown?.active||this.index.values().next().value?.active;
    this.$('.saved').textContent='Saved';
    this.$('.frame').classList.add('grouped');
    this.tabButton.setAttribute('aria-pressed','true');
    this.remember(true);
    this.render();
    if(this.mobile || this.root.activeElement===this.input || this.modal.open)return;
    if(typeof focus==='number')this.grid.querySelector('[data-cut="'+focus+'"]')?.focus();
    else if(focus==='tab')this.groups.positions.get(this.selected)?.focus();
    else this.reveal();
  }
  render() {
    if(!this.grouped)return super.render();
    if(!this.mobile)this.selected=this.zoomGroup?.active||this.current?.active;
    this.zoomed=!!this.zoomGroup;
    super.render();
    const $=this.$;
    $('.layout-bar').hidden=false;
    $('.pane-mode').setAttribute('aria-pressed','false');
    $('.balance').hidden=true;
    $('.split-right').title=this.label('splitRight','Split right');
    $('.split-down').title=this.label('splitDown','Split down');
    $('.remove').setAttribute('aria-label',this.label('closePane','Close the pane'));
    if(!this.zoomed)$('.zoom').title=this.label('zoomPane','Zoom the pane');
    $('.split-right').disabled=$('.split-down').disabled=!(this.current?.tabs.length>1);
    $('.pad-resize').hidden=this.zoomed||this.groups.bars.length===0;
    $('.undo').disabled=true;
    if(!this.tile) {
      this.grid.replaceChildren(this.el('p','tab-empty','No visible tabs. Add a tile to start.'));
      $('.panel-count').textContent='0 / 0';
    }
  }
  mountPanel(panel) {
    if(!this.grouped)return super.mountPanel(panel);
    this.groups.mobile(panel);
  }
  drawGroups() {
    this.grid.dataset.paneLayout='';
    this.groups.draw(this.snapshot,this.zoomGroup);
  }
  select(id) {
    if(!this.grouped||this.mobile)return super.select(id);
    const group=this.index.get(id);
    if(!group)return;
    if(group.active!==id || this.zoomGroup && group!==this.zoomGroup)return this.showTab(id);
    super.select(id);
    for(const box of this.grid.querySelectorAll('[data-pane-group]'))
      box.classList.toggle('current',box.dataset.paneGroup===group.paneGroup);
    for(const panel of this.grid.querySelectorAll('.tab-content[hidden] .tile'))panel.tabIndex=-1;
    this.$('.split-right').disabled=this.$('.split-down').disabled=group.tabs.length<2;
    this.$('.kicker').textContent='Selected tab';
  }
  showTab(id,focus='body') {
    const group=this.index.get(id);
    if(!group)return;
    if(group.active===id && (!this.zoomGroup || this.zoomGroup===group)) {
      this.select(id);
      if(focus==='body')this.reveal();
    } else this.edit({kind:'focus',pane:id},id,focus);
  }
  layout(panes) {
    if(this.saving)return this.blocked('Wait for the layout to save.');
    if(this.grouped) {
      this.closeMode();this.remember(false);this.alert();this.render();
    }
    super.layout(panes);
  }
  // Grid and Panes retain their own tile set, order, theme and undo stack.
  // Never pass a flattened group projection to the original preferences API.
  change(...args) {
    if(this.grouped)return this.blocked('Switch to Grid or Panes to change the base layout.');
    return super.change(...args);
  }
  theme(name) {
    if(!this.grouped)return super.theme(name);
    if(this.saving)return;
    const theme=name||paneEngine.words[paneEngine.next_theme(paneEngine.words.indexOf(this.flat.theme))];
    if(!Object.hasOwn(themeLabels,theme))return;
    const token=++this.turn;
    this.saving=true;
    this.track(Promise.resolve().then(()=>this.options.save({...this.flat,theme}))).then(state=>{
      if(!this.alive||token!==this.turn)return;
      this.flat=this.saved=state;this.state.theme=theme;this.paintTheme();
      this.say('Theme set to '+themeLabels[theme]+'.');
    }).catch(()=>{if(this.alive&&token===this.turn)this.alert('Could not save theme. Reopen the dashboard.')})
      .finally(()=>{if(token===this.turn)this.saving=false});
  }
  undo(){if(!this.grouped)return super.undo();this.blocked('Use the tab menu to change this group.')}
  reset(){if(!this.grouped)return super.reset();this.readTabs()}
  library(axis) {
    if(!this.grouped||!axis)return super.library(axis);
    return this.split(axis);
  }
  split(axis,tile) {
    if(!this.grouped)return super.split(axis,tile);
    if(this.mobile)return this.blocked('Use a desktop to split tabs.');
    const pane=tile?.id||this.selected;
    if(!this.current||!this.index.has(pane)||
      (this.current===this.index.get(pane)&&this.current.tabs.length<2))
      return this.blocked('Add a second tab to split this group.');
    this.edit({kind:'split',pane,paneGroup:this.current.paneGroup,edge:axis==='x'?'right':'bottom'},pane);
  }
  add(tile) {
    if(!this.grouped)return super.add(tile);
    const pane=tile.id;
    if(this.index.has(pane))return this.showTab(pane);
    this.edit(this.current?{kind:'tab',pane,paneGroup:this.current.paneGroup}:{kind:'open',pane},pane);
  }
  remove(){if(!this.grouped)return super.remove();this.closeTabs([this.selected])}
  closeTabs(closed) {
    if(!closed.length||closed.length>=this.index.size)return this.blocked('Keep at least one tab.');
    this.edit({kind:'close',closed,focused:this.selected});
  }
  zoom() {
    if(!this.grouped)return super.zoom();
    if(this.tile)this.edit({kind:'zoom',pane:this.zoomGroup?null:this.selected});
  }
  step(dir,move=false) {
    if(!this.grouped)return super.step(dir,move);
    const id=this.snapshot.neighbours[this.current?.paneGroup]?.[dir];
    if(!id)return this.blocked('No group in that direction.');
    if(!move)return this.showTab(id);
    this.edit({kind:'move',pane:this.selected,paneGroup:this.index.get(id).paneGroup,before:null});
  }
  shiftDivider(dir,by=5) {
    if(!this.grouped)return super.shiftDivider(dir,by);
    if(this.zoomed||this.mobile)return this.blocked('Show all groups to resize.');
    const axis=['left','right'].includes(dir)?'row':'column';
    const contains=n=>n.kind==='group'?n.paneGroup===this.current?.paneGroup:n.children.some(contains);
    const adjacent=this.groups.bars.filter(b=>b.node.direction===axis &&
      (contains(b.node.children[b.i-1])||contains(b.node.children[b.i])));
    if(!adjacent.length)return this.blocked('No divider on that axis.');
    const negative=dir==='left'||dir==='up';
    const chosen=adjacent.find(b=>contains(b.node.children[negative?b.i:b.i-1]))||adjacent[0];
    chosen.adjust(negative?-by/100:by/100);
  }
  groupMenu(group) {
    this.select(group.active);
    const pane=group.active,choices=this.el('div','choices');
    const t=(key,en)=>this.label(key,en);
    const item=(label,run,off=false)=>{
      const b=this.button(label,()=>{this.modal.close();run()});
      b.disabled=off;choices.append(b);
    };
    for(const id of group.tabs)item((id===pane?'✓ ':'')+this.tileLabel(this.catalog.get(id)),()=>this.showTab(id));
    const keep=group.pending===pane;
    item(keep?'Keep tab':'Mark as preview',()=>this.edit({kind:keep?'keep':'mark',pane}),
      !keep && !!group.pending);
    const close=(label,tabs)=>item(label,()=>this.closeTabs(tabs),!tabs.length||tabs.length===this.index.size);
    close(t('closeTab','Close tab'),[pane]);close(t('closeOthers','Close others'),group.tabs.filter(id=>id!==pane));
    close(t('closeRight','Close to the right'),group.tabs.slice(group.tabs.indexOf(pane)+1));
    close(t('closeAll','Close group'),group.tabs);
    this.show(t('groupMenu','Tab actions'),choices);
  }
  async loadKeys() {
    const request=this.keysRequest={};
    this.disarm();
    this.shortcuts=null;
    if(!this.options.keysAllowed?.())return;
    try {
      const result=await this.options.readKeys();
      if(this.alive&&this.keysRequest===request&&this.options.keysAllowed())this.shortcuts=result;
    } catch { /* The built-in bindings continue to work. */ }
  }
  personalKey(e) {
    if(!this.shortcuts||!this.state||this.mobile||this.modal.open||!this.options.keysAllowed?.())return false;
    if(['Control','Meta','Shift','Alt'].includes(e.key))return false;
    const apple=/Mac|iPhone|iPad/.test(navigator.platform);
    const letter=e.key.toLowerCase();
    const code=e.key==='Escape'?27:letter.length===1?letter.charCodeAt(0):0;
    const binding=this.shortcuts.actions.find(item=>item.key&&item.key===letter);
    const now=performance.now();
    const plan=VroomTabControls.dashboardKey(e.target===this.activeCard,
      e.isComposing||e.keyCode===229||e.defaultPrevented||e.repeat,
      apple?e.metaKey:e.ctrlKey,e.altKey||(apple?e.ctrlKey:e.metaKey),e.shiftKey,
      code,this.keyStart!=null&&this.keyTarget===e.target,Math.ceil(now-this.keyStart),!!binding);
    if(this.keyStart!=null)this.disarm();
    if(!plan)return false;
    e.preventDefault();
    if(plan===1){
      this.disarm();
      this.keyStart=now;
      this.keyTarget=e.target;
      this.keyPrompt=this.el('span','key-prompt','Press a shortcut key');
      this.keyPrompt.setAttribute('role','status');
      this.$('.frame').append(this.keyPrompt);
      this.expire=setTimeout(()=>this.disarm(),1000);
    }else if(plan===3){
      const {action}=binding;
      if(action==='split-right')this.library('x');
      else if(action==='split-down')this.library('y');
      else if(action==='zoom')this.zoom();
      else if(action==='details')this.inspect();
      else if(action==='library')this.library();
      else if(action==='chat')this.input.focus();
      else if(action==='theme')this.theme();
      else if(action.startsWith('resize-'))this.shiftDivider(action.slice(7));
      else if(action.startsWith('focus-'))this.step(action.slice(6));
    }
    return true;
  }
  async editKeys() {
    const box=this.el('div','key-editor');
    const search=this.el('input','search');
    search.placeholder='Find a command';
    search.setAttribute('aria-label',search.placeholder);
    search.autocomplete='off';
    search.spellcheck=false;
    const hint=this.el('p','key-hint','Loading shortcuts…');
    const status=this.el('p','key-status');
    status.setAttribute('role','status');
    const list=this.el('div','key-list');
    const back=this.button('Back to shortcuts',()=>this.help(),'key-back');
    box.append(back,search,hint,status,list);
    this.show('Customize shortcuts',box);
    search.focus();
    const active=()=>this.alive&&this.modal.open&&box.isConnected&&!this.mobile&&this.options.keysAllowed();
    const apple=/Mac|iPhone|iPad/.test(navigator.platform);
    let saving=false;
    const draw=(focus='')=>{
      list.replaceChildren();
      if(!this.shortcuts){
        hint.textContent='Shortcuts unavailable. Reopen the dashboard to retry.';
        return;
      }
      const {actions,codes,revision}=this.shortcuts;
      const prefix=apple?this.shortcuts.apple:this.shortcuts.other;
      hint.textContent='Focus a tile, press '+prefix+', then the assigned key within one second.';
      const term=search.value.trim().toLowerCase();
      for(const item of actions) {
        if(term&&!item.title.toLowerCase().includes(term)&&item.key!==term)continue;
        const label=this.el('label','key-action');
        const select=this.el('select');
        select.setAttribute('aria-label',item.title);
        select.append(new Option('Unassigned',''));
        for(const code of codes) {
          const assigned=actions.find(row=>row.key===code&&row.id!==item.id);
          const option=new Option(code.toUpperCase()+(assigned?' · '+assigned.title:''),code);
          option.disabled=!!assigned;
          select.append(option);
        }
        select.value=item.key;
        select.onchange=async()=>{
          if(saving||!active())return;
          saving=true;
          for(const field of list.querySelectorAll('select'))field.disabled=true;
          status.textContent='Saving…';
          const request=this.keysRequest={};
          try {
            const result=await this.options.saveKey(revision,item.id,select.value);
            if(!this.alive||this.keysRequest!==request||!this.options.keysAllowed())return;
            this.shortcuts=result;
            status.textContent=item.title+(select.value?' · '+prefix+' '+select.value.toUpperCase():' · Shortcut removed');
          }catch(error){
            if(!this.alive||this.keysRequest!==request)return;
            await this.loadKeys();
            status.textContent=error.message==='Personal preference changed'?
              'Shortcuts changed. Review the latest assignments.':'Could not save. Check your access and retry.';
          }finally{
            saving=false;
            if(active())draw(item.id);
          }
        };
        label.append(this.el('span','',item.title),select);
        list.append(label);
        if(focus===item.id)select.focus({preventScroll:true});
      }
      if(!list.childElementCount)list.append(this.el('p','key-hint','No matching commands.'));
    };
    search.oninput=()=>{if(!saving)draw()};
    await this.loadKeys();
    if(active())draw();
  }
  key(e) {
    if(this.personalKey(e))return;
    if(!this.grouped||this.mobile||this.modal.open)return super.key(e);
    if(['Control','Meta','Shift','Alt'].includes(e.key))return;
    const field=e.target.matches('input,textarea,select,[contenteditable]');
    const primary=/Mac|iPhone|iPad/.test(navigator.platform)?e.metaKey&&!e.ctrlKey:e.ctrlKey&&!e.metaKey;
    const key=e.key.length===1?e.key.toLowerCase().charCodeAt(0):paneDirections.indexOf(e.key.slice(5).toLowerCase());
    const blocked=e.altKey||e.isComposing||e.keyCode===229||e.defaultPrevented||e.repeat||
      (!primary&&(e.ctrlKey||e.metaKey));
    const armed=this.armed;
    const plan=VroomTabControls.key(key,!!armed,primary,e.shiftKey,field,blocked);
    this.disarm();
    if(!plan) {
      if(armed&&e.key==='Escape'){e.preventDefault();return}
      return super.key(e);
    }
    if(plan===1) {
      e.preventDefault();this.armed=true;
      this.expire=setTimeout(()=>this.disarm(),2000);
      return;
    }
    if(!this.current)return;
    if(plan===2) {
      const region=this.activeCard?.querySelector('.window-content');
      if(!region||!this.grid.contains(e.target))return;
      const selection=window.getSelection(),range=document.createRange();
      range.selectNodeContents(region);
      selection.removeAllRanges();selection.addRange(range);e.preventDefault();
      return;
    }
    e.preventDefault();
    const near=direction=>this.index.get(this.snapshot.neighbours[this.current.paneGroup]?.[direction]);
    const [event,focus]=VroomTabControls.events(plan,this.selected,this.current,near,this.index.size>1);
    if(!event)return;
    // Activation and its focus are one V transaction, even out of zoom.
    if(focus||event.kind==='focus')return this.showTab(event.pane);
    if(event.kind==='close')return this.closeTabs(event.closed);
    this.edit(event);
  }
  help() {
    this.disarm();
    if(!this.grouped||this.mobile)super.help();
    else this.show('Tab shortcuts',
      this.el('p','','Press Ctrl + ; (⌘ + ; on Mac), then one key.'),
      this.rows([{name:'Focus a group',value:'Arrows'},{name:'Move a tab',value:'Shift + arrow'},
        {name:'Split right or down',value:'\\ or –'},{name:'Previous or next',value:'[ or ]'},
        {name:'Go to tab',value:'1–9'},{name:'Zoom or close',value:'Z or W'}]),
      this.el('p','','Drag a tab to an edge to split, or onto another tab to reorder. Use arrows on a divider to resize.'));
    if(!this.mobile && this.options.keysAllowed?.()) {
      const edit=this.button('Customize shortcuts',()=>this.editKeys(),'customize-keys');
      this.$('.dialog-body').prepend(edit);
      edit.focus();
    }
  }
  command(text,raw=text) {
    const cmd=text.toLowerCase().trim().replace(/^\//,'');
    if(cmd==='tabs') {
      this.options.models?.cancel();
      this.toggleChat(false);
      return this.readTabs();
    }
    if(this.grouped&&!this.mobile&&['split right','split down'].includes(cmd)) {
      this.options.models?.cancel();
      return this.split(cmd==='split right'?'x':'y');
    }
    if(this.grouped&&!this.tile&&['summary','details','open'].includes(cmd))
      return this.blocked('Add a tile to start.');
    return super.command(text,raw);
  }
};
