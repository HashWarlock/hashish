'use strict';

// Positions and links are shared. Selection, tools and the camera belong to this tab.
const cardWidth = 284, cardHeight = 176;
const paths = {
  select: 'M4 3l16 8-7 2-3 8z',
  pan: 'M7 12V5a1.5 1.5 0 0 1 3 0v6-8a1.5 1.5 0 0 1 3 0v8-7a1.5 1.5 0 0 1 3 0v7-5a1.5 1.5 0 0 1 3 0v9a7 7 0 0 1-7 7c-3 0-4.5-1.5-6-4l-3-6c-1-2 1-3 2.5-1L7 13',
  connect: 'M7 17 17 7M8 19a3 3 0 1 1-6 0 3 3 0 1 1 6 0M22 5a3 3 0 1 1-6 0 3 3 0 1 1 6 0',
  comment: 'M21 14a4 4 0 0 1-4 4H9l-6 4V7a4 4 0 0 1 4-4h10a4 4 0 0 1 4 4zM8 9h8m-8 4h5',
  cases: 'M3 7a2 2 0 0 1 2-2h4l3 3h7a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z',
  products: 'M3 3h7v7H3zm11 0h7v7h-7zM3 14h7v7H3zm11 0h7v7h-7z',
  fit: 'M3 9V4h5m8 0h5v5m0 6v5h-5m-8 0H3v-5M8 9h8v6H8z',
  link: 'M9 15l6-6m-4-2 2-2a4.3 4.3 0 0 1 6 6l-2 2m-4 4-2 2a4.3 4.3 0 0 1-6-6l2-2',
  trash: 'M4 6h16M9 6V3h6v3M6 6l1 15h10l1-15M10 10v7m4-7v7',
  check: 'M4 12l5 5L20 6',
  dispatch: 'M3 6h11v11H9M5 17H3V6m11 3h4l3 5v3h-2m-4 0h-1M9 17a2 2 0 1 1-4 0 2 2 0 1 1 4 0m10 0a2 2 0 1 1-4 0 2 2 0 1 1 4 0',
  returns: 'M3 10h11a6 6 0 0 1 0 12h-4M9 4l-6 6 6 6',
  billing: 'M5 5h14q2 0 2 2v10q0 2-2 2H5q-2 0-2-2V7q0-2 2-2M3 10h18M7 15h4',
};

function toolButton(path, title, click, cls) {
  const item = button(icon(path), click, cls);
  item.title = title;
  item.setAttribute('aria-label', title);
  return item;
}
function productIcon(p) {
  const symbol = ['dispatch','returns','billing'].includes(p.id) ? paths[p.id] : box;
  return node('span','product-icon',icon(symbol));
}
function position(el,x,y) {
  el.style.transform = 'translate(' + x + 'px,' + y + 'px)';
}
function initialPosition(i,count) {
  const {map_initial} = globalThis.VroomPanes;
  return {x:map_initial(i,count,1),y:map_initial(i,count,2)};
}

