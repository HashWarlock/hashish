'use strict';

// Pi Chrome entry-scroll.ts and route.ts (MIT, docs/vroom/PI-LICENSE).
// V owns arrival, capture, replacement, restoration and focus decisions.
// One owner per authorized surface. Only opaque IDs and positions go into
// the supplied records. Product inspectors leave those records in memory.
globalThis.VroomEntries = (() => {
  const bytes = Uint8Array.from(atob('@WASM@'), c => c.charCodeAt(0));
  const {exports:v} = new WebAssembly.Instance(new WebAssembly.Module(bytes));
  const {restore,EntryPositions,scrollerRecord} = VroomViewport;

  // Split the literal modal field before decoding, preserving the exact
  // spelling and order of the other fields for modal-only traversals.
  function page(url) {
    if (!url) return;
    try {
      const at = new URL(url);
      if (at.origin === 'null') return;
      const query = at.search.slice(1).split('&').filter(field => field.split('=',1)[0] !== 'modal');
      at.search = query.join('&');
      at.hash = '';
      return at;
    } catch { return undefined }
  }

  function drawing(at) {
    const path = at.pathname.split('/').filter(Boolean).map(decodeURIComponent);
    const end = path.indexOf('-');
    return JSON.stringify(end < 0 ? path : path.slice(0,end));
  }

  // A pane is identified by its place, never by its contents. Use a
  // structural path so a replacement element can inherit the position.
  const same = (node,tag,classes) =>
    node.tagName === tag && (node.getAttribute('class') ?? '') === classes;
  function place(el,main) {
    const steps = [];
    for (let node = el; node !== main; node = node.parentElement) {
      const tag = node.tagName, classes = node.getAttribute('class') ?? '';
      let index = 0;
      for (let prev = node.previousElementSibling; prev; prev = prev.previousElementSibling)
        if (same(prev,tag,classes)) ++index;
      steps.push([tag,classes,index]);
    }
    return steps.reverse();
  }

  function locate(main,steps) {
    let node = main;
    for (const [tag,classes,index] of steps) {
      let count = 0;
      const next = Array.prototype.find.call(node.children,
        child => same(child,tag,classes) && count++ === index);
      if (!next) return;
      node = next;
    }
    if (node !== main && node instanceof HTMLElement) return node;
  }

  const viewTop = el => el.getBoundingClientRect().top + el.clientTop;
  function visibleRows(el) {
    const top = viewTop(el), bottom = top + el.clientHeight, rows = [];
    for (const row of el.querySelectorAll('[data-scroll-anchor]')) {
      const box = row.getBoundingClientRect();
      if (box.bottom > top && box.top < bottom) rows.push([row.dataset.scrollAnchor,box.top-top]);
    }
    return rows;
  }

  function aim(el,[,top,left,end,rows]) {
    let visible,offset;
    for (const [key,dy] of rows) {
      visible = el.querySelector('[data-scroll-anchor="'+CSS.escape(key)+'"]');
      if (visible) { offset = dy; break }
    }
    const at = Number(el.dataset.scrollWantedAt);
    const action = v.entry_pane_aim(!!rows.length,!!visible,Number.isFinite(at),end);
    if (action === 1) top = Infinity;
    if (action === 2) top = VroomViewport.target(visible.getBoundingClientRect().top,0,viewTop(el),offset,el.scrollTop);
    if (action === 3) top = at-rows[0][1];
    return {position:[top,left],final:action < 3};
  }

  // Weak references release panes removed by a redraw even when the frame
  // that would have cleared the marker is suspended by the browser.
  class EntryPanes {
    #main; #allowed; #search; #frame;
    #seen = new WeakSet();
    #slots = new Set();
    #pending = [];
    #waiting = new Map();
    #marks = [];
    #changes = new MutationObserver(() => {
      if (!this.#allowed()) return this.stop();
      for (const [el,item] of this.#waiting)
        if (!this.#main.contains(el)) item.handle.stop();
      this.#find();
    });

    constructor(main,allowed,signal) {
      this.#main = main;
      this.#allowed = allowed;
      main.addEventListener('scroll',event => {
        const el = event.target;
        if (el !== main && el instanceof HTMLElement && allowed()) this.#note(el);
      },{signal,capture:true,passive:true});
    }

    #note(el) {
      if (this.#seen.has(el)) return;
      this.#livePanes();
      this.#seen.add(el);
      this.#slots.add(new WeakRef(el));
    }

    #livePanes() {
      const current = [];
      for (const slot of this.#slots) {
        const el = slot.deref();
        if (el && this.#main.contains(el)) current.push(el);
        else {
          this.#slots.delete(slot);
          if (el) this.#seen.delete(el);
        }
      }
      return current;
    }

    take() {
      const kept = [...this.#pending], live = this.#livePanes();
      for (const el of live) {
        const nested = live.some(other => other !== el && other.contains(el));
        const item = this.#waiting.get(el);
        const action = v.entry_pane_capture(this.#allowed(),this.#main.contains(el),nested,
          !!item,!!item?.handle.yielded());
        if (action === 2) kept.push(item.kept);
        if (action !== 1) continue;
        const y = el.scrollTop, end = y > 0 && el.scrollHeight-el.clientHeight-y <= 4;
        kept.push([place(el,this.#main),y,el.scrollLeft,end,end ? [] : visibleRows(el)]);
      }
      return kept;
    }

    restore(kept) {
      this.stop();
      this.#pending = [...kept];
      this.#find();
      if (!this.#pending.length) return;
      this.#search = new AbortController();
      const cancel = () => {
        this.#search.abort();
        this.#pending = [];
        this.#watch();
      };
      for (const type of ['wheel','touchstart','pointerdown','keydown'])
        this.#main.addEventListener(type,cancel,{capture:true,passive:true,signal:this.#search.signal});
    }

    #find() {
      this.#pending = this.#pending.filter(kept => {
        const el = locate(this.#main,kept[0]);
        const action = v.entry_pane_find(this.#allowed(),!!el,kept[3],el?.dataset.followsEnd !== undefined);
        if (action <= 0) return action === 0;
        this.#note(el);
        el.dataset.restoring = kept[3] ? 'end' : '';
        if (action === 1) {
          const goal = () => aim(el,kept);
          const handle = restore(el,goal,() => {
            this.#waiting.delete(el);
            delete el.dataset.scrollWanted;
            this.#watch();
          },undefined,this.#allowed);
          if (handle.kind === 'waiting') {
            this.#waiting.set(el,{handle,kept});
            if (kept[4].length && !goal().final) el.dataset.scrollWanted = kept[4][0][0];
            return false;
          }
        }
        this.#marks.push(new WeakRef(el));
        this.#scheduleUnmark();
        return false;
      });
      if (!this.#pending.length) this.#search?.abort();
      this.#watch();
    }

    #watch() {
      if (v.entry_pane_watch(this.#main.isConnected,this.#allowed(),!!this.#pending.length,!!this.#waiting.size))
        this.#changes.observe(this.#main,{childList:true,subtree:true});
      else this.#changes.disconnect();
    }

    // Create the frame callback outside #find's closure. A hidden tab
    // can hold the callback indefinitely, including any captured element.
    #scheduleUnmark() {
      this.#frame ??= requestAnimationFrame(() => this.#unmark());
    }

    #unmark() {
      this.#frame = undefined;
      for (const ref of this.#marks) {
        const el = ref.deref();
        if (el && !this.#waiting.has(el)) delete el.dataset.restoring;
      }
      this.#marks = [];
    }

    stop() {
      this.#search?.abort();
      this.#pending = [];
      for (const item of this.#waiting.values()) item.handle.stop();
      this.#changes.disconnect();
    }

    close() {
      this.stop();
      cancelAnimationFrame(this.#frame);
      this.#unmark();
    }
  }


  class EntryView {
    #el; #access; #positions; #kept; #panes; #focus; #listen;
    #events = new AbortController();
    #id = ''; #last; #phase = 0; #whole = false; #waiting;
    #owed = false; #body = false; #decided = ''; #temporary = false;

    constructor(el,{allowed,storage,namespace,panes=true,focus=true}) {
      this.#el = el;
      this.#access = allowed;
      this.#positions = new EntryPositions(storage,namespace);
      this.#kept = scrollerRecord(storage,namespace);
      this.#focus = focus;
      if (!this.#allowed()) return this.close();
      const signal = this.#events.signal;
      if (panes) this.#panes = new EntryPanes(el,() => this.#allowed(),signal);
      window.addEventListener('pagehide',() => this.leave(),{signal});
      if (!focus) return;
      window.addEventListener('focus',() => {
        if (!this.#owed) return;
        this.#owed = false;
        this.#handoff(false);
      },{signal});
      window.addEventListener('blur',() => {
        if (document.hasFocus()) this.#release();
      },{signal});
      document.addEventListener('focus',event => {
        this.#body = event.target === document.body;
        if (event.target !== el) this.#release();
      },{signal,capture:true});
      document.addEventListener('blur',event => {
        if (event.target === document.body && document.hasFocus()) this.#body = false;
      },{signal,capture:true});
      el.addEventListener('pointerdown',() => {
        this.#owed = false;
        this.#release();
      },{signal,capture:true});
    }

    #live() { return !this.#events.signal.aborted }
    #allowed() { return this.#live() && this.#access() === true }

    #release() {
      if (this.#temporary) this.#el.removeAttribute('tabindex');
      this.#temporary = false;
    }

    #handoff(decided) {
      if (!this.#allowed()) return this.close();
      const active = document.activeElement;
      const held = !!active && (active !== document.body || this.#body);
      const action = v.entry_focus(this.#live(),this.#focus,decided,document.hasFocus(),held);
      if (action === 0) return;
      this.#decided = this.#id;
      this.#owed = action === 1;
      if (action !== 2) return;
      if (!this.#el.hasAttribute('tabindex')) {
        this.#el.tabIndex = -1;
        this.#temporary = true;
      }
      this.#el.focus({preventScroll:true});
    }

    // The Navigation API supplies opaque entry IDs. Owners with their own
    // history handles (including ProductPages) call leave/draw explicitly.
    listen(render) {
      const nav = window.navigation;
      if (!nav?.currentEntry || this.#listen || !this.#allowed()) return false;
      const signal = this.#events.signal;
      this.#listen = true;
      nav.addEventListener('navigate',event => {
        this.leave(nav.currentEntry?.id,event.navigationType === 'replace');
      },{signal});
      const changed = event => {
        if (!this.#allowed()) return this.close();
        const now = nav.currentEntry;
        if (!now) return;
        if (event.navigationType === 'replace') this.replace(event.from,now);
        if (now.id !== this.#last?.id || now.url !== this.#last?.url) render(now);
      };
      nav.addEventListener('currententrychange',changed,{signal});
      window.addEventListener('popstate',changed,{signal});
      return true;
    }

    replace(from,to) {
      if (!this.#allowed()) return this.close();
      const a = page(from?.url), b = page(to?.url);
      if (!a || !b || !from.id || !to.id) return;
      let paths;
      try { paths = drawing(a) === drawing(b) } catch { return }
      const query = JSON.stringify([...a.searchParams]) === JSON.stringify([...b.searchParams]);
      if (!v.entry_replace(this.#live(),true,a.origin === b.origin,paths,query)) return;
      this.#positions.move(from.id,to.id);
      this.#kept.move(from.id,to.id);
      if (this.#id === from.id) this.#id = to.id;
    }

    leave(id=this.#id,replacing=false) {
      if (!this.#allowed()) return this.close();
      if (!replacing) this.#waiting?.yielded();
      const capture = v.entry_capture(this.#live(),true,id === this.#id,replacing,this.#phase,this.#whole);
      if (capture && this.#panes) this.#kept.set(id,this.#panes.take());
      if (capture === 2) this.#positions.set(id,[this.#el.scrollTop,this.#el.scrollLeft]);
    }

    #stop() {
      const pending = this.#waiting;
      this.#waiting = undefined;
      pending?.stop();
      this.#panes?.stop();
    }

    draw({id,screen='',url='',shows='main'}) {
      const last = this.#last;
      let modal = false;
      if (last && last.id !== id) {
        const a = page(last.url), b = page(url);
        modal = v.entry_modal(!!screen,last.screen === screen,last.url === url,!!a && a.href === b?.href);
      }
      const arrival = v.entry_arrival(this.#live(),this.#allowed(),typeof id === 'string' && !!id,
        this.#id === id,modal && this.#id === last.id);
      if (arrival < 0) return this.close();
      if (arrival === 1) {
        this.#stop();
        this.#phase = 0;
        this.#owed = false;
        this.#decided = '';
      }
      if (modal && this.#decided === last.id) this.#decided = id;
      this.#id = id;
      this.#last = {id,screen,url};
      const whole = shows === 'page';
      const position = this.#phase === 0 && shows === 'main' ? this.#positions.get(id) : undefined;
      const target = v.entry_target(this.#phase === 0,shows === 'main' || whole,whole,this.#whole,!!position);
      if (shows !== 'main' && !whole) return;
      this.#whole = whole;
      if (target >= 0) {
        this.#phase = 1;
        this.#panes?.restore(this.#kept.get(id) ?? []);
        if (target === 1) this.#el.scrollTo({top:0,left:0,behavior:'instant'});
        if (target === 2) {
          const pending = restore(this.#el,() => ({position,final:true}),() => {
            if (!this.#allowed()) return this.close();
            if (v.entry_settled(this.#live(),true,this.#phase === 2,this.#waiting === pending)) {
              this.#phase = 1;
              this.#waiting = undefined;
            }
          },undefined,() => this.#allowed());
          if (pending.kind === 'waiting') {
            this.#waiting = pending;
            this.#phase = 2;
          }
        }
      }
      if (!whole && this.#focus) this.#handoff(this.#decided === id);
    }

    close() {
      if (!this.#live()) return;
      this.#events.abort();
      this.#stop();
      this.#panes?.close();
      this.#release();
      this.#last = undefined;
    }
  }
  return Object.freeze({EntryView});
})();
