'use strict';

// The renderer passes slot numbers and path characters to the V module.
// Labels, catalog IDs and the DOM stay in this adapter.
const paneEngine=globalThis.VroomPanes;
const themeLabels={paper:'Paper',midnight:'Midnight',grove:'Grove',system:'System','system-grove':'System · Grove'};
const paneSizes=['','small','wide','large'];
const paneDirections=['','left','right','up','down'];
const paneOps={validate:0,arrange:1,keep:2,split:3,balance:4,ratio:5,move:6,shift:7,grid:8};
function paneChange(tiles,operation,{selected=-1,target=-1,argument=0,path='',extra,allowed}={}) {
  if (!tiles.length) return [];
  const invalid=()=>{throw Error('Invalid pane layout')};
  if (tiles.length>48 || new Set(tiles.map(t=>t.id)).size!==tiles.length) invalid();
  const {cells}=paneEngine;
  function encode(row,value) {
    if (typeof value!=='string' || value.length>48) invalid();
    cells[row+3]=value.length;
    for (let j=0;j<value.length;j++) cells[row+4+j]=value.charCodeAt(j);
  }
  encode(143*52,path);
  for (let i=0;i<tiles.length;i++) {
    const row=52*i,t=tiles[i];
    cells[row+1]=paneSizes.indexOf(t.size);
    cells[row+2]=Number(!allowed||allowed(t));
    if (Object.hasOwn(t,'pane')) encode(row,t.pane);
    else cells[row+3]=-1;
  }
  const n=paneEngine.pane_layout(tiles.length,paneOps[operation],selected,target,argument);
  if (n < -1) return n;
  if (n < 0 || n > 48) invalid();
  if (operation==='validate') return tiles;
  return Array.from({length:n},(_,i)=>{
    const row=(144+i)*52,idx=cells[row],length=cells[row+3];
    const tile=idx===tiles.length?extra:tiles[idx];
    if (!tile || length < -1 || length > 48) invalid();
    const {pane,...rest}=tile;
    if (length>=0) rest.pane=String.fromCharCode(...cells.subarray(row+4,row+4+length));
    return rest;
  });
}

function paneTree(tiles) {
  paneChange(tiles,'validate');
  if (tiles[0]?.pane===undefined) return null;
  const root={};
  for (const tile of tiles) {
    let node=root;
    for (let j=0;j<tile.pane.length;j+=4) {
      node.split=tile.pane.slice(j,j+3);
      node=node[tile.pane[j+3]]??={};
    }
    node.tile=tile;
  }
  return root;
}