class Freeform {
  constructor(open,close,write) {
    this.open = open;
    this.close = close;
    this.write = write;
    this.camera = {x:0,y:0,scale:1};
    this.tool = 'select';
    this.cards = new Map();
    this.element = node('div','studio');
    this.links = document.createElementNS('http://www.w3.org/2000/svg','svg');
    this.links.setAttribute('class','connections');
    this.links.setAttribute('aria-hidden','true');
    this.markers = node('div','markers');
    this.scene = node('div','scene',this.links,this.markers);
    this.viewport = node('div','viewport',this.scene);
    this.tools = node('div','tools float');
    this.tools.setAttribute('role','group');
    this.tools.setAttribute('aria-label','Canvas tools');
    for (const [name,key] of [['select','V'],['pan','H'],['connect','L'],['comment','C']]) {
      const text = name[0].toUpperCase() + name.slice(1);
      const tool = toolButton(paths[name],text,() => this.selectTool(name));
      tool.title = text + ' (' + key + ')';
      tool.setAttribute('aria-keyshortcuts', key);
      tool.dataset.tool = name;
      tool.append(node('span','',text));
      this.tools.append(tool);
    }
    this.tray = node('div','tray float');
    this.trayButton = button(icon(paths.products),() => this.showTray(this.tray.hidden),'tray-toggle float');
    this.trayButton.append('Products',icon('M6 9l6 6 6-6'));
    this.showTray(false);
    this.saveState = node('span','save-state');
    this.saveState.setAttribute('role','status');
    this.percent = button('100%',() => this.zoom(1));
    this.percent.title = 'Actual size';
    const zoom = node('div','zoom float',
      toolButton('M5 12h14','Zoom out',() => this.zoom(this.camera.scale / 1.25)),
      this.percent,
      toolButton('M5 12h14M12 5v14','Zoom in',() => this.zoom(this.camera.scale * 1.25)),
      toolButton(paths.fit,'Fit all products (F)',() => this.fit()));
    this.hint = node('div','canvas-hint');
    this.hint.setAttribute('role','status');
    const help = button('?',() => this.help(),'help float');
    help.title = 'Canvas controls';
    help.setAttribute('aria-label',help.title);
    this.element.append(this.viewport,this.tools,this.trayButton,this.tray,this.saveState,zoom,this.hint,help);
    this.element.addEventListener('pointerdown', e => this.down(e));
    this.element.addEventListener('pointermove', e => this.move(e));
    this.element.addEventListener('pointerup', e => this.release(e));
    this.element.addEventListener('pointercancel', () => this.cancel());
    this.element.addEventListener('lostpointercapture', e => {
      if (this.gesture?.pointer === e.pointerId) this.cancel();
    });
    this.element.addEventListener('click', e => {
      if (this.dragged && e.detail) e.stopPropagation();
    },true);
    this.viewport.addEventListener('wheel',e => {
      e.preventDefault();
      if (this.gesture || !e.deltaY) return;
      const point = this.local(e);
      this.zoom(this.camera.scale * Math.exp(-Math.sign(e.deltaY) * .1),point.x,point.y);
    },{passive:false});
    this.viewport.addEventListener('touchstart',e => {
      if (e.touches.length !== 2) return;
      this.dragged = true;
      this.cancel();
      this.close();
      const [a,b] = e.touches;
      this.pinch = {distance:Math.hypot(a.clientX-b.clientX,a.clientY-b.clientY),scale:this.camera.scale};
    });
    this.viewport.addEventListener('touchmove',e => {
      if (this.pinch?.distance && e.touches.length === 2) {
        const [a,b] = e.touches;
        const point = this.local({clientX:(a.clientX+b.clientX)/2,clientY:(a.clientY+b.clientY)/2});
        const length = Math.hypot(a.clientX-b.clientX,a.clientY-b.clientY);
        this.zoom(this.pinch.scale*length/this.pinch.distance,point.x,point.y);
      }
    });
    this.viewport.addEventListener('touchend',() => { this.pinch = null });
    this.viewport.addEventListener('touchcancel',() => { this.pinch = null });
    this.key = e => this.keyboard(e);
    document.addEventListener('keydown',this.key);
    this.observer = new ResizeObserver(() => {
      if (!this.element.clientWidth) return;
      if (this.autoFit && !this.gesture) this.fit();
      else this.transform();
    });
    this.observer.observe(this.element);
    this.autoFit = true;
  }

  destroy() {
    this.observer.disconnect();
    document.removeEventListener('keydown',this.key);
  }

  update(snapshot,selectedId) {
    this.products = snapshot.products;
    const layout = snapshot.layout || {positions:[],connections:[],editable:false};
    this.editable = layout.editable;
    this.edges = layout.connections;
    this.removed = layout.removed || [];
    this.revisions = new Map(layout.positions.map(p => [p.id,p.revision]));
    this.points = new Map(layout.positions.map(({id,x,y}) => [id,{x,y}]));
    this.tools.querySelector('[data-tool="connect"]').disabled = !this.editable || this.products.length < 2;
    this.status(this.editable ? 'Saved' : 'View only');
    const focus = document.activeElement.closest('.product-node')?.dataset.product;
    for (const card of this.cards.values()) card.remove();
    this.cards.clear();
    this.trayButton.childNodes[1].textContent = roomText('products','Products');
    this.tray.replaceChildren(node('div','eyebrow',roomText('catalog','Product catalog')));
    // Match the server's order-independent board scope for still-unplaced products.
    const ids = this.products.map(p => p.id).sort();
    for (const p of this.products) {
      const i = ids.indexOf(p.id);
      if (!this.points.has(p.id)) this.points.set(p.id,initialPosition(i,this.products.length));
      const rows = snapshot.index.items.filter(row => row.product === p.id);
      const card = this.productCard(p,i,rows.length);
      this.cards.set(p.id,card);
      this.scene.append(card);
      const item = button(productIcon(p),() => {
        this.showTray(false);
        this.reveal(p.id);
      },'tray-product color-' + i % 5);
      item.dataset.item = p.id;
      item.append(node('strong','',p.name),icon('M9 6h.01M15 6h.01M9 12h.01M15 12h.01M9 18h.01M15 18h.01'));
      this.tray.append(item);
    }
    this.tray.append(muted(this.editable ? 'Drag to place a product or click to find it.' : 'Click to find a product.'));
    this.source = this.edge = null;
    if (!this.editable && this.tool === 'connect') this.tool = 'select';
    this.highlight(selectedId);
    this.syncTools();
    this.draw();
    if (this.autoFit) this.fit();
    if (focus) this.focusProduct(focus);
  }

