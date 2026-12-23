'use strict';

// One renderer for the authenticated map and the synthetic pipeline demo.
// Only IDs, sizes, theme and revision cross the preferences boundary.
window.VroomDashboard = class VroomDashboard {
  constructor(host, options) {
    this.options = options;
    this.root = host.shadowRoot || host.attachShadow({mode:'open'});
    this.cancel = new AbortController();
    this.catalog = new Map(options.tiles.map(t => [t.id,t]));
    this.history = [];
    this.alive = true;
    this.root.innerHTML = `
      <link rel="stylesheet" href="/dashboard.css">
      <div class="frame" data-theme="paper">
        <div class="heading">
          <div class="identity"><div class="eyebrow"></div><h1></h1></div>
          <button class="jump" title="Jump to Vroom chat" aria-label="Jump to Vroom chat"></button>
          <div class="tools">
            <span class="saved" role="status">Loading…</span>
            <button class="undo" title="Undo layout change (Ctrl + Z)" aria-label="Undo layout change" disabled></button>
            <button class="keys" title="Keyboard shortcuts (?)" aria-label="Keyboard shortcuts"></button>
            <button class="themes" title="Change theme (T)"><i></i><span>Paper</span></button>
            <button class="add primary">Add tile</button>
          </div>
        </div>
        <div class="notice" role="alert" hidden></div>
        <div class="workspace">
          <div class="left">
            <div class="tiles" role="group" aria-label="Dashboard tiles"></div>
            <div class="adjust" hidden>
              <div class="selection"><span class="kicker">Selected tile</span><strong></strong></div>
              <div class="sizes" role="group" aria-label="Tile size">
                <button data-size="small">Small</button><button data-size="wide">Wide</button><button data-size="large">Large</button>
              </div>
              <button class="remove" title="Remove from dashboard" aria-label="Remove selected tile"></button>
              <button class="inspect">Details</button>
            </div>
            <div class="foot"><button class="back"></button><button class="restore">Reset layout</button></div>
          </div>
          <aside>
            <div class="chat-heading"><span class="mark"></span><div><h2>Vroom chat</h2><small>Local dashboard commands</small></div></div>
            <div class="log" role="log" aria-label="Dashboard conversation"></div>
            <div class="suggestions"></div>
            <div class="pad">
              <div class="pad-copy"><button type="button" class="pad-mode" aria-pressed="false">Move tile</button><small>Or hold Shift + arrow</small></div>
              <div class="arrows" role="group" aria-label="Directional keys"></div>
            </div>
            <form><div class="composer">
              <input type="text" placeholder="Ask or type /help" aria-label="Dashboard command" maxlength="300" autocomplete="off" spellcheck="false">
              <button class="voice" type="button" aria-label="Voice input" title="Voice input (Alt + V)"></button>
              <button class="send primary" aria-label="Send command" title="Send command (Enter)"></button>
            </div></form>
          </aside>
        </div>
        <dialog aria-labelledby="dialog-title"><div class="dialog-head"><h2 id="dialog-title"></h2><button aria-label="Close"></button></div><div class="dialog-body"></div></dialog>
      </div>`;
    const $ = this.$ = s => this.root.querySelector(s);
    this.grid = $('.tiles');
    this.input = $('input');
    this.modal = $('dialog');
    $('h1').textContent = options.title || 'Product dashboard';
    $('.eyebrow').textContent = options.subtitle || 'Vroom';
    for (const [selector,icon] of Object.entries({
      '.add':'plus','.undo':'undo','.keys':'keys','.remove':'trash','.voice':'mic',
      '.send':'send','.mark':'spark','.dialog-head button':'close','.inspect':'expand','.jump':'room'
    })) $(selector).prepend(this.icon(icon));
    $('.back').textContent = options.closeLabel || 'Back to map';
    $('.back').onclick = () => this.leave(options.onClose);
    $('.jump').onclick = () => { this.input.focus();this.input.scrollIntoView({block:'center'}) };
    const mode = $('.pad-mode');
    mode.onclick = () => mode.setAttribute('aria-pressed',String(mode.getAttribute('aria-pressed')!=='true'));
    $('.add').onclick = () => this.library();
    $('.keys').onclick = () => this.help();
    $('.themes').onclick = () => this.themePicker();
    $('.undo').onclick = () => this.undo();
    $('.restore').onclick = () => this.reset();
    $('.inspect').onclick = () => this.inspect();
    $('.remove').onclick = () => this.remove();
    $('.dialog-head button').onclick = () => this.modal.close();
    this.modal.onclose = () => { if (this.alive && !this.modal.open) $('.dialog-body')?.replaceChildren() };
    for (const b of this.root.querySelectorAll('[data-size]')) b.onclick = () => this.resize(b.dataset.size);
    for (const dir of ['left','up','down','right']) {
      const b = this.button('', e => this.step(dir,e.shiftKey||mode.getAttribute('aria-pressed')==='true'),dir);
      b.setAttribute('aria-label','Navigate ' + dir);
      b.title = 'Navigate ' + dir + ' (Shift to move)';
      b.append(this.icon(dir));
      $('.arrows').append(b);
    }
    $('.voice').onclick = () => this.voice();
    $('form').onsubmit = e => {
      e.preventDefault();
      const text = this.input.value.trim();
      if (text && this.state) { this.input.value = ''; this.command(text); }
    };
    this.root.addEventListener('keydown',e => this.key(e),{signal:this.cancel.signal});
    document.addEventListener('visibilitychange',() => {
      if (document.hidden) this.stopVoice();
    },{signal:this.cancel.signal});
    this.boot();
  }

  el(tag,cls,text) {
    const e = document.createElement(tag);
    if (cls) e.className = cls;
    if (text != null) e.textContent = text;
    return e;
  }
  button(name,handler,cls='') {
    const b = this.el('button',cls,name);
    b.type = 'button'; b.onclick = handler;
    return b;
  }
  icon(id) {
    const paths = {
      product:'M12 3 3 8l9 5 9-5-9-5ZM3 8v9l9 5 9-5V8M12 13v9M7.5 5.5l9 5',
      room:'M3 4h18v13H9l-6 4V4ZM7 9h10M7 13h6',
      apis:'m7 7-5 5 5 5m10-10 5 5-5 5M14 4l-4 16',
      gateways:'M4 20V4h16v16M3 20h18M9 20V9h6v11',
      security:'M12 2 4 5v6c0 5 4 9 8 11 4-2 8-6 8-11V5l-8-3ZM8.5 12l2.5 2.5 5-5',
      quality:'M3 12a9 9 0 1 0 18 0 9 9 0 1 0-18 0m5 0 3 3 5-6',
      grid:'M3 3h7v7H3ZM14 3h7v7h-7ZM3 14h7v7H3ZM14 14h7v7h-7Z',
      plus:'M12 5v14M5 12h14',undo:'M4 11h11a6 6 0 0 1 0 12M10 5l-6 6 6 6',
      mic:'M9 6a3 3 0 0 1 6 0v6a3 3 0 0 1-6 0V6ZM5 11v1a7 7 0 0 0 14 0v-1M12 19v3',
      close:'M6 6l12 12M6 18 18 6', expand:'M4 10V4h6M14 4h6v6M20 14v6h-6M10 20H4v-6',
      trash:'M4 6h16M9 6V3h6v3M6 6l1 15h10l1-15M10 10v7M14 10v7',
      keys:'M2 5h20v14H2ZM6 9h.2M10 9h.2M14 9h.2M18 9h.2M6 12h.2M10 12h.2M14 12h.2M18 12h.2M8 15h8',
      spark:'M10 3q0 9 9 9-9 0-9 9 0-9-9-9 9 0 9-9ZM19 2v6m-3-3h6',
      left:'M19 12H5m6-6-6 6 6 6',right:'M5 12h14m-6-6 6 6-6 6',
      up:'M12 19V5m-6 6 6-6 6 6',down:'M12 5v14m-6-6 6 6 6-6',
      send:'M12 19V5m-6 6 6-6 6 6',out:'M6 18 18 6M7 6h11v11',
      grip:'M9 5h.1M15 5h.1M9 12h.1M15 12h.1M9 19h.1M15 19h.1'
    };
    const svg = document.createElementNS('http://www.w3.org/2000/svg','svg');
    const path = document.createElementNS(svg.namespaceURI,'path');
    svg.setAttribute('viewBox','0 0 24 24');svg.setAttribute('aria-hidden','true');
    path.setAttribute('d',Object.hasOwn(paths,id)?paths[id]:paths.grid);svg.append(path);
    return svg;
  }
  defaults() {
    const all = [...this.catalog.values()];
    const pinned = all.filter(t => t.pinned);
    return (pinned.length ? pinned : all.slice(0,6)).slice(0,48)
      .map((t,i) => ({id:t.id,size:t.defaultSize || (i < 2 ? 'wide' : 'small')}));
  }
  async boot() {
    try {
      const state = await this.options.read();
      if (!this.alive) return;
      this.hydrate(state);
      this.say('Select a tile and ask “What’s here?” or tell me how to arrange the dashboard.');
      for (const prompt of ['What’s here?', 'Move right', 'Theme midnight']) {
        this.$('.suggestions').append(this.button(prompt,()=>this.command(prompt)));
      }
      if (this.root.activeElement == null && [document.body,document.getElementById('dashboard')].includes(document.activeElement)) this.focus();
    } catch {
      if (!this.alive) return;
      this.$('.saved').textContent = 'Unavailable';
      this.alert('Could not load your dashboard. Reopen it to retry.');
    }
  }
  hydrate(state) {
    this.state = {revision:state.revision,theme:state.theme,tiles:state.tiles.filter(t=>this.catalog.has(t.id))};
    if (!this.state.tiles.length) this.state.tiles = this.defaults();
    this.saved = structuredClone(this.state);
    this.history.length = 0;
    this.$('.saved').textContent = this.state.revision ? 'Saved' : 'Personal layout';
    this.render();
  }
  update(tiles) {
    if (!this.alive) return;
    this.catalog = new Map(tiles.map(t => [t.id,t]));
    if (!this.state) return;
    this.history.length = 0;
    this.modal.close();this.$('.log').replaceChildren();
    this.state.tiles = this.state.tiles.filter(t=>this.catalog.has(t.id));
    if (!this.state.tiles.length) this.state.tiles = this.defaults();
    this.render();
    this.say('Dashboard updated. Ask about the selected tile or type /help.');
  }
  destroy() {
    this.alive = false;
    this.cancel.abort();
    this.stopVoice();
    this.root.replaceChildren();
    this.catalog.clear();
  }
  leave(fn) {
    if (this.saving) return this.alert('Wait for your layout to save, then try again.');
    this.stopVoice();fn?.();
  }
  alert(text='') {
    this.$('.notice').textContent = text;
    this.$('.notice').hidden = !text;
  }
  async persist() {
    this.dirty = true;
    if (this.saving) return;
    this.saving = true;
    this.alert();
    this.$('.saved').textContent = 'Saving…';
    try {
      while (this.dirty && this.alive) {
        this.dirty = false;
        const saved = await this.options.save(structuredClone(this.state));
        if (!this.alive) return;
        this.saved = saved;
        this.state.revision = saved.revision;
      }
      if (this.alive) this.$('.saved').textContent = 'Saved';
    } catch {
      if (!this.alive) return;
      this.dirty = false;
      let latest;
      try { latest = await this.options.read(); } catch {}
      if (!this.alive) return;
      this.hydrate(latest || this.saved);
      this.alert(latest ? 'Could not save. The latest layout is shown. Retry your change.' :
        'Unable to reach your dashboard. Reverted to the last saved layout.');
    } finally { this.saving = false; }
  }
  change(tiles,theme=this.state.theme,record=true) {
    if (!tiles.length) return this.say('Keep at least one tile on your dashboard.');
    if (tiles.length>48) return this.say('You can pin up to 48 tiles.');
    if (record) {
      if (this.history.length >= 30) this.history.shift();
      this.history.push({tiles:this.state.tiles,theme:this.state.theme});
    }
    this.state = {...this.state,tiles,theme};
    this.render();this.persist();
  }
  undo() {
    const prev = this.history.pop();
    if (prev) this.change(prev.tiles,prev.theme,false);
    else this.say('There are no more dashboard changes to undo.');
  }
  reset() {
    if (!this.state) return;
    this.change(this.defaults());
    this.say('Restored the default tiles. Use Undo to bring back your layout.');
  }
  get tile() { return this.catalog.get(this.selected); }
  drawTile(t,size) {
    const card = this.button('',()=>this.select(t.id),'tile '+size);
    card.dataset.id = t.id;card.dataset.kind = t.kind;card.draggable = true;
    card.setAttribute('aria-label',t.title + ', ' + t.value + ' ' + (t.unit || ''));
    const top=this.el('span','top'), icon=this.el('span','symbol');
    icon.append(this.icon(t.kind==='rooms'?'room':t.kind));
    const category=this.el('span','category',t.subtitle||t.kind);
    top.append(icon,category,this.icon('grip'));
    const value=this.el('span','number');
    value.append(this.el('strong',t.tone || '',t.value),this.el('span','unit',t.unit));
    card.append(top,this.el('span','name',t.title),value);
    if (t.bars?.length) {
      const chart=this.el('span','chart');
      const max=Math.max(1,...t.bars.map(b=>b.value));
      for (const bar of t.bars.slice(0,20)) {
        const col=this.el('span','bar');
        col.style.height=Math.max(5,Math.round(100*bar.value/max))+'%';
        col.title=bar.name+' · '+bar.value;
        if (!bar.value) col.classList.add('zero');
        chart.append(col);
      }
      chart.setAttribute('aria-label',t.bars.map(b=>b.name+' '+b.value).join(', '));
      card.append(chart);
    }
    if (size!=='small') card.append(this.el('span','brief',t.detail));
    if (size==='large') card.append(this.rows(t.items?.slice(0,5)));
    card.ondblclick=()=>this.inspect();
    card.ondragstart=e=>{this.drag=t.id;e.dataTransfer.setData('text/plain','vroom-tile');this.select(t.id)};
    card.ondragover=e=>{if (this.drag) {e.preventDefault();card.classList.add('over')}};
    card.ondragleave=()=>card.classList.remove('over');
    card.ondragend=()=>{this.drag=null;this.grid.querySelectorAll('.over').forEach(e=>e.classList.remove('over'))};
    card.ondrop=e=>{
      e.preventDefault();card.classList.remove('over');
      if (this.drag) this.move(this.drag,t.id);
      this.drag=null;
    };
    return card;
  }
  rows(items=[]) {
    const list = this.el('span','list');
    for (const item of items) {
      const line = this.el('span','item');
      line.append(this.el('span','',item.name),this.el('strong','',item.value));
      list.append(line);
    }
    return list;
  }
  render() {
    const {theme,tiles}=this.state;
    const restore = this.root.activeElement?.classList.contains('tile');
    this.$('.frame').dataset.theme=theme;
    this.options.onTheme?.(theme);
    this.$('.themes span').textContent=theme[0].toUpperCase()+theme.slice(1);
    this.$('.undo').disabled=!this.history.length;
    this.grid.replaceChildren(...tiles.map(t=>this.drawTile(this.catalog.get(t.id),t.size)));
    this.$('.adjust').hidden=!tiles.length;
    this.$('.remove').disabled=tiles.length<=1;
    if (!tiles.length) return;
    this.select(tiles.some(t=>t.id===this.selected)?this.selected:tiles[0].id);
    if (restore) this.focus();
  }
  select(id) {
    const row=this.state.tiles.find(t=>t.id===id);
    if (!row) return;
    this.selected=id;
    for (const card of this.grid.children) {
      const active=card.dataset.id===id;
      card.tabIndex=active?0:-1;
      card.setAttribute('aria-pressed',String(active));
    }
    this.$('.selection strong').textContent=this.tile.title;
    for (const b of this.root.querySelectorAll('[data-size]')) b.setAttribute('aria-pressed',String(b.dataset.size===row.size));
  }
  focus() { this.grid.querySelector('[aria-pressed=true]')?.focus({preventScroll:true}); }
  reveal() {
    const card=this.grid.querySelector('[aria-pressed=true]');
    if (this.root.activeElement!==this.input) {
      this.focus();
      card?.scrollIntoView({block:'nearest'});
    }
  }
  move(from,to) {
    if (from===to) return;
    const tiles=this.state.tiles.slice();
    const i=tiles.findIndex(t=>t.id===from),j=tiles.findIndex(t=>t.id===to);
    if (i<0||j<0) return;
    tiles.splice(j,0,tiles.splice(i,1)[0]);
    this.selected=from;this.change(tiles);this.reveal();
  }
  step(dir,move=false) {
    if (!this.tile) return;
    const horizontal=dir==='left'||dir==='right';
    const sign=dir==='up'||dir==='left'?-1:1;
    const box=this.grid.querySelector('[aria-pressed=true]').getBoundingClientRect();
    let best=Infinity, target;
    for (const card of this.grid.children) {
      const b=card.getBoundingClientRect();
      const primary=horizontal?(sign>0?b.left-box.right:box.left-b.right):(sign>0?b.top-box.bottom:box.top-b.bottom);
      if (primary < -1) continue;
      const gap=horizontal?Math.max(0,b.top-box.bottom,box.top-b.bottom):Math.max(0,b.left-box.right,box.left-b.right);
      const offset=horizontal?Math.abs(b.top+b.height/2-box.top-box.height/2):Math.abs(b.left+b.width/2-box.left-box.width/2);
      const score=gap*8+primary+offset/4;
      if (score<best) { best=score;target=card.dataset.id; }
    }
    if (!target) return this.say('No tile in that direction.');
    if (move) this.move(this.selected,target);
    else {this.select(target);this.reveal()}
    return true;
  }
  resize(size) {
    if (!this.tile) return;
    const current=this.state.tiles.find(t=>t.id===this.selected).size;
    const value=size || ({small:'wide',wide:'large',large:'small'})[current];
    if (current!==value) this.change(this.state.tiles.map(t=>t.id===this.selected?{...t,size:value}:t));
  }
  remove() {
    if (!this.tile) return;
    const name=this.tile.title;
    if (this.state.tiles.length<=1) return this.say('Keep at least one tile on your dashboard.');
    this.change(this.state.tiles.filter(t=>t.id!==this.selected));
    this.say('Removed '+name+' from this layout. Undo restores it.');
  }
  add(t) {
    if (!this.state.tiles.some(row=>row.id===t.id)) {
      if (this.state.tiles.length>=48) return this.say('You can pin up to 48 tiles.');
      this.selected=t.id;
      this.change([...this.state.tiles,{id:t.id,size:t.defaultSize||'small'}]);
    }
    this.select(t.id);this.reveal();
    this.say(t.title+' is selected. '+t.detail);
  }

  show(title,...content) {
    this.$('#dialog-title').textContent=title;
    this.$('.dialog-body').replaceChildren(...content);
    if (!this.modal.open) this.modal.showModal();
  }
  inspect() {
    const t=this.tile;
    if (!t) return;
    const parts=[this.el('p','stat',t.value+' '+(t.unit||'')),this.el('p','',t.detail),this.rows(t.items)];
    if (t.open) parts.push(this.button(t.openLabel||'Open tile',()=>{
      this.modal.close();this.leave(t.open)
    },'primary'));
    this.show(t.title,...parts);
  }
  library() {
    if (!this.state) return;
    const search=this.el('input','search'), choices=this.el('div','choices');
    search.type='search';search.placeholder='Search products, rooms or metrics';
    search.setAttribute('aria-label','Find a tile');
    search.oninput=()=>{
      choices.replaceChildren();
      for (const t of this.catalog.values()) {
        if (![t.title,t.subtitle,t.kind,t.id].join(' ').toLowerCase().includes(search.value.trim().toLowerCase())) continue;
        const b=this.button('',()=>{this.modal.close();this.add(t)});
        const caption=this.el('span','');
        caption.append(this.el('strong','',t.title),this.el('small','',t.subtitle));
        b.append(this.icon(t.kind),caption,this.el('small','',this.state.tiles.some(v=>v.id===t.id)?'Select':'+ Add'));
        choices.append(b);
      }
      if (!choices.children.length) choices.append(this.el('p','','No matching tiles.'));
    };
    search.oninput();this.show('Tile library',search,choices);search.focus();
  }
  themePicker() {
    if (!this.state) return;
    const choices=this.el('div','choices');
    for (const theme of ['Paper','Midnight','Grove']) {
      const b=this.button(theme,()=>{this.modal.close();this.theme(theme.toLowerCase())},'swatch');
      b.dataset.theme=theme.toLowerCase();b.prepend(this.el('i'));
      b.setAttribute('aria-pressed',String(this.state.theme===b.dataset.theme));
      choices.append(b);
    }
    this.show('Choose a theme',choices);
  }
  theme(name) {
    if (!this.state) return;
    const theme=name||({paper:'midnight',midnight:'grove',grove:'paper'})[this.state.theme];
    if (theme!==this.state.theme) this.change(this.state.tiles,theme);
    this.say('Theme set to '+theme+'.');
  }
  help() {
    const items=[
      ['Arrow keys','Select the nearest tile'],['Shift + arrow','Move the selected tile'],
      ['Enter','Inspect a focused tile'],['R','Cycle tile size'],['A','Add or find a tile'],
      ['T','Switch theme'],['Ctrl / ⌘ + Z','Undo layout change'],['/','Focus chat'],
      ['Alt + V','Start or stop voice input'],['Esc','Leave chat or close a dialog'],['?','These shortcuts']
    ];
    this.show('Keyboard shortcuts',this.rows(items.map(([name,value])=>({name,value}))),
      this.el('p','','With the dashboard focused, use keys or type commands like “select Billing”, “add Security”, “move down”, “size wide”, “theme grove”, “summary”, “remove” or “undo”.'),
      this.el('p','','Chat reads available tile data and controls this dashboard. Messages stay in the open view. Voice transcribes into the same input for review.'));
  }
  key(e) {
    if (this.modal.open || e.isComposing || !this.state || e.defaultPrevented) return;
    const key=e.key.toLowerCase();
    if (e.altKey && key==='v') {e.preventDefault();if (!e.repeat) this.voice();return}
    if (e.target===this.input) {
      if (key==='escape') {this.stopVoice();this.focus()}
      return;
    }
    if (e.ctrlKey||e.metaKey||e.altKey) {
      if ((e.ctrlKey||e.metaKey) && key==='z' && !e.shiftKey) {e.preventDefault();this.undo()}
      return;
    }
    if (/^arrow(left|right|up|down)$/.test(key)) {
      e.preventDefault();this.step(key.slice(5),e.shiftKey);return;
    }
    if (key==='enter' && e.target.classList.contains('tile')) { e.preventDefault();this.inspect();return }
    const actions={'/':()=>this.input.focus(),'?':()=>this.help(),a:()=>this.library(),r:()=>this.resize(),t:()=>this.theme()};
    if (Object.hasOwn(actions,key)) { e.preventDefault();if (!e.repeat) actions[key]() }
  }
  say(text,who='reply') {
    const log=this.$('.log');
    log.append(this.el('div','message '+who,text));
    if (log.children.length>40) log.firstChild.remove();
    log.scrollTop=log.scrollHeight;
  }
  summary(t) {
    return [t.title+' · '+t.value+' '+(t.unit||''),t.detail,...(t.items||[]).slice(0,4).map(i=>i.name+' · '+i.value)].join('\n');
  }
  command(text) {
    this.say(text,'user');
    const cmd=text.toLowerCase().trim().replace(/^\//,'').replace(/[.?!]+$/,'').replace(/\s+/g,' ');
    if (cmd==='help'||cmd==='shortcuts') return this.help();
    if (['add','add tile','library'].includes(cmd)) return this.library();
    if (cmd==='undo') return this.undo();
    if (cmd==='remove'||cmd==='remove tile') return this.remove();
    if (cmd==='reset layout') return this.reset();
    if (cmd==='theme') return this.themePicker();
    if (cmd==='details'||cmd==='open') return this.inspect();
    if (['summary','what’s here',"what's here",'what is here','status','explain'].includes(cmd) && this.tile) {
      return this.say(this.summary(this.tile));
    }
    let m;
    if ((m=cmd.match(/^(?:switch to |theme |set theme )(paper|grove|midnight)(?: theme)?$/))) return this.theme(m[1]);
    if ((m=cmd.match(/^(?:(?:size|resize|make)(?: tile)? )?(small|wide|large)$/)) && this.tile) {
      this.resize(m[1]); return this.say(this.tile.title+' is '+m[1]+'.');
    }
    if ((m=cmd.match(/^(?:(move|go|select)(?: tile)? )?(left|right|up|down)$/))) {
      if (this.step(m[2],m[1]==='move')) this.say(this.tile.title+' selected.');
      return;
    }
    const question=cmd.match(/^(?:why is |tell me about |what is |explain |show |select |add |pin |open )(.+?)(?: blocked)?$/);
    const needle=question?question[1]:cmd;
    const match=[...this.catalog.values()].filter(t=>[t.title,t.subtitle+' '+t.title,t.id].some(v=>v.toLowerCase()===needle));
    if (match.length===1) {
      const t=match[0];
      if (/^(add|pin) /.test(cmd)) return this.add(t);
      if (this.state.tiles.some(r=>r.id===t.id)) {this.select(t.id);this.reveal()}
      this.say(this.summary(t));
      if (cmd.startsWith('open ') && this.selected===t.id) this.inspect();
    } else this.say(match.length?'Several tiles match. Choose one in the tile library.':'Try “summary”, “add tile”, “move left” or “help”.');
  }
  stopVoice() {
    if (!this.recognition) return;
    const r=this.recognition;this.recognition=null;
    r.onend=r.onerror=r.onresult=null;
    try { r.abort() } catch {}
    this.$('.voice')?.classList.remove('listening');
  }
  voice() {
    if (this.recognition) {this.stopVoice();this.say('Voice input stopped.');return}
    const Recognizer=window.SpeechRecognition||window.webkitSpeechRecognition;
    if (!Recognizer || !window.isSecureContext) {
      this.say('Voice input is unavailable in this browser. Use the chat box or your keyboard’s dictation.');
      this.input.focus();return;
    }
    const begin=()=>{
      this.modal.close();
      try {
        const r=this.recognition=new Recognizer();
        r.lang=document.documentElement.lang||'en';
        r.continuous=false;r.interimResults=false;
        r.onresult=e=>{
          if (this.recognition!==r) return;
          const phrase=e.results[0][0].transcript.trim();
          this.input.value=[this.input.value.trim(),phrase].filter(Boolean).join(' ').slice(0,300);
          this.input.focus();
          this.say('Check the transcript, then press Enter to run it.');
        };
        r.onerror=()=>{if(this.recognition===r){this.say('Could not hear a command. Check microphone permissions or type instead.');this.stopVoice()}};
        r.onend=()=>{if (this.recognition===r) this.stopVoice()};
        this.$('.voice').classList.add('listening');
        r.start();this.say('Listening for one command… Press Alt + V to cancel.');
      } catch { this.stopVoice();this.say('Unable to start voice input. You can still type commands.'); }
    };
    this.show('Use voice input?',this.el('p','','Your browser may send audio to its speech recognition provider. Avoid speaking sensitive information. Hashish does not store audio. Review the transcript before pressing Enter.'),
      this.button('Listen once',begin,'primary'));
  }
};
