'use strict';

// One renderer for the authenticated map and the synthetic pipeline demo.
// Pane paths encode a complete binary split tree. Reject malformed layouts
// before rendering or saving. Never interpret user data as CSS or selectors.
function paneTree(tiles) {
  if (!tiles.some(t=>Object.hasOwn(t,'pane'))) return null;
  const root={}, ids=new Set();
  const invalid=()=>{throw Error('Invalid pane layout')};
  for (const tile of tiles) {
    const path=tile.pane;
    if (ids.has(tile.id) || typeof path!=='string' || path.length>48 || path.length%4) invalid();
    ids.add(tile.id);
    let node=root;
    for (let i=0;i<path.length;i+=4) {
      const token=path.slice(i,i+4);
      if (!/^[xy](?:[1-8][05]|90)[ab]$/.test(token) || node.tile) invalid();
      if (node.split && node.split!==token.slice(0,3)) invalid();
      node.split=token.slice(0,3);
      node=node[token[3]]??={};
    }
    if (node.tile || node.split) invalid();
    node.tile=tile;
  }
  function check(node) {
    if (!node) invalid();
    if (!node.tile) { check(node.a);check(node.b) }
  }
  check(root);
  return root;
}

function paneTiles(node,path='') {
  if (!node) return [];
  if (node.tile) return [{...node.tile,pane:path}];
  return [...paneTiles(node.a,path+node.split+'a'),...paneTiles(node.b,path+node.split+'b')];
}

// Remove hidden or relocated leaves and promote the surviving sibling.
function keepTiles(tiles,allowed) {
  const tree=paneTree(tiles);
  function prune(node) {
    if (node.tile) return allowed(node.tile)?node:null;
    const a=prune(node.a),b=prune(node.b);
    return a&&b?{split:node.split,a,b}:a||b;
  }
  return tree?paneTiles(prune(tree)):tiles.filter(allowed);
}