  productCard(p,i,count) {
    const body = button(node('span','node-title',productIcon(p),
      node('span','',node('strong','',p.name),node('small','',p.owner || 'Unassigned'))),
      event => this.activate(p.id,'details',event.detail === 0),'node-main');
    const details = node('span','node-details',webText('pi.chrome.details','Details'),icon('m9 5 7 7-7 7'));
    body.firstChild.append(details);
    body.setAttribute('aria-label',p.name + ' · View product');
    body.append(node('span','description',p.description));
    const bar = node('div','node-bar');
    if (p.permissions.includes('case.get')) {
      const cases = button(icon(paths.cases),() => this.activate(p.id,'cases'),'node-cases');
      cases.append(count + (count === 1 ? ' case' : ' cases'));
      bar.append(cases);
    }
    const shortcut = (name,action,label,content) => {
      const anchor = document.createComment(name);
      bar.append(anchor);
      globalThis.VroomFacets?.mount(name,p,anchor,active => {
        const control = button(content,() => {
          if (control.isConnected && active()) this.activate(p.id,action);
        },'node-' + action);
        control.dataset.appTile = action;
        control.title = p.name + ' · ' + label;
        if (action === 'rooms') control.setAttribute('aria-label',control.title);
        return visible => visible ? anchor.before(control) : control.remove();
      });
    };
    shortcut('vroom.components','coding',roomText('components','Components'),webText('pi.home.coding','Coding'));
    shortcut('vroom.rooms','rooms','Vrooms',icon('M3 4h18v13H9l-6 4zM7 9h10m-10 4h6'));
    const total = p.comments.filter(c => c.target === 'product:' + p.id).length;
    const comments = button(icon(paths.comment),() => this.activate(p.id,'thread'),'node-comments');
    comments.setAttribute('aria-label',p.name + ' comments · ' + total);
    comments.append(total ? String(total) : '+',node('span','',total === 0 ? 'Comment' : total === 1 ? 'comment' : 'comments'));
    bar.append(comments);
    const card = node('div','product-node color-' + i % 5,body,bar);
    card.dataset.product = p.id;
    if (this.editable && this.products.length > 1) {
      for (const side of ['right','left','top','bottom']) {
        const port = button('',() => this.connect(p.id),'port ' + side);
        port.title = 'Connect ' + p.name;
        port.setAttribute('aria-label',port.title + ' · ' + side);
        if (side !== 'right') port.tabIndex = -1;
        port.dataset.side = side;
        card.append(port);
      }
    }
    return card;
  }

  focusProduct(id) {
    this.cards.get(id)?.querySelector('.node-main').focus({preventScroll:true});
  }

  highlight(id) {
    this.active = id;
    for (const [key,el] of this.cards) el.classList.toggle('is-active',id === key);
  }

  status(text) {
    this.saveState.replaceChildren(...(text === 'Saved' ? [icon(paths.check),text] : [text]));
  }

  showTray(open) {
    this.tray.hidden = !open;
    this.trayButton.setAttribute('aria-expanded',String(open));
  }

  activate(id,kind,keyboard=false) {
    if (this.tool === 'connect' || this.source) return this.connect(id);
    if (this.tool === 'comment') kind = 'thread';
    this.selectTool('select');
    this.open(id,kind,keyboard);
  }

  selectTool(tool) {
    this.cancel();
    this.close();
    this.tool = tool;
    this.syncTools();
  }