const keepTiles=(tiles,allowed)=>paneChange(tiles,'keep',{allowed});
const tilePanes=tiles=>paneChange(tiles,'arrange');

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
          <div class="layout-bar" role="group" aria-label="Layout controls">
            <div class="mode" role="group" aria-label="Layout">
              <button class="grid-mode" aria-pressed="true">Grid</button>
              <button class="pane-mode" aria-pressed="false">Panes</button>
            </div>
            <div class="split-tools">
              <button class="split-right" title="Split right (H)">Split right<kbd aria-hidden="true">H</kbd></button>
              <button class="split-down" title="Split down (V)">Split down<kbd aria-hidden="true">V</kbd></button>
              <button class="balance" aria-label="Balance panes" title="Balance panes (B)" hidden></button>
              <button class="zoom" aria-label="Zoom tile" aria-pressed="false" title="Zoom tile (Z)"></button>
            </div>
          </div>
          <div class="tools">
            <span class="saved" role="status">Loading…</span>
            <button class="undo" title="Undo layout change (Ctrl + Z)" aria-label="Undo layout change" disabled></button>
            <button class="keys" title="Keyboard shortcuts (?)" aria-label="Keyboard shortcuts"></button>
            <button class="themes" title="Change theme (T)"><i></i><span>Paper</span></button>
            <button class="add primary">Add tile</button>
          </div>
        </div>
        <div class="notice" role="alert" hidden></div>
        <div class="pane-feedback" role="status" aria-atomic="true"></div>
        <div class="workspace">
          <div class="tiles" role="group" aria-label="Dashboard tiles"></div>
          <div class="panel-status" hidden><span class="panel-count" role="status" aria-atomic="true"></span><span class="panel-guide">Swipe or type “next”</span></div>
          <div class="sizes" role="group" aria-label="Tile size">
            <button data-size="small">Small</button><button data-size="wide">Wide</button><button data-size="large">Large</button>
          </div>
          <div class="foot"><button class="back"></button><button class="restore">Reset layout</button></div>
          <div class="dock">
            <div class="adjust" hidden>
              <div class="selection"><span class="kicker">Selected tile</span><strong></strong></div>
              <button class="remove" title="Remove from dashboard" aria-label="Remove selected tile"></button>
              <button class="inspect">Details</button>
            </div>
            <aside id="chat-history" hidden>
              <div class="chat-heading"><h2>Vroom chat</h2><small>Local commands</small><button class="hide-chat" aria-label="Close chat"></button></div>
              <div class="log" role="log" aria-label="Dashboard conversation"></div>
              <div class="suggestions"></div>
            </aside>
            <div class="pad">
              <div class="pad-copy">
                <button type="button" class="pad-mode" aria-pressed="false">Move tile</button>
                <button type="button" class="pad-resize" aria-pressed="false" hidden>Resize</button>
                <small>Or hold Shift + arrow</small>
              </div>
              <div class="arrows" role="group" aria-label="Directional keys"></div>
            </div>
            <form><div class="composer">
              <button type="button" class="chat-toggle" aria-label="Vroom chat" aria-controls="chat-history" aria-expanded="false" title="Chat history"></button>
              <input type="text" placeholder="Vroom chat  /help" aria-label="Dashboard command" maxlength="300" autocomplete="off" spellcheck="false">
              <button class="voice" type="button" aria-label="Voice input" title="Voice input (Alt + V)"></button>
              <button class="send primary" aria-label="Send command" title="Send command (Enter)"></button>
            </div></form>
          </div>
        </div>
        <dialog aria-labelledby="dialog-title"><div class="dialog-head"><h2 id="dialog-title"></h2><button aria-label="Close"></button></div><div class="dialog-body"></div></dialog>
      </div>`;
    const $ = this.$ = s => this.root.querySelector(s);
    this.grid = $('.tiles');
    this.dock = $('.dock');
    this.chat = $('#chat-history');
    $('.chat-toggle').onclick = () => this.toggleChat(this.chat.hidden);
    $('.hide-chat').onclick = () => {this.toggleChat(false);this.input.focus()};
    const signal=this.cancel.signal;
    this.scheme=matchMedia('(prefers-color-scheme: dark)');
    this.scheme.addEventListener('change',()=>{if(this.alive&&this.state)this.paintTheme()},{signal});
    document.addEventListener('pointerdown',e=>{
      if (!this.chat.hidden && !e.composedPath().includes(this.dock)) this.toggleChat(false);
    },{signal});
    const place=()=>{if (!this.chat.hidden) this.placeChat()};
    window.addEventListener('resize',place,{signal});
    window.addEventListener('scroll',place,{capture:true,signal});
    this.root.addEventListener('scroll',place,{capture:true,signal});
    this.input = $('input');
    this.modal = $('dialog');
    $('h1').textContent = options.title || 'Product dashboard';
    $('.eyebrow').textContent = options.subtitle || 'Vroom';
    for (const [selector,icon] of Object.entries({
      '.add':'plus','.undo':'undo','.keys':'keys','.remove':'trash','.voice':'mic',
      '.send':'send','.chat-toggle':'room','.hide-chat':'close','.dialog-head button':'close','.inspect':'info','.jump':'room',
      '.split-right':'splitX','.split-down':'splitY','.balance':'balance','.grid-mode':'grid','.pane-mode':'panes','.zoom':'expand'
    })) $(selector).prepend(this.icon(icon));
    $('.back').textContent = options.closeLabel || 'Back to map';
    $('.back').onclick = () => this.leave(options.onClose);
    $('.jump').onclick = () => { this.input.focus();this.input.scrollIntoView({block:'center'}) };
    const mode = $('.pad-mode'),resize = $('.pad-resize');
    for (const button of [mode,resize]) button.onclick=()=>{
      button.setAttribute('aria-pressed',String(button.getAttribute('aria-pressed')!=='true'));
      (button===mode?resize:mode).setAttribute('aria-pressed','false');
      this.padHint();
    };
    $('.add').onclick = () => this.library();
    $('.grid-mode').onclick = () => this.layout(false);
    $('.pane-mode').onclick = () => this.layout(true);
    $('.split-right').onclick = () => this.library('x');
    $('.split-down').onclick = () => this.library('y');
    $('.balance').onclick = () => this.balance();
    $('.zoom').onclick = () => this.zoom();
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
      const b = this.button('', e => resize.getAttribute('aria-pressed')==='true'?
        this.shiftDivider(dir):this.step(dir,e.shiftKey||mode.getAttribute('aria-pressed')==='true'),dir);
      b.setAttribute('aria-label','Navigate ' + dir);
      b.title = 'Navigate ' + dir + ' (Shift to move)';
      b.append(this.icon(dir));
      $('.arrows').append(b);
    }
    $('.voice').onclick = () => this.voice();
    $('form').onsubmit = e => {
      e.preventDefault();
      const text = this.input.value;
      if (text.trim() && (this.state || this.mobile)) { this.input.value = ''; this.command(text.trim(),text); }
    };
    this.root.addEventListener('keydown',e => this.key(e),{signal:this.cancel.signal});
    document.addEventListener('visibilitychange',() => {
      if (document.hidden) this.stopVoice();
    },{signal:this.cancel.signal});
    this.bindPanels(host,signal);
    this.boot();
  }

  bindPanels(host,signal) {
    const media=matchMedia('(max-width: 700px)');
    const frame=this.$('.frame');
    this.fitMobile=()=>{
      const viewport=window.visualViewport;
      const bottom=viewport?viewport.offsetTop+viewport.height:innerHeight;
      frame.style.setProperty('--mobile-height',Math.max(160,bottom-host.getBoundingClientRect().top)+'px');
    };
    const fit=()=>{
      if (!this.mobile) return;
      const log=this.$('.log');
      // Follow the newest reply through a keyboard/viewport resize only
      // while the reader is still where revealMessage left the log.
      if (!this.chat.hidden && this.revealedAt===log.scrollTop) this.revealMessage();
      else {
        this.revealedAt=null;
        this.fitMobile();
      }
    };
    const switchView=()=>{
      this.stopVoice();
      this.mobile=media.matches;
      frame.classList.toggle('mobile',this.mobile);
      this.$('.panel-status').hidden=!this.mobile;
      this.input.placeholder=this.mobile?'Type help':'Vroom chat  /help';
      if (this.modal.open) this.modal.close();
      this.$('.suggestions').replaceChildren(...(this.mobile?['Next','Panels','Help']:['What’s here?','Move right','Help'])
        .map(prompt=>this.button(prompt,()=>this.command(prompt))));
      fit();
      if (this.state) this.render();
    };
    switchView();
    media.addEventListener('change',switchView,{signal});
    window.addEventListener('resize',fit,{signal});
    window.visualViewport?.addEventListener('resize',fit,{signal});
    window.visualViewport?.addEventListener('scroll',fit,{signal});
    document.addEventListener('keydown',e=>{
      if (this.mobile && (e.target===document.body || e.target===document.documentElement) &&
          host.isConnected && !host.closest('[inert],[hidden]') && !document.querySelector('dialog[open]')) this.key(e);
    },{signal});
    let start;
    const passive={signal,passive:true};
    this.grid.addEventListener('touchstart',e=>{
      start=null;
      if (!this.mobile || e.touches.length!==1 || !this.tile || this.modal.open) return;
      const finger=e.touches[0];
      start={x:finger.clientX,y:finger.clientY,id:finger.identifier,card:this.activeCard};
    },passive);
    this.grid.addEventListener('touchcancel',()=>{start=null},passive);
    this.grid.addEventListener('touchend',e=>{
      const from=start;
      start=null;
      if (!from || !this.mobile || e.touches.length || this.activeCard!==from.card || this.modal.open) return;
      const finger=e.changedTouches[0];
      if (!finger || finger.identifier!==from.id) return;
      const delta=paneEngine.panel_swipe(finger.clientX-from.x,finger.clientY-from.y,this.grid.clientWidth);
      if (delta) this.turnPanel(delta);
    },passive);
  }
  drawPanel() {
    const tile=this.tile;
    const panel=this.el('section','tile');
    panel.tabIndex=-1;
    panel.setAttribute('role','region');
    panel.setAttribute('aria-current','true');
    panel.setAttribute('aria-label',this.tileLabel(tile));
    panel.dataset.id=tile.id;
    panel.dataset.kind=tile.kind;
    this.drawWindow(panel,tile);
    const restore=this.root.activeElement?.matches('.tile');
    this.mountPanel(panel);
    if (restore) this.focus();
    const tiles=this.state.tiles;
    const number=tiles.findIndex(t=>t.id===this.selected)+1;
    const count=this.$('.panel-count');
    count.textContent=number+' / '+tiles.length;
    count.setAttribute('aria-label',tile.title+', panel '+number+' of '+tiles.length);
    this.$('.panel-guide').textContent=tiles.length>1?'Swipe or type “next”':'Type “add tile” for more';
  }
  mountPanel(panel) {this.grid.replaceChildren(panel)}
  turnPanel(delta) {
    const rows=this.state.tiles;
    const index=paneEngine.panel_index(rows.length,rows.findIndex(t=>t.id===this.selected),delta);
    if (index<0) return;
    if (rows.length===1) return this.panelList(true);
    this.showPanel(index);
  }
  showPanel(index) {
    this.select(this.state.tiles[index].id);
    this.toggleChat(false);
  }
  panelList(all=false) {
    this.toggleChat(true);
    const items=all?[...this.catalog.values()]:this.state.tiles.map(row=>this.catalog.get(row.id));
    const names=new Map();
    for (const item of items) names.set(item.title,(names.get(item.title)||0)+1);
    const rows=items.map((t,i)=>(all?'• ':'/'+(i+1)+'  ')+(names.get(t.title)===1?t.title:t.subtitle+' '+t.title));
    const example=Math.min(3,items.length);
    this.say(all?'Available panels · Type “add” and a name.\n'+rows.join('\n'):
      'Saved panels\n'+rows.join('\n')+'\nType /'+example+' or panel '+example+' to switch. You can also type “select” and a name.');
  }
  panelHelp() {
    this.toggleChat(true);
    this.say('Swipe left or right, or type next or previous. Type panels to see the numbers.\n'+
      'Jump to a panel with /3 or panel 3. Alt + 1–9 works while typing.\n'+
      'Use summary, open, add tile or theme midnight. '+(this.options.onRun?
        'Type initial or ready to change runs. Type matrix for the service matrix.':'Type map to return to the product map.')+
      (this.tile?.models?'\nType model to choose this Vroom’s default provider. Type /tools to review your tools.':'')+
      (this.tile?.compact?'\nType /compact to review older messages. Add an optional focus after the command.':'')+
      '\n← → switch panels. While typing, use Alt + ← or →. / focuses chat. Esc closes chat.');
  }
  panelKey(e) {
    // Option can change the printed digit on a hardware keyboard.
    const label=/^Digit[1-9]$/.test(e.code)?e.code.at(-1):e.key.toLowerCase();
    const key=['arrowleft','arrowright','/','?','escape','v','1','2','3','4','5','6','7','8','9'].indexOf(label)+1;
    const action=paneEngine.mobile_key(key,Number(e.target===this.input),e.ctrlKey,e.metaKey,e.shiftKey,
      e.altKey,e.repeat,e.isComposing,e.keyCode,e.defaultPrevented || e.getModifierState('AltGraph'),this.state.tiles.length);
    if (!action) return;
    e.preventDefault();
    if (action===8) return this.blocked('Panel unavailable. Type “panels” to see the numbers.');
    if (action<0 || action===1 || action===2) {
      if (action<0) this.showPanel(-action-1);
      else this.turnPanel(action===1?-1:1);
      if (e.target!==this.input) this.focus();
    }
    if (action===3) this.input.focus();
    if (action===4) this.panelHelp();
    if (action===5) {this.stopVoice();this.toggleChat(false);this.focus()}
    if (action===6) this.voice();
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
      panes:'M3 4h18v16H3ZM12 4v16M12 12h9',
      splitX:'M2 4h20v16H2ZM11 4v16M14 12h5m-2.5-2.5L19 12l-2.5 2.5',
      splitY:'M3 2h18v20H3ZM3 11h18M12 14v5m-2.5-2.5L12 19l2.5-2.5',
      balance:'M12 3v18M2 12h7m-3-3 3 3-3 3m16-3h-7m3-3-3 3 3 3',
      info:'M21 12a9 9 0 1 1-18 0 9 9 0 0 1 18 0M12 11v5m0-9v.4',
      shrink:'M4 10h6V4M14 4v6h6M20 14h-6v6M10 20v-6H4',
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
    return tilePanes((pinned.length ? pinned : all.slice(0,6)).slice(0,48)
      .map((t,i) => ({id:t.id,size:t.defaultSize || (i < 2 ? 'wide' : 'small')})));
  }
  async boot() {
    try {
      const state = await this.options.read();
      if (!this.alive) return;
      this.hydrate(state);
      this.say(this.mobile?'Swipe between panels or type “help” for commands.':
        'Select a tile for a summary, or type “split right” to add a pane.');
      if (this.root.activeElement == null && [document.body,document.getElementById('dashboard')].includes(document.activeElement)) this.focus();
    } catch {
      if (!this.alive) return;
      this.$('.saved').textContent = 'Unavailable';
      this.alert('Could not load your dashboard. Reopen it to retry.');
    }
  }
  hydrate(state) {
    if (!Object.hasOwn(themeLabels,state.theme)) throw Error('Invalid theme');
    this.zoomed=false;
    this.state = {revision:state.revision,theme:state.theme,tiles:keepTiles(state.tiles,t=>this.catalog.has(t.id))};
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
    this.modal.close();this.toggleChat(false);this.$('.log').replaceChildren();
    this.state.tiles = keepTiles(this.state.tiles,t=>this.catalog.has(t.id));
    if (!this.catalog.has(this.selected)) this.zoomed=false;
    if (!this.state.tiles.length) this.state.tiles = this.defaults();
    this.render();
    this.say('Dashboard updated.');
  }
  destroy() {
    this.options?.models?.cancel();
    this.alive = false;
    clearTimeout(this.feedbackTimer);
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
  // Keep the explanation in history. Announce it once even when the log is closed.
  blocked(text) {
    this.say(text);
    if (!this.chat.hidden) return;
    this.clearFeedback();
    this.$('.pane-feedback').textContent=text;
    this.feedbackTimer=setTimeout(()=>this.clearFeedback(),4000);
  }
  clearFeedback() {
    clearTimeout(this.feedbackTimer);
    this.$('.pane-feedback').textContent='';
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
  change(tiles,theme=this.state.theme,record=true,selected=this.selected) {
    if (!tiles.length) return this.blocked('Keep at least one tile.');
    if (tiles.length>48) return this.blocked('You can pin up to 48 tiles.');
    paneTree(tiles);
    if (record) {
      if (this.history.length >= 30) this.history.shift();
      this.history.push({tiles:this.state.tiles,theme:this.state.theme,selected:this.selected});
    }
    this.selected=selected;
    this.state = {...this.state,tiles,theme};
    this.render();this.persist();
  }
  undo() {
    const prev = this.history.pop();
    if (prev) { this.zoomed=false;this.change(prev.tiles,prev.theme,false,prev.selected) }
    else this.blocked('No changes to undo.');
  }
  reset() {
    if (!this.state) return;
    this.zoomed=false;
    this.change(this.defaults());
    this.say('Default tiles restored.');
  }
  get selected() { return this.activeId }
  set selected(id) {
    if (this.activeId !== id) this.options?.models?.cancel();
    this.activeId=id;
  }
  get tile() { return this.catalog.get(this.selected); }
  tileLabel(t) { return [t.title,t.subtitle].filter(Boolean).join(' · '); }
  marked(label,item) {
    const mark=item.sessionMark?.();
    if (mark) label.prepend(mark);
    return label;
  }
  drawTile(t,size) {
    const card = this.button('',()=>this.select(t.id),'tile '+size);
    card.dataset.id = t.id;card.dataset.kind = t.kind;card.draggable = true;
    card.setAttribute('aria-label',this.tileLabel(t) + ', ' + t.value + ' ' + (t.unit || ''));
    if (this.tiled) this.drawWindow(card,t);
    else this.drawGridCard(card,t,size);
    if (t.sessionMark) {
      card.dataset.label=card.getAttribute('aria-label');
      const mark=card.querySelector('[data-session-mark]');
      if (mark?.title) card.setAttribute('aria-label',card.dataset.label+', '+mark.title);
    }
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
  drawGridCard(card,t,size) {
    const top=this.el('span','top'), icon=this.el('span','symbol');
    icon.append(this.icon(t.kind==='rooms'?'room':t.kind));
    const category=this.el('span','category',t.subtitle||t.kind);
    top.append(icon,category,this.icon('grip'));
    const value=this.el('span','number');
    value.append(this.el('strong',t.tone || '',t.value),this.el('span','unit',t.unit));
    card.append(top,this.marked(this.el('span','name',t.title),t),value);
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
  }
  // The title stays visible while the records scroll. All displayed values
  // come from this authorized snapshot and never enter layout preferences.
  drawWindow(card,t) {
    card.classList.add('pane-window');
    const title=this.el('span','window-head');
    const name=this.marked(this.el('span','name',t.title),t);
    name.title=[t.subtitle,t.title].filter(Boolean).join(' · ');
    const count=this.el('span','number');
    count.append(this.el('strong',t.tone||'',t.value));
    if (t.unit) count.append(this.el('span','unit',t.unit));
    title.append(this.icon(t.kind==='rooms'?'room':t.kind),name,count,this.icon('grip'));
    // One focusable scroller per pane. Nested overflow would add an
    // unnamed Tab stop for every list, including unselected tiles.
    const heading=this.el('span','window-heading');
    heading.append(title);
    const body=this.el('span','window-content');
    const rows=t.windowRows || t.items || [];
    const columns=t.windowColumns || ['Name','Value'];
    const meters=t.kind==='apis'||t.kind==='gateways';
    const max=meters?Math.max(1,...rows.map(r=>r.value)):0;
    if (columns.length===3) card.classList.add('three');
    if (t.windowNote) body.append(this.el('span','window-note',t.windowNote));
    const record=(item,header=false)=>{
      const line=this.el('span',header?'window-record window-labels':'window-record');
      const label=this.el('span','window-key',item.name);
      const value=this.el('span','window-value',item.value);
      line.append(this.marked(label,item));
      if (columns.length===3) line.append(this.el('span','window-note-cell',item.note));
      if (!header && meters) {
        const bar=this.el('span','window-meter');
        bar.style.width=(100*item.value/max)+'%';
        bar.setAttribute('aria-hidden','true');
        value.prepend(bar);
      }
      if (item.tone==='warn'||item.tone==='good') value.classList.add('window-status',item.tone);
      line.append(value);
      if (!header) line.title=[item.name,item.note,item.value].filter(v=>v!=null).join(' · ');
      return line;
    };
    if (rows.length) {
      heading.append(record({name:columns[0],note:columns[1],value:columns.at(-1)},true));
      for (const row of rows) body.append(record(row));
    } else body.append(this.el('span','window-empty',t.detail||'No records in this view.'));
    card.append(heading,body);
    card.setAttribute('aria-description',[t.detail,'Page Up and Page Down scroll records. Enter opens details.'].filter(Boolean).join(' '));
    card.onkeydown=e=>{
      const key=['PageUp','PageDown','Home','End'].indexOf(e.key)+1;
      if (!key) return;
      const delta=paneEngine.pane_scroll(key,card.scrollHeight,card.clientHeight,heading.offsetHeight,
        e.ctrlKey || e.altKey || e.metaKey || e.shiftKey,e.isComposing,e.keyCode,e.defaultPrevented);
      if (delta) {
        e.preventDefault();
        card.scrollTop+=delta;
      }
    };
  }
  rows(items=[]) {
    const list = this.el('span','list');
    for (const item of items) {
      const line = this.el('span','item');
      line.append(this.marked(this.el('span','',item.name),item),this.el('strong','',item.value));
      list.append(line);
    }
    return list;
  }
  get tiled() { return this.state?.tiles[0]?.pane!==undefined; }
  get activeCard() { return this.grid.querySelector(this.mobile?'.tile:not([hidden])':'.tile[aria-pressed=true]'); }
  padHint() {
    const resizing=this.$('.pad-resize').getAttribute('aria-pressed')==='true';
    const moving=this.$('.pad-mode').getAttribute('aria-pressed')==='true';
    this.$('.pad-copy small').textContent=resizing?'Move divider 5%':moving?'Move selected tile':'Select a tile';
    const action=resizing?'Resize':moving?'Move':'Navigate';
    for (const arrow of this.root.querySelectorAll('.arrows button')) {
      arrow.title=action+' '+arrow.className;
      arrow.setAttribute('aria-label',arrow.title);
    }
  }
  layout(panes) {
    if (!this.tile || panes===this.tiled) return;
    this.zoomed=false;
    const tiles=panes?tilePanes(this.state.tiles):paneChange(this.state.tiles,'grid');
    this.change(tiles);this.reveal();
  }
  split(axis,tile) {
    if (!this.tile || !tile || tile.id===this.selected) return;
    const rows=this.state.tiles;
    const existing=rows.find(t=>t.id===tile.id);
    const next=paneChange(rows,'split',{
      selected:rows.findIndex(t=>t.id===this.selected),target:existing?rows.indexOf(existing):rows.length,
      argument:axis==='x'?1:2,extra:{id:tile.id,size:tile.defaultSize||'small'}
    });
    if (next===-2) return this.blocked('This dashboard has 48 tiles. Move an existing tile or remove one.');
    if (next===-3) return this.blocked('Maximum split depth reached. Select a larger pane.');
    this.zoomed=false;
    this.change(next,this.state.theme,true,tile.id);
    this.reveal();
    this.say((existing?'Moved ':'Added ')+tile.title+' '+(axis==='x'?'to the right.':'below.'));
  }
  zoom() {
    if (!this.tile) return;
    this.zoomed=!this.zoomed;
    this.render();this.reveal();
  }
  balance() {
    if (!this.tiled) return this.blocked('Switch to Panes to balance dividers.');
    const tiles=paneChange(this.state.tiles,'balance');
    if (tiles.some((t,i)=>t.pane!==this.state.tiles[i].pane)) this.change(tiles);
    this.say('Panes balanced.');
  }
  setRatio(path,ratio,focus=false) {
    const tiles=paneChange(this.state.tiles,'ratio',{path,argument:paneEngine.clamp_ratio(ratio)});
    if (tiles.some((t,i)=>t.pane!==this.state.tiles[i].pane)) this.change(tiles);
    else if (ratio<10 || ratio>90) this.blocked('Divider limit reached.');
    if (focus) this.grid.querySelector('[data-path="'+path+'"]')?.focus({preventScroll:true});
  }
  shiftDivider(dir,step=5) {
    if (!this.tiled || this.zoomed) return this.blocked('Show all panes to resize a divider.');
    const tiles=paneChange(this.state.tiles,'shift',{selected:this.state.tiles.findIndex(t=>t.id===this.selected),
      target:paneDirections.indexOf(dir),argument:step});
    if (tiles===-4) return this.blocked('No divider on that axis.');
    if (tiles===-5) return this.blocked('Divider limit reached.');
    this.change(tiles);
  }
  // Render a hierarchy of CSS grids. Real minimum sizes keep narrow panes
  // usable. The viewport scrolls locally when the tree exceeds its bounds.
  drawPanes(node,path='') {
    if (node.tile) {
      const t=node.tile,view=this.el('div','leaf');
      view.append(this.drawTile(this.catalog.get(t.id),t.size));
      return {view,width:124,height:114};
    }
    const x=node.split[0]==='x',ratio=Number(node.split.slice(1));
    const a=this.drawPanes(node.a,path+node.split+'a'), b=this.drawPanes(node.b,path+node.split+'b');
    // The command bar occupies its own track at the primary row split.
    // Keep it out of the stored tree and the keyboard traversal of tiles.
    const center=!x && !path;
    const view=this.el('div','division'),line=this.el('div','divider');
    view.dataset.axis=node.split[0];
    line.dataset.path=path;line.tabIndex=0;
    line.setAttribute('role','separator');
    line.setAttribute('aria-orientation',x?'vertical':'horizontal');
    line.setAttribute('aria-label',x?'Resize columns':'Resize rows');
    line.setAttribute('aria-valuemin','10');
    line.setAttribute('aria-valuemax','90');
    line.title='Drag or use the arrow keys. Double-click to balance.';
    const label=this.el('span','percent');label.setAttribute('aria-hidden','true');line.append(label);
    const draw=p=>{
      label.textContent=p+'%';
      line.setAttribute('aria-valuenow',String(p));
      line.setAttribute('aria-valuetext',p+'% '+(x?'left':'above'));
      const dimension=x?'width':'height';
      view.style[x?'gridTemplateColumns':'gridTemplateRows']=
        'minmax('+a[dimension]+'px,'+p+'fr) 12px '+(center?'auto ':'')+'minmax('+b[dimension]+'px,'+(100-p)+'fr)';
    };
    draw(ratio);
    line.ondblclick=()=>this.setRatio(path,50,true);
    line.onkeydown=e=>{
      const key=['','ArrowLeft','ArrowRight','ArrowUp','ArrowDown','Home','End','Enter'].indexOf(e.key);
      const p=paneEngine.divider_key(x?1:2,key,e.shiftKey,ratio);
      if (!p) return;
      if (p===ratio && key<=4) {e.preventDefault();return this.blocked('Divider limit reached.')}
      e.preventDefault();this.setRatio(path,p,true);
    };
    line.onpointerdown=e=>{
      if (e.button!==0 || !e.isPrimary) return;
      e.preventDefault();line.focus({preventScroll:true});line.setPointerCapture(e.pointerId);
      const rect=view.getBoundingClientRect(),span=(x?rect.width:rect.height)-12-(center?this.dock.offsetHeight:0);
      const initial=x?e.clientX:e.clientY;
      let next=ratio;
      line.onpointermove=move=>{
        const offset=(x?move.clientX:move.clientY)-initial;
        next=paneEngine.resize_ratio(ratio,offset,span);
        draw(next);
      };
      line.onlostpointercapture=()=>{
        line.onpointermove=null;line.onpointerup=null;draw(ratio);
      };
      line.onpointerup=()=>{
        if (next!==ratio) this.setRatio(path,next,true);
      };
    };
    view.append(a.view,line);
    if (center) view.append(this.dock);
    view.append(b.view);
    return {view,width:paneEngine.pane_minimum(x?1:2,1,a.width,b.width),
      height:paneEngine.pane_minimum(x?1:2,2,a.height,b.height)};
  }
  paintTheme() {
    const {theme}=this.state;
    const resolve=id=>paneEngine.words[paneEngine.pane_theme(paneEngine.words.indexOf(id),this.scheme.matches)];
    const active=resolve(theme),frame=this.$('.frame');
    if (frame.dataset.preference!==theme || frame.dataset.theme!==active) {
      frame.dataset.preference=theme;
      frame.dataset.theme=active;
      this.$('.themes span').textContent=themeLabels[theme];
      this.$('.themes').title='Change theme (T) · '+themeLabels[active];
      this.options.onTheme?.(active);
    }
    for (const option of this.root.querySelectorAll('.swatch[data-pick]')) {
      option.dataset.theme=resolve(option.dataset.pick);
    }
  }
  render() {
    const {tiles}=this.state;
    const active=this.root.activeElement;
    const restore = active?.matches('.tile,.divider');
    const inDock=this.dock.contains(active);
    const caret=active===this.input?[this.input.selectionStart,this.input.selectionEnd]:null;
    const $=this.$;
    this.paintTheme();
    $('.undo').disabled=!this.history.length;
    $('.grid-mode').setAttribute('aria-pressed',String(!this.tiled));
    $('.pane-mode').setAttribute('aria-pressed',String(this.tiled));
    $('.balance').hidden=!this.tiled;
    $('.balance').disabled=tiles.length<2||this.zoomed;
    $('.pad-resize').hidden=!this.tiled || this.zoomed || tiles.length<2;
    if ($('.pad-resize').hidden) $('.pad-resize').setAttribute('aria-pressed','false');
    this.padHint();
    $('.zoom').setAttribute('aria-pressed',String(this.zoomed));
    const zoomLabel=this.zoomed?'Restore layout':'Zoom tile';
    $('.zoom').setAttribute('aria-label',zoomLabel);
    $('.zoom').title=zoomLabel+' (Z)';
    $('.zoom').replaceChildren(this.icon(this.zoomed?'shrink':'expand'));
    $('.sizes').hidden=this.tiled || this.zoomed;
    $('.adjust').hidden=!tiles.length;
    $('.layout-bar').hidden=!tiles.length;
    $('.remove').disabled=tiles.length<=1;
    this.grid.classList.toggle('single',this.mobile);
    this.grid.classList.toggle('tiled',!this.mobile && this.tiled && !this.zoomed);
    this.grid.classList.toggle('zoomed',!this.mobile && this.zoomed);
    // One row, zoomed windows and old Grid layouts use a full-width bar.
    const centered=this.grouped ? this.centeredGroups : !this.zoomed && tiles[0]?.pane?.startsWith('y');
    if (this.mobile) {
      const status=$('.panel-status');
      if (this.dock.previousElementSibling!==status) status.after(this.dock);
    } else if (!centered && this.dock.previousElementSibling!==this.grid) this.grid.after(this.dock);
    if (!tiles.length) { this.grid.replaceChildren();this.selected=null;return }
    if (!tiles.some(t=>t.id===this.selected)) this.selected=tiles[0].id;
    if (this.mobile) {
      this.drawPanel();
    } else if (this.grouped) {
      this.drawGroups();
    } else if (this.zoomed) {
      this.grid.replaceChildren(this.drawTile(this.tile,'large'));
    } else if (this.tiled) {
      const {view,width,height}=this.drawPanes(paneTree(tiles));
      view.style.minWidth=width+'px';view.style.minHeight=centered?'calc('+height+'px + var(--dock-height))':height+'px';
      this.grid.replaceChildren(view);
    } else {
      this.grid.replaceChildren(...tiles.map(t=>this.drawTile(this.catalog.get(t.id),t.size)));
    }
    if (!this.mobile) this.select(this.selected);
    if (restore) this.focus();
    if (inDock && this.root.activeElement!==active) {
      active.focus({preventScroll:true});
      if (caret) this.input.setSelectionRange(...caret);
    }
    if (!this.chat.hidden) this.placeChat();
  }
  select(id) {
    const row=this.state.tiles.find(t=>t.id===id);
    if (!row) return;
    this.clearFeedback();
    if (this.mobile) {
      this.selected=id;
      this.drawPanel();
      return;
    }
    if (!this.grouped && this.zoomed && id!==this.selected) { this.selected=id;this.render();return }
    this.selected=id;
    for (const card of this.grid.querySelectorAll('.tile')) {
      const active=card.dataset.id===id;
      card.tabIndex=active?0:-1;
      card.setAttribute('aria-pressed',String(active));
    }
    this.$('.selection strong').textContent=this.tile.title;
    this.$('.kicker').textContent=this.tiled?'Selected pane':'Selected tile';
    for (const b of this.root.querySelectorAll('[data-size]')) b.setAttribute('aria-pressed',String(b.dataset.size===row.size));
  }
  focus() { this.activeCard?.focus({preventScroll:true}); }
  reveal() {
    if (this.root.activeElement!==this.input) {
      this.focus();
      this.activeCard?.scrollIntoView({block:'nearest',inline:'nearest'});
    }
  }
  move(from,to) {
    if (from===to) return;
    const rows=this.state.tiles;
    const selected=rows.findIndex(t=>t.id===from),target=rows.findIndex(t=>t.id===to);
    if (selected<0||target<0) return;
    const tiles=paneChange(rows,'move',{selected,target});
    this.change(tiles,this.state.theme,true,from);this.reveal();
  }
  step(dir,move=false) {
    if (!this.tile) return;
    if (this.mobile) {
      const rows=this.state.tiles;
      const current=rows.findIndex(t=>t.id===this.selected);
      const index=paneEngine.panel_index(rows.length,current,['left','up'].includes(dir)?-1:1);
      if (index<0 || index===current) return this.blocked('Add another panel first.');
      if (move) this.move(this.selected,rows[index].id);
      else this.select(rows[index].id);
      return true;
    }
    if (this.zoomed) return this.blocked('Exit zoom to select another tile.');
    const direction=paneDirections.indexOf(dir);
    const box=this.activeCard.getBoundingClientRect();
    let best=Infinity, target;
    for (const card of this.grid.querySelectorAll('.tile')) {
      const b=card.getBoundingClientRect();
      const score=paneEngine.navigation_score(direction,box.left,box.top,box.width,box.height,
        b.left,b.top,b.width,b.height);
      if (score<0) continue;
      if (score<best) { best=score;target=card.dataset.id; }
    }
    if (!target) return this.blocked('No tile in that direction.');
    if (move) this.move(this.selected,target);
    else {this.select(target);this.reveal()}
    return true;
  }
  resize(size) {
    if (!this.tile) return;
    if (this.tiled || this.zoomed) return this.blocked('Use a divider to resize panes. Tile sizes apply in Grid.');
    const current=this.state.tiles.find(t=>t.id===this.selected).size;
    const value=size || paneSizes[paneEngine.pane_size_next(paneSizes.indexOf(current))];
    if (current!==value) this.change(this.state.tiles.map(t=>t.id===this.selected?{...t,size:value}:t));
  }
  remove() {
    if (!this.tile) return;
    const name=this.tile.title;
    if (this.state.tiles.length<=1) return this.blocked('Keep at least one tile.');
    this.zoomed=false;
    this.change(keepTiles(this.state.tiles,t=>t.id!==this.selected));
    this.say('Removed '+name+'. Undo restores it.');
  }
  add(t) {
    if (!this.state.tiles.some(row=>row.id===t.id)) {
      if (this.state.tiles.length>=48) return this.blocked('You can pin up to 48 tiles.');
      if (this.tiled) {
        const box=this.activeCard.getBoundingClientRect();
        return this.split(box.width>=box.height?'x':'y',t);
      }
      this.zoomed=false;
      this.change([...this.state.tiles,{id:t.id,size:t.defaultSize||'small'}],this.state.theme,true,t.id);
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
    if (this.mobile) return t.open?this.leave(t.open):this.say(this.summary(t));
    const parts=[this.el('p','stat',t.value+' '+(t.unit||'')),this.el('p','',t.detail),this.rows(t.items)];
    if (t.open) parts.push(this.button(t.openLabel||'Open tile',()=>{
      this.modal.close();this.leave(t.open)
    },'primary'));
    this.show(this.tileLabel(t),...parts);
  }
  library(axis) {
    if (!this.state) return;
    if (this.mobile) return this.panelList(true);
    const search=this.el('input','search'), choices=this.el('div','choices');
    const pinned=new Set(this.state.tiles.map(t=>t.id));
    const available=[...this.catalog.values()].filter(t=>!axis || t.id!==this.selected);
    if (axis) available.sort((a,b)=>Number(pinned.has(a.id))-Number(pinned.has(b.id)));
    search.type='search';search.placeholder='Search products, rooms or metrics';
    search.setAttribute('aria-label','Find a tile');
    search.onkeydown=e=>{
      if (e.key==='Enter' && !e.isComposing) {
        e.preventDefault();choices.querySelector('button:not(:disabled)')?.click();
      }
    };
    search.oninput=()=>{
      choices.replaceChildren();
      for (const t of available) {
        if (![t.title,t.subtitle,t.kind,t.id].join(' ').toLowerCase().includes(search.value.trim().toLowerCase())) continue;
        const b=this.button('',()=>{this.modal.close();axis?this.split(axis,t):this.add(t)});
        b.disabled=!pinned.has(t.id) && pinned.size>=48;
        const caption=this.el('span','');
        caption.append(this.marked(this.el('strong','',t.title),t),this.el('small','',t.subtitle));
        b.append(this.icon(t.kind),caption,this.el('small','',pinned.has(t.id)?(axis?'Move here':'Select'):'+ Add'));
        choices.append(b);
      }
      if (!choices.children.length) choices.append(this.el('p','','No matching tiles.'));
    };
    const title=axis?(axis==='x'?'Split right':'Split down'):'Tile library';
    const hint=axis?[this.el('p','picker-note','Add a tile or move one '+(axis==='x'?'to the right of ':'below ')+this.tile.title+'.')]:[];
    search.oninput();this.show(title,...hint,search,choices);search.focus();
  }
  themePicker() {
    if (this.mobile) return this.say('Use theme paper, theme midnight, theme grove or theme system.');
    if (!this.state) return;
    const choices=this.el('div','choices');
    for (const [pick,label] of Object.entries(themeLabels)) {
      const b=this.button(label,()=>{this.modal.close();this.theme(pick)},'swatch');
      b.dataset.pick=pick;b.prepend(this.el('i'));
      b.setAttribute('aria-pressed',String(this.state.theme===pick));
      choices.append(b);
    }
    this.show('Choose a theme',choices,this.el('p','picker-note',
      'System uses Paper or Grove in light mode and Midnight in dark mode.'));
    this.paintTheme();
  }
  theme(name) {
    if (!this.state) return;
    const theme=name||paneEngine.words[paneEngine.next_theme(paneEngine.words.indexOf(this.state.theme))];
    if (!Object.hasOwn(themeLabels,theme)) return;
    if (theme!==this.state.theme) this.change(this.state.tiles,theme);
    this.say('Theme set to '+themeLabels[theme]+'.');
  }
  help() {
    const items=[
      ['H / V','Split right / down'],['Ctrl + Alt + arrow','Move divider 5%'],['Add Shift','Move divider 10%'],
      ['B','Balance panes'],['Z','Zoom or restore'],['Arrow keys','Select the nearest tile'],
      ['Shift + arrow','Move or swap tiles'],['Enter','Inspect a tile'],['R','Cycle grid size'],['A','Add or find a tile'],
      ['T','Switch theme'],['Ctrl / ⌘ + Z','Undo layout change'],['/','Focus chat'],
      ['Alt + V','Start or stop voice input'],['Esc','Leave chat or close a dialog'],['?','These shortcuts']
    ];
    if (this.tile?.models) items.push(['/model','Choose the default provider for this Vroom'],['/tools','Find tools for a model prompt']);
    if (this.tile?.compact) items.push(['/compact [focus]','Review older messages in this Vroom']);
    this.show('Keyboard shortcuts',this.rows(items.map(([name,value])=>({name,value}))),
      this.el('p','','Focus a tile to use shortcuts. Drag a divider or focus it and use the arrow keys. Press Enter to center it.'),
      this.el('p','','Type or dictate “split right”, “split down”, “resize left”, “balance”, “zoom”, “grid” or “undo”. Review voice input before sending. Chat stays in this view.'));
  }
  key(e) {
    if (this.modal.open || !this.state) return;
    if (this.mobile) return this.panelKey(e);
    const key=Math.max(0,paneEngine.keys.indexOf(e.key.toLowerCase()));
    const target=e.target===this.input ? 4 :
      e.target.matches('input,textarea,select,[contenteditable]') ? 3 :
      e.target.matches('.divider') ? 2 : e.target.classList.contains('tile') ? 1 : 0;
    const action=paneEngine.pane_key(key,target,e.ctrlKey,e.metaKey,e.shiftKey,e.altKey,e.repeat,
      e.isComposing,e.keyCode,e.defaultPrevented,!this.chat.hidden,this.zoomed);
    if (!action) return;
    if (action!==3) e.preventDefault();
    switch (action) {
      case 1: return;
      case 2: this.toggleChat(false);this.stopVoice();this.focus();return;
      case 3: this.stopVoice();this.focus();return;
      case 4: return this.voice();
      case 5: return this.undo();
      case 6: case 7: return this.step(paneDirections[key],action===7);
      case 8: case 9: return this.shiftDivider(paneDirections[key],action===8?5:10);
      case 10: return this.zoom();
      case 11: return this.inspect();
      case 12: return this.input.focus();
      case 13: return this.help();
      case 14: return this.library();
      case 15: return this.resize();
      case 16: return this.theme();
      case 17: return this.library('x');
      case 18: return this.library('y');
      case 19: return this.balance();
    }
  }
  placeChat() {
    if (this.mobile) {this.chat.removeAttribute('style');return}
    const anchor=this.$('.composer').getBoundingClientRect();
    const below=innerHeight-anchor.bottom,above=anchor.top;
    const width=Math.min(innerWidth-20,Math.max(420,anchor.width));
    const left=Math.max(10,Math.min(innerWidth-width-10,anchor.left+(anchor.width-width)/2));
    const top=above>below;
    Object.assign(this.chat.style,{left:left+'px',width:width+'px',
      maxHeight:Math.max(120,Math.max(above,below)-20)+'px',
      top:top?'auto':anchor.bottom+8+'px',bottom:top?innerHeight-above+8+'px':'auto'});
  }
  toggleChat(show) {
    if (!show) {
      this.options?.models?.cancel();
      if (this.mobile) this.stopVoice();
    }
    this.clearFeedback();
    this.chat.hidden=!show;
    this.$('.chat-toggle').setAttribute('aria-expanded',String(show));
    if (show) {
      this.placeChat();
      this.revealMessage();
    }
  }
  revealMessage() {
    const log=this.$('.log');
    const last=log.lastElementChild;
    this.revealedAt=null;
    if (this.chat.hidden) return;
    if (this.mobile && last) {
      // Input can arrive before the resize event. Measure the current
      // viewport first. Align the first line and let the browser clamp
      // short messages, including the padding below the last row.
      this.fitMobile();
      log.scrollTop+=last.getBoundingClientRect().top-log.getBoundingClientRect().top;
      this.revealedAt=log.scrollTop;
    } else log.scrollTop=log.scrollHeight;
  }
  say(text,who='reply') {
    const log=this.$('.log');
    log.append(this.el('div','message '+who,text));
    if (log.children.length>40) log.firstChild.remove();
    this.revealMessage();
  }
  summary(t) {
    return [t.title+' · '+t.value+' '+(t.unit||''),t.detail,...(t.items||[]).slice(0,4).map(i=>i.name+' · '+i.value)].join('\n');
  }
  command(text,raw=text) {
    if (this.mobile) this.stopVoice();
    const review=this.options?.models?.compact?.(raw);
    if (review) {
      this.options.models.cancel();
      if (review.error || !this.tile?.compact || this.saving) {
        this.toggleChat(true);
        this.input.value=raw;
        return this.say(review.error || (this.saving ? 'Wait for the layout to save.' :
          'Select an idle Vroom with context review access.'));
      }
      return this.leave(()=>this.tile.compact(review));
    }
    this.toggleChat(true);this.say(text,'user');
    // Numeric vocabulary shared with cmd/vroom_canvas/commands.v. Pass
    // only grammar tokens to V. Names stay in the authorized catalog.
    const words=paneEngine.words;
    const normalize=value=>value.normalize('NFC').toLowerCase().trim().replace(/\s+/g,' ');
    const normalized=normalize(text);
    const cmd=normalized.replace(/^\//,'').replace(/[.?!]+$/,'').trim();
    const parts=cmd?cmd.split(' '):[];
    // Preserve case and punctuation in the query for identifier matching.
    const toolWords=text.trim().replace(/^\//,'').split(/\s+/);
    if (this.options?.models && toolWords[0].toLowerCase()==='tools' &&
        (this.tile?.models || normalized.startsWith('/') || toolWords.length>1)) {
      return this.options.models.tools(this,toolWords);
    }
    if (this.options?.models && parts[0]==='model') {
      const query=toolWords[1]?.toLowerCase()==='find' ? toolWords.slice(2).join(' ') : null;
      return this.options.models.handle(this,parts,query);
    }
    this.options?.models?.cancel();
    if (this.mobile) {
      const token=parts.at(-1);
      const number=/^[1-9][0-9]?$/.test(token)?Number(token):0;
      const command=paneEngine.mobile_command(parts.length,Math.max(0,paneEngine.mobileWords.indexOf(parts[0])),
        normalized.startsWith('/'),number,this.state?.tiles.length||0);
      if (command===5) return this.leave(this.options.onMobileExit||this.options.onClose);
      if (command===3) return this.panelHelp();
      if (!this.state) return this.say('Dashboard unavailable. Type map to leave.');
      if (command<0) return this.showPanel(-command-1);
      if (command===8) return this.say('Panel unavailable. Type “panels” to see the numbers.');
      if (command===1 || command===2) return this.turnPanel(command===1?-1:1);
      if (command===4) return this.panelList();
      if (this.options.onRun && (command===6 || command===7)) {
        this.options.onRun(command-6);
        this.toggleChat(false);
        return;
      }
    }
    const code=word=>Math.max(0,words.indexOf(word?.replace(/’/g,"'")));
    const plan=globalThis.VroomPanes.pane_command(parts.length,code(parts[0]),code(parts[1]),
      code(parts[2]),code(parts.at(-1)),Number(!!this.zoomed),Number(!!this.tile));
    const action=words[plan&255],argument=words[(plan>>>8)&255];
    const needle=parts.slice((plan>>>16)&255,parts.length-(plan>>>24)).join(' ');
    switch (action) {
      case 'help': return this.mobile?this.panelHelp():this.help();
      case 'library': return this.library();
      case 'undo': return this.undo();
      case 'remove': return this.remove();
      case 'reset': return this.reset();
      case 'panes': case 'grid': return this.layout(action==='panes');
      case 'balance': return this.balance();
      case 'zoom': return this.mobile?this.say('Each mobile panel already fills the workspace.'):this.zoom();
      case 'theme': return argument?this.theme(argument):this.themePicker();
      case 'details': return this.mobile && cmd!=='open'?this.say(this.summary(this.tile)):this.inspect();
      case 'summary': return this.say(this.summary(this.tile));
      case 'resize': return this.shiftDivider(argument);
      case 'size':
        this.resize(argument);
        if (!this.tiled&&!this.zoomed) this.say(this.tile.title+' is '+argument+'.');
        return;
      case 'go': case 'move':
        if (this.step(argument,action==='move')) this.say(this.tile.title+' selected.');
        return;
      case 'split': {
        const axis=argument==='right'?'x':'y';
        const choices=needle?[...this.catalog.values()].filter(t=>t.id!==this.selected &&
          [t.id,t.title].some(s=>normalize(s)===needle)):[];
        return choices.length===1?this.split(axis,choices[0]):this.library(axis);
      }
      case 'show': case 'open': case 'add': {
        const matches=[...this.catalog.values()].filter(t=>
          [t.title,t.subtitle+' '+t.title,t.id].some(s=>normalize(s)===needle));
        if (matches.length>1) return this.say(this.mobile?'Include the product name before the panel name.':'Several tiles match. Choose one in the tile library.');
        if (!matches.length) break;
        const t=matches[0];
        if (action==='add') return this.add(t);
        if (this.state.tiles.some(r=>r.id===t.id)) {this.select(t.id);this.reveal()}
        this.say(this.summary(t));
        if (action==='open'&&this.selected===t.id) this.inspect();
        return;
      }
    }
    this.say(this.mobile?'Try “next”, “panels”, “summary” or “help”.':'Try “summary”, “add tile”, “move left” or “help”.');
  }
  stopVoice() {
    this.voicePrompt?.remove();
    this.voicePrompt=null;
    if (!this.recognition) return;
    const r=this.recognition;this.recognition=null;
    r.onend=r.onerror=r.onresult=null;
    try { r.abort() } catch {}
    this.$('.voice')?.classList.remove('listening');
  }
  voice() {
    if (this.voicePrompt) {this.stopVoice();this.input.focus();return}
    if (this.recognition) {this.stopVoice();this.say('Voice input stopped.');return}
    const Recognizer=window.SpeechRecognition||window.webkitSpeechRecognition;
    if (!Recognizer || !window.isSecureContext) {
      this.toggleChat(true);this.say('Voice input is unavailable in this browser. Use the chat box or your keyboard’s dictation.');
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
          this.say('Review the command, then press Enter.');
        };
        r.onerror=()=>{if(this.recognition===r){this.say('Could not hear a command. Check microphone permissions or type instead.');this.stopVoice()}};
        r.onend=()=>{if (this.recognition===r) this.stopVoice()};
        this.$('.voice').classList.add('listening');
        this.toggleChat(true);r.start();this.say('Listening… Select the microphone to cancel.');
      } catch { this.stopVoice();this.say('Unable to start voice input. You can still type commands.'); }
    };
    const notice='Your browser may send audio to its speech recognition provider. Avoid speaking sensitive information. Hashish does not store audio. Review the transcript before pressing Enter.';
    if (this.mobile) {
      this.toggleChat(true);
      this.say(notice);
      const prompt=this.voicePrompt=this.$('.log').lastElementChild;
      const disclosure=this.el('span','',notice);
      disclosure.id='voice-notice';
      prompt.tabIndex=-1;
      prompt.setAttribute('role','group');
      prompt.setAttribute('aria-label','Voice input');
      prompt.setAttribute('aria-describedby',disclosure.id);
      const actions=this.el('div','voice-consent');
      const listen=this.button('Listen once',()=>{
        if (this.voicePrompt!==prompt || !prompt.isConnected || this.chat.hidden || document.hidden) return;
        this.stopVoice();
        begin();
      },'primary');
      listen.setAttribute('aria-describedby',disclosure.id);
      actions.append(listen,this.button('Cancel',()=>{this.stopVoice();this.input.focus()}));
      prompt.replaceChildren(disclosure,actions);
      this.revealMessage();
      prompt.focus({preventScroll:true});
      return;
    }
    this.show('Use voice input?',this.el('p','',notice),this.button('Listen once',begin,'primary'));
  }
};