function tilePanes(tiles) {
  if (tiles[0]?.pane!==undefined) return tiles;
  // The grid has four units per row. Preserve reading order and the two
  // product columns when first switching into panes.
  const rows=[];
  let width=0;
  for (const tile of tiles) {
    const units=tile.size==='small'?1:2;
    if (!width || width+units>4) {rows.push([]);width=0}
    rows.at(-1).push({tile});
    width+=units;
  }
  function divide(nodes,axis) {
    if (nodes.length<2) return nodes[0];
    const i=Math.ceil(nodes.length/2);
    return {split:axis+5*Math.round(20*i/nodes.length),
      a:divide(nodes.slice(0,i),axis),b:divide(nodes.slice(i),axis)};
  }
  if (rows.length===1 && tiles.length>1) {
    rows.push(rows[0].splice(Math.ceil(tiles.length/2)));
  }
  return paneTiles(divide(rows.map(row=>divide(row,'x')),'y'));
}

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
      this.say('Select a tile for a summary, or type “split right” to add a pane.');
      for (const prompt of ['What’s here?', 'Move right', 'Help']) {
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
  get tile() { return this.catalog.get(this.selected); }
  tileLabel(t) { return [t.title,t.subtitle].filter(Boolean).join(' · '); }
  drawTile(t,size) {
    const card = this.button('',()=>this.select(t.id),'tile '+size);
    card.dataset.id = t.id;card.dataset.kind = t.kind;card.draggable = true;
    card.setAttribute('aria-label',this.tileLabel(t) + ', ' + t.value + ' ' + (t.unit || ''));
    if (this.tiled) this.drawWindow(card,t);
    else this.drawGridCard(card,t,size);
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
  }
  // The title stays visible while the records scroll. All displayed values
  // come from this authorized snapshot and never enter layout preferences.
  drawWindow(card,t) {
    card.classList.add('pane-window');
    const title=this.el('span','window-head');
    const name=this.el('span','name',t.title);
    name.title=[t.subtitle,t.title].filter(Boolean).join(' · ');
    const count=this.el('span','number');
    count.append(this.el('strong',t.tone||'',t.value));
    if (t.unit) count.append(this.el('span','unit',t.unit));
    title.append(this.icon(t.kind==='rooms'?'room':t.kind),name,count,this.icon('grip'));
    const body=this.el('span','window-content');
    const rows=t.windowRows || t.items || [];
    const columns=t.windowColumns || ['Name','Value'];
    const meters=t.kind==='apis'||t.kind==='gateways';
    const max=meters?Math.max(1,...rows.map(r=>r.value)):0;
    if (columns.length===3) body.classList.add('three');
    if (t.windowNote) body.append(this.el('span','window-note',t.windowNote));
    const record=(item,header=false)=>{
      const line=this.el('span',header?'window-record window-labels':'window-record');
      const label=this.el('span','window-key',item.name);
      const value=this.el('span','window-value',item.value);
      line.append(label);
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
      body.append(record({name:columns[0],note:columns[1],value:columns.at(-1)},true));
      for (const row of rows) body.append(record(row));
    } else body.append(this.el('span','window-empty',t.detail||'No records in this view.'));
    card.append(title,body);
    card.setAttribute('aria-description',[t.detail,'Page Up and Page Down scroll records. Enter opens details.'].filter(Boolean).join(' '));
    card.onkeydown=e=>{
      if (e.ctrlKey || e.altKey || e.metaKey || e.shiftKey || e.isComposing) return;
      const page=Math.max(25,body.clientHeight-28);
      const move={PageUp:-page,PageDown:page,Home:-body.scrollHeight,End:body.scrollHeight};
      if (Object.hasOwn(move,e.key)) {
        e.preventDefault();
        body.scrollTop+=move[e.key];
      }
    };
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
  get tiled() { return this.state?.tiles[0]?.pane!==undefined; }
  get activeCard() { return this.grid.querySelector('.tile[aria-pressed=true]'); }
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
    const tiles=panes?tilePanes(this.state.tiles):this.state.tiles.map(({id,size})=>({id,size}));
    this.change(tiles);this.reveal();
  }
  split(axis,tile) {
    if (!this.tile || !tile || tile.id===this.selected) return;
    const existing=this.state.tiles.find(t=>t.id===tile.id);
    if (!existing && this.state.tiles.length>=48) return this.blocked('This dashboard has 48 tiles. Move an existing tile or remove one.');
    const tiles=keepTiles(tilePanes(this.state.tiles),t=>t.id!==tile.id);
    const target=tiles.find(t=>t.id===this.selected);
    if (target.pane.length>=48) return this.blocked('Maximum split depth reached. Select a larger pane.');
    const path=target.pane+axis+'50';
    const next=tiles.flatMap(t=>t===target?[
      {...target,pane:path+'a'},{id:tile.id,size:existing?.size||tile.defaultSize||'small',pane:path+'b'}
    ]:[t]);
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
    const tiles=this.state.tiles.map(t=>({...t,pane:t.pane.replace(/[0-9]{2}/g,'50')}));
    if (tiles.some((t,i)=>t.pane!==this.state.tiles[i].pane)) this.change(tiles);
    this.say('Panes balanced.');
  }
  setRatio(path,ratio,focus=false) {
    const p=Math.min(90,Math.max(10,Math.round(ratio/5)*5));
    const tiles=this.state.tiles.map(t=>!t.pane.startsWith(path)?t:
      {...t,pane:path+t.pane[path.length]+p+t.pane.slice(path.length+3)});
    if (tiles.some((t,i)=>t.pane!==this.state.tiles[i].pane)) this.change(tiles);
    else if (ratio<10 || ratio>90) this.blocked('Divider limit reached.');
    if (focus) this.grid.querySelector('[data-path="'+path+'"]')?.focus({preventScroll:true});
  }
  shiftDivider(dir,step=5) {
    if (!this.tiled || this.zoomed) return this.blocked('Show all panes to resize a divider.');
    const path=this.state.tiles.find(t=>t.id===this.selected).pane;
    const axis=['left','right'].includes(dir)?'x':'y';
    const index=path.lastIndexOf(axis);
    if (index<0) return this.blocked('No divider on that axis.');
    this.setRatio(path.slice(0,index),Number(path.slice(index+1,index+3))+
      (['left','up'].includes(dir)?-step:step));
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
      const keys=x?['ArrowLeft','ArrowRight']:['ArrowUp','ArrowDown'];
      let p;
      if (keys.includes(e.key)) p=ratio+(e.key===keys[0]?-1:1)*(e.shiftKey?10:5);
      else if (e.key==='Home') p=10;
      else if (e.key==='End') p=90;
      else if (e.key==='Enter') p=50;
      else return;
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
        next=Math.min(90,Math.max(10,Math.round((ratio+100*offset/span)/5)*5));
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
    return {view,width:x?a.width+b.width+12:Math.max(a.width,b.width),
      height:x?Math.max(a.height,b.height):a.height+b.height+12};
  }
  render() {
    const {theme,tiles}=this.state;
    const active=this.root.activeElement;
    const restore = active?.matches('.tile,.divider');
    const inDock=this.dock.contains(active);
    const caret=active===this.input?[this.input.selectionStart,this.input.selectionEnd]:null;
    const $=this.$;
    $('.frame').dataset.theme=theme;
    this.options.onTheme?.(theme);
    $('.themes span').textContent=theme[0].toUpperCase()+theme.slice(1);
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
    this.grid.classList.toggle('tiled',this.tiled && !this.zoomed);
    this.grid.classList.toggle('zoomed',this.zoomed);
    // One row, zoomed windows and old Grid layouts use a full-width bar.
    const centered=!this.zoomed && tiles[0]?.pane?.startsWith('y');
    if (!centered && this.dock.previousElementSibling!==this.grid) this.grid.after(this.dock);
    if (!tiles.length) { this.grid.replaceChildren();this.selected=null;return }
    if (!tiles.some(t=>t.id===this.selected)) this.selected=tiles[0].id;
    if (this.zoomed) {
      this.grid.replaceChildren(this.drawTile(this.tile,'large'));
    } else if (this.tiled) {
      const {view,width,height}=this.drawPanes(paneTree(tiles));
      view.style.minWidth=width+'px';view.style.minHeight=centered?'calc('+height+'px + var(--dock-height))':height+'px';
      this.grid.replaceChildren(view);
    } else {
      this.grid.replaceChildren(...tiles.map(t=>this.drawTile(this.catalog.get(t.id),t.size)));
    }
    this.select(this.selected);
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
    if (this.zoomed && id!==this.selected) { this.selected=id;this.render();return }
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
    const tiles=this.state.tiles.slice();
    const i=tiles.findIndex(t=>t.id===from),j=tiles.findIndex(t=>t.id===to);
    if (i<0||j<0) return;
    if (this.tiled) {
      const a=tiles[i],b=tiles[j];
      tiles[i]={...b,pane:a.pane};tiles[j]={...a,pane:b.pane};
    } else tiles.splice(j,0,tiles.splice(i,1)[0]);
    this.change(tiles,this.state.theme,true,from);this.reveal();
  }
  step(dir,move=false) {
    if (!this.tile) return;
    if (this.zoomed) return this.blocked('Exit zoom to select another tile.');
    const horizontal=dir==='left'||dir==='right';
    const sign=dir==='up'||dir==='left'?-1:1;
    const box=this.activeCard.getBoundingClientRect();
    let best=Infinity, target;
    for (const card of this.grid.querySelectorAll('.tile')) {
      const b=card.getBoundingClientRect();
      const primary=horizontal?(sign>0?b.left-box.right:box.left-b.right):(sign>0?b.top-box.bottom:box.top-b.bottom);
      if (primary < -1) continue;
      const gap=horizontal?Math.max(0,b.top-box.bottom,box.top-b.bottom):Math.max(0,b.left-box.right,box.left-b.right);
      const offset=horizontal?Math.abs(b.top+b.height/2-box.top-box.height/2):Math.abs(b.left+b.width/2-box.left-box.width/2);
      const score=gap*8+primary+offset/4;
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
    const value=size || ({small:'wide',wide:'large',large:'small'})[current];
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
    const parts=[this.el('p','stat',t.value+' '+(t.unit||'')),this.el('p','',t.detail),this.rows(t.items)];
    if (t.open) parts.push(this.button(t.openLabel||'Open tile',()=>{
      this.modal.close();this.leave(t.open)
    },'primary'));
    this.show(this.tileLabel(t),...parts);
  }
  library(axis) {
    if (!this.state) return;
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
        caption.append(this.el('strong','',t.title),this.el('small','',t.subtitle));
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
      ['H / V','Split right / down'],['Ctrl + Alt + arrow','Move divider 5%'],['Add Shift','Move divider 10%'],
      ['B','Balance panes'],['Z','Zoom or restore'],['Arrow keys','Select the nearest tile'],
      ['Shift + arrow','Move or swap tiles'],['Enter','Inspect a tile'],['R','Cycle grid size'],['A','Add or find a tile'],
      ['T','Switch theme'],['Ctrl / ⌘ + Z','Undo layout change'],['/','Focus chat'],
      ['Alt + V','Start or stop voice input'],['Esc','Leave chat or close a dialog'],['?','These shortcuts']
    ];
    this.show('Keyboard shortcuts',this.rows(items.map(([name,value])=>({name,value}))),
      this.el('p','','Focus a tile to use shortcuts. Drag a divider or focus it and use the arrow keys. Press Enter to center it.'),
      this.el('p','','Type or dictate “split right”, “split down”, “resize left”, “balance”, “zoom”, “grid” or “undo”. Review voice input before sending. Chat stays in this view.'));
  }
  key(e) {
    if (this.modal.open || e.isComposing || !this.state || e.defaultPrevented) return;
    const key=e.key.toLowerCase();
    if (key==='escape' && !this.chat.hidden) {
      e.preventDefault();this.toggleChat(false);this.stopVoice();this.focus();return;
    }
    if (e.target.matches('input,textarea,select,[contenteditable]')) {
      if (key==='escape' && e.target===this.input) {this.stopVoice();this.focus()}
      return;
    }
    if (e.target.matches('.divider') && !e.ctrlKey && !e.metaKey) return;
    if (e.altKey && !e.ctrlKey && !e.metaKey && key==='v') {e.preventDefault();if (!e.repeat) this.voice();return}
    const inTile=e.target.classList.contains('tile');
    if (e.ctrlKey||e.metaKey||e.altKey) {
      if (inTile && e.ctrlKey && e.altKey && /^arrow(left|right|up|down)$/.test(key)) {
        e.preventDefault();this.shiftDivider(key.slice(5),e.shiftKey?10:5);return;
      }
      if ((e.ctrlKey||e.metaKey) && key==='z' && !e.shiftKey) {e.preventDefault();this.undo()}
      return;
    }
    if (/^arrow(left|right|up|down)$/.test(key)) {
      e.preventDefault();this.step(key.slice(5),e.shiftKey);return;
    }
    if (key==='escape' && this.zoomed) { e.preventDefault();this.zoom();return }
    if (key==='enter' && inTile) { e.preventDefault();this.inspect();return }
    const actions={'/':()=>this.input.focus(),'?':()=>this.help(),a:()=>this.library(),r:()=>this.resize(),t:()=>this.theme()};
    if (inTile) Object.assign(actions,{h:()=>this.library('x'),v:()=>this.library('y'),z:()=>this.zoom(),b:()=>this.balance()});
    if (Object.hasOwn(actions,key)) { e.preventDefault();if (!e.repeat) actions[key]() }
  }
  placeChat() {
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
    this.clearFeedback();
    this.chat.hidden=!show;
    this.$('.chat-toggle').setAttribute('aria-expanded',String(show));
    if (show) {
      this.placeChat();
      this.$('.log').scrollTop=this.$('.log').scrollHeight;
    }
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
    this.toggleChat(true);this.say(text,'user');
    const cmd=text.toLowerCase().trim().replace(/^\//,'').replace(/[.?!]+$/,'').replace(/\s+/g,' ');
    if (cmd==='help'||cmd==='shortcuts') return this.help();
    if (['add','add tile','library'].includes(cmd)) return this.library();
    if (cmd==='undo') return this.undo();
    if (cmd==='remove'||cmd==='remove tile') return this.remove();
    if (cmd==='reset layout') return this.reset();
    if (cmd==='panes' || cmd==='grid') return this.layout(cmd==='panes');
    if (cmd==='balance' || cmd==='balance panes') return this.balance();
    if (cmd==='zoom' || cmd==='zoom tile' || (this.zoomed && cmd==='zoom out') || (!this.zoomed && cmd==='zoom in')) return this.zoom();
    if (cmd==='theme') return this.themePicker();
    if (cmd==='details'||cmd==='open') return this.inspect();
    if (['summary','what’s here',"what's here",'what is here','status','explain'].includes(cmd) && this.tile) {
      return this.say(this.summary(this.tile));
    }
    let m;
    if ((m=cmd.match(/^resize (left|right|up|down)$/))) return this.shiftDivider(m[1]);
    if ((m=cmd.match(/^split (right|down)(?: (?:with )?(.+))?$/))) {
      const axis=m[1]==='right'?'x':'y';
      const choices=[...this.catalog.values()].filter(t=>t.id!==this.selected &&
        [t.id,t.title].some(s=>s.toLowerCase()===m[2]));
      return choices.length===1?this.split(axis,choices[0]):this.library(axis);
    }
    if ((m=cmd.match(/^(?:switch to |theme |set theme )(paper|grove|midnight)(?: theme)?$/))) return this.theme(m[1]);
    if ((m=cmd.match(/^(?:(?:size|resize|make)(?: tile)? )?(small|wide|large)$/)) && this.tile) {
      this.resize(m[1]); if (!this.tiled&&!this.zoomed) this.say(this.tile.title+' is '+m[1]+'.');
      return;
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
    this.show('Use voice input?',this.el('p','','Your browser may send audio to its speech recognition provider. Avoid speaking sensitive information. Hashish does not store audio. Review the transcript before pressing Enter.'),
      this.button('Listen once',begin,'primary'));
  }
};