  syncTools() {
    this.element.dataset.tool = this.tool;
    for (const button of this.tools.children) {
      button.setAttribute('aria-pressed',String(button.dataset.tool === this.tool));
    }
    for (const [id,el] of this.cards) el.classList.toggle('origin',id === this.source);
    this.element.classList.toggle('linking',Boolean(this.source));
    const hints = {
      select:this.editable ? 'Drag products to move them · Drag a dot to connect' : 'Select a product to explore it',
      pan:'Drag anywhere to pan', connect:'Choose the first product',
      comment:'Choose a product to comment on',
    };
    this.hint.textContent = this.source ? 'Choose another product · Esc to cancel' : hints[this.tool];
    if (this.edge) {
      const {from,to} = this.edge;
      this.hint.textContent = productFor(from).name + ' ↔ ' + productFor(to).name;
      if (this.editable) {
        const remove = toolButton(paths.trash,'Remove connection',() => this.disconnect(),'edge-remove');
        remove.append('Remove connection');
        this.hint.append(remove);
      }
    }
  }

  connect(id) {
    if (!this.editable || this.products.length < 2) return;
    this.close();
    this.edge = null;
    const from = this.source;
    if (!from) {
      this.source = id;
      this.syncTools();
      return;
    }
    this.selectTool('select');
    if (id === from) return;
    const existing = this.edges.find(e => e.from === from && e.to === id || e.to === from && e.from === id);
    if (existing) this.chooseEdge(existing);
    else {
      const prior = this.removed.find(e => e.from === from && e.to === id || e.from === id && e.to === from);
      this.write({action:'connect',from,to:id,revision:prior ? prior.revision : 0});
    }
  }

  chooseEdge(edge) {
    this.selectTool('select');
    this.edge = edge;
    this.syncTools();
    this.draw();
  }

  disconnect() {
    if (!this.edge || !this.editable) return;
    const {from,to,revision} = this.edge;
    this.cancel();
    this.write({action:'disconnect',from,to,revision});
  }

  // Keep the same scene point beneath the pointer throughout zoom and pan.
  local(e) {
    const rect = this.viewport.getBoundingClientRect();
    return {x:e.clientX - rect.left, y:e.clientY - rect.top};
  }
  world({x,y}) {
    const {map_world} = globalThis.VroomPanes;
    const c = this.camera;
    return {x:map_world(x,c.x,c.scale),y:map_world(y,c.y,c.scale)};
  }
  zoom(amount,x = this.element.clientWidth/2,y = this.element.clientHeight/2) {
    const {map_scale,map_origin} = globalThis.VroomPanes;
    const point = this.world({x,y}), scale = map_scale(amount);
    this.autoFit = false;
    this.camera = {x:map_origin(x,point.x,scale),y:map_origin(y,point.y,scale),scale};
    this.transform();
  }
  center(x,y,scale) {
    const {map_origin} = globalThis.VroomPanes;
    this.camera = {x:map_origin(this.element.clientWidth/2,x,scale),y:map_origin(this.element.clientHeight/2,y,scale),scale};
    this.transform();
  }
  reveal(id) {
    this.selectTool('select');
    this.autoFit = false;
    const point = this.points.get(id);
    this.center(point.x+cardWidth/2,point.y+cardHeight/2,1);
    this.highlight(id);
    this.focusProduct(id);
  }
  fit() {
    this.autoFit = true;
    const all = [...this.points.values()];
    const xs = all.map(p => p.x), ys = all.map(p => p.y);
    const left = Math.min(...xs), right = Math.max(...xs)+cardWidth;
    const top = Math.min(...ys), bottom = Math.max(...ys)+cardHeight;
    const w = this.element.clientWidth, h = this.element.clientHeight;
    const scale = globalThis.VroomPanes.map_fit(w,h,right-left,bottom-top);
    this.center((left+right)/2,(top+bottom)/2,scale);
  }
  transform() {
    const {x,y,scale} = this.camera;
    this.scene.style.transform = 'translate(' + x + 'px,' + y + 'px) scale(' + scale + ')';
    this.viewport.style.backgroundPosition = x + 'px ' + y + 'px';
    const spacing = Math.max(12,20*scale) + 'px';
    this.viewport.style.backgroundSize = spacing + ' ' + spacing;
    this.element.classList.toggle('compact',scale < .69);
    this.percent.textContent = Math.round(scale*100) + '%';
    this.placePanel();
  }

  placePanel() {
    const el = $('aside'), card = this.cards.get(this.active);
    if (el.hidden || !card || !this.element.isConnected) return;
    const rect = card.getBoundingClientRect(), view = this.viewport.getBoundingClientRect();
    const {map_panel} = globalThis.VroomPanes;
    el.style.left = map_panel(1,rect.left-view.left,rect.right-view.left,view.width,el.offsetWidth) + 'px';
    el.style.top = map_panel(2,rect.top-view.top,rect.bottom-view.top,view.height,el.offsetHeight) + 'px';
  }

  // Choose the facing sides of the cards, including when they cross or stack.
  draw() {
    this.links.replaceChildren();
    this.markers.replaceChildren();
    for (const [id,card] of this.cards) {
      const {x,y} = this.points.get(id);
      position(card,x,y);
      card.querySelectorAll('.attached').forEach(port => port.classList.remove('attached'));
    }
    for (const edge of this.edges) this.drawEdge(edge);
    if (this.preview) this.drawEdge(this.preview);
  }

  drawEdge(edge) {
    const {from,to,pointer,side} = edge;
    const a = this.points.get(from), b = this.points.get(to);
    const w = cardWidth/2, h = cardHeight/2;
    const dx = (pointer ? pointer.x-w : b.x) - a.x, dy = (pointer ? pointer.y-h : b.y) - a.y;
    const {map_side,map_reach} = globalThis.VroomPanes;
    const start = side || ['','left','right','top','bottom'][map_side(dx,dy)];
    const reach = map_reach(dx,dy,cardWidth,cardHeight);
    const ends = {right:[1,0],left:[-1,0],top:[0,-1],bottom:[0,1]};
    const [u,v] = ends[start];
    const x = a.x+w+u*w, y = a.y+h+v*h;
    const X = pointer ? pointer.x : b.x+w-u*w, Y = pointer ? pointer.y : b.y+h-v*h;
    const path = document.createElementNS(this.links.namespaceURI,'path');
    path.setAttribute('d',['M',x,y,'C',x+u*reach,y+v*reach,X-u*reach,Y-v*reach,X,Y].join(' '));
    path.setAttribute('class', pointer ? 'preview' : edge === this.edge ? 'chosen' : 'edge');
    this.links.append(path);
    if (pointer) return;
    const opposite = {right:'left',left:'right',top:'bottom',bottom:'top'};
    this.cards.get(from).querySelector('.port.' + start)?.classList.add('attached');
    this.cards.get(to).querySelector('.port.' + opposite[start])?.classList.add('attached');
    const hit = path.cloneNode();
    hit.setAttribute('class','edge-hit');
    hit.onclick = () => this.chooseEdge(edge);
    this.links.append(hit);
    const mark = toolButton(paths.link,'Connection between ' + productFor(from).name + ' and ' +
      productFor(to).name,() => this.chooseEdge(edge),'edge-mark');
    mark.setAttribute('aria-pressed',String(edge === this.edge));
    position(mark,(x+X)/2,(y+Y)/2);
    this.markers.append(mark);
  }

  down(e) {
    if (e.button !== 0 || !e.isPrimary || this.gesture || this.pinch) return;
    this.dragged = false;
    const trayItem = e.target.closest('[data-item]');
    const port = e.target.closest('.port');
    const body = e.target.closest('.node-main');
    const card = e.target.closest('.product-node');
    if (!this.tray.contains(e.target) && !this.trayButton.contains(e.target)) this.showTray(false);
    const id = trayItem?.dataset.item || card?.dataset.product;
    const tool = ['','select','pan','connect','comment'].indexOf(this.tool);
    const action = globalThis.VroomPanes.map_gesture(tool,this.editable,!!this.source,!!trayItem,
      this.viewport.contains(e.target),!!card,!!port,!!body,!!e.target.closest('button,.edge-hit'));
    const kind = ['','drop','pan','link','move','inspect'][action];
    if (!kind) return;
    const capture = trayItem || port || body || this.viewport;
    capture.setPointerCapture(e.pointerId);
    this.gesture = {kind,id,side:port?.dataset.side,pointer:e.pointerId,
      start:this.local(e),original:this.points.get(id),camera:{...this.camera}};
  }

  move(e) {
    const g = this.gesture;
    if (!g || g.pointer !== e.pointerId) return;
    const pt = this.local(e), dx = pt.x-g.start.x, dy = pt.y-g.start.y;
    if (!this.dragged && Math.hypot(dx,dy) < 4) return;
    if (!this.dragged) {
      this.dragged = true;
      if (this.active && this.element.closest('main')?.clientWidth > this.element.clientWidth) this.autoFit = false;
      this.close();
      this.element.dataset.drag = g.kind;
      this.source = this.edge = null;
      this.syncTools();
      if (g.kind === 'move' || g.kind === 'drop') {
        this.cards.get(g.id).classList.add('moving');
      }
    }
    if (g.kind === 'inspect') return;
    if (g.kind === 'pan') {
      this.autoFit = false;
      this.camera.x = g.camera.x+dx;
      this.camera.y = g.camera.y+dy;
      this.transform();
      return;
    }
    const pointer = this.world(pt);
    if (g.kind === 'link') {
      this.preview = {from:g.id,side:g.side,pointer};
      g.destination = document.elementFromPoint(e.clientX,e.clientY)?.closest('.product-node')?.dataset.product;
      for (const [id,card] of this.cards) card.classList.toggle('destination',id !== g.id && id === g.destination);
    } else {
      const drop = g.kind === 'drop';
      const {map_drag} = globalThis.VroomPanes;
      this.points.set(g.id,{
        x:map_drag(g.original.x,dx,this.camera.scale,pointer.x,cardWidth/2,drop),
        y:map_drag(g.original.y,dy,this.camera.scale,pointer.y,cardHeight/2,drop),
      });
    }
    this.draw();
  }

  release(e) {
    const g = this.gesture;
    if (!g || g.pointer !== e.pointerId) return;
    this.move(e);
    if (!this.dragged) {
      this.gesture = null;
      if (g.kind === 'pan') {
        this.close();
        this.cancel();
      }
      return;
    }
    const pt = this.local(e);
    const inside = pt.x >= 0 && pt.x <= this.viewport.clientWidth && pt.y >= 0 && pt.y <= this.viewport.clientHeight;
    if (!inside && g.kind !== 'pan') return this.cancel();
    this.gesture = null;
    this.cancel();
    if (g.kind === 'link') {
      if (g.destination && g.destination !== g.id) {
        this.source = g.id;
        this.connect(g.destination);
      }
    } else if (g.kind === 'move' || g.kind === 'drop') this.commitMove(g.id,this.points.get(g.id));
  }

  commitMove(id,point) {
    this.autoFit = false;
    const revision = this.revisions.has(id) ? this.revisions.get(id) : 0;
    this.write({action:'move',id,...point,revision});
  }

  cancel() {
    const g = this.gesture;
    if (g?.original) this.points.set(g.id,g.original);
    if (g && this.dragged) {
      this.camera = g.camera;
      this.transform();
    }
    this.gesture = this.source = this.edge = this.preview = null;
    delete this.element.dataset.drag;
    for (const card of this.cards.values()) card.classList.remove('moving','destination');
    this.showTray(false);
    this.syncTools();
    this.draw();
  }

  keyboard(e) {
    if (!this.element.isConnected || busy || dialog.open) return;
    if (e.key === 'Escape') {
      const returnTo = e.target.closest('aside') && this.active;
      this.selectTool('select');
      if (returnTo) this.focusProduct(returnTo);
      return;
    }
    if (this.gesture || e.altKey || e.metaKey || e.ctrlKey || e.target.closest('input,textarea,select,aside')) return;
    const id = e.target.closest('.product-node')?.dataset.product;
    const key = e.key.toLowerCase();
    const tools = {v:'select',h:'pan',l:'connect',c:'comment'};
    const direction = ['','arrowleft','arrowright','arrowup','arrowdown'].indexOf(key);
    if (id && this.editable && direction > 0) {
      e.preventDefault();
      const {x,y} = this.points.get(id), {map_nudge} = globalThis.VroomPanes;
      this.commitMove(id,{x:map_nudge(x,direction,1,e.shiftKey),y:map_nudge(y,direction,2,e.shiftKey)});
    } else if (key === 'delete' || key === 'backspace') this.disconnect();
    else if (key === 'f') this.fit();
    else if (key === '?') this.help();
    else if (Object.hasOwn(tools,key)) {
      const target = this.tools.querySelector('[data-tool="' + tools[key] + '"]');
      if (!target.disabled) this.selectTool(tools[key]);
    }
  }

  help() {
    const info = node('div','stack',
      fact('Select · V','Click a product for details and cases. Drag it to move it, or focus it and use the arrow keys. Hold Shift for larger steps.'),
      fact('Pan · H','Drag the background or choose Pan to drag anywhere. Scroll to zoom. Press F to fit all products.'),
      fact('Connect · L','Drag a dot to another product, or choose Connect and select two products. Select a line to remove it.'),
      fact('Comment · C','Open the speech bubble on a product to read or add comments.'),
      fact('Escape','Cancel a gesture or close the current panel.'));
    modal('Canvas controls',info);
  }
}
