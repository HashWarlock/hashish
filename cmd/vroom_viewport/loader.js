'use strict';

// Pi Chrome restore, entry-positions and scrollers (MIT, docs/vroom/PI-LICENSE).
// V owns the geometry and transitions. This adapter holds DOM and storage handles.
globalThis.VroomViewport = (() => {
  const bytes = Uint8Array.from(atob('@WASM@'), c => c.charCodeAt(0));
  const {exports:v} = new WebAssembly.Instance(new WebAssembly.Module(bytes));
  const input = ['wheel','touchstart','pointerdown','keydown'];
  const quietMs = v.viewport_quiet_ms();

  // A full-height shell can hide the growth of its children. Descend through
  // filling and boxless elements only. Avoid recursion on deep plugin trees.
  function reach(el) {
    const origin = el.getBoundingClientRect().top + el.clientTop - el.scrollTop;
    const stack = [[el,el.clientHeight - parseFloat(getComputedStyle(el).paddingBottom)]];
    let high = 0;
    while (stack.length) {
      const [node,limit] = stack.pop();
      for (const child of node.children) {
        const rect = child.getBoundingClientRect();
        const bottom = rect.bottom - origin;
        const contents = rect.height === 0 && getComputedStyle(child).display === 'contents';
        switch (v.viewport_box(rect.height,contents,bottom,limit)) {
          case 0: high = v.viewport_max(high,bottom); break;
          case 1: stack.push([child,limit]); break;
          case 2: {
            const style = getComputedStyle(child);
            stack.push([child,bottom - parseFloat(style.paddingBottom) - parseFloat(style.borderBottomWidth)]);
            break;
          }
        }
      }
    }
    return high;
  }

  function restore(el,aim,ended,written,allowed) {
    let y,x;
    function apply() {
      const {position:[top,left],final} = aim();
      const dy = v.viewport_clamp(top,el.scrollHeight,el.clientHeight);
      const dx = v.viewport_clamp(left,el.scrollWidth,el.clientWidth);
      if (!v.viewport_near(dy,el.scrollTop) || !v.viewport_near(dx,el.scrollLeft)) {
        el.scrollTo({top:dy,left:dx,behavior:'instant'});
        written?.(el.scrollTop);
      }
      y = el.scrollTop;
      x = el.scrollLeft;
      return v.viewport_arrived(final,v.viewport_near(y,top),v.viewport_near(x,left));
    }
    if (apply()) return {kind:'reached'};

    let live = true, timer;
    let height = el.scrollHeight, width = el.scrollWidth, high = reach(el);
    function yielded() {
      if (live && allowed && !allowed()) stop();
      if (!live) return true;
      const moved = v.viewport_moved(el.scrollTop,y,el.scrollHeight,el.clientHeight) ||
                    v.viewport_moved(el.scrollLeft,x,el.scrollWidth,el.clientWidth);
      if (!v.viewport_step(live,moved,false,false,false)) {
        stop();
        return true;
      }
      y = el.scrollTop;
      x = el.scrollLeft;
      return false;
    }
    function grew(edge) {
      return v.viewport_grew(el.scrollHeight,el.scrollWidth,edge,height,width,high);
    }
    function arm() {
      clearTimeout(timer);
      timer = setTimeout(() => {
        if (!live) return;
        if (v.viewport_step(live,false,false,true,grew(high) || grew(reach(el))) === 3) check();
        else stop();
      },quietMs);
    }
    function check() {
      if (yielded()) return;
      if (!v.viewport_step(live,false,apply(),false,false)) return stop();
      const edge = reach(el);
      if (v.viewport_step(live,false,false,false,grew(edge)) === 2) arm();
      height = v.viewport_max(height,el.scrollHeight);
      width = v.viewport_max(width,el.scrollWidth);
      high = v.viewport_max(high,edge);
    }

    const sizes = new ResizeObserver(check);
    const parents = new WeakSet([el]);
    function track(root,add) {
      const pending = [root];
      while (pending.length) {
        const node = pending.pop();
        if (add) {
          if (getComputedStyle(node).display !== 'contents') {
            sizes.observe(node);
            continue;
          }
          parents.add(node);
        } else {
          sizes.unobserve(node);
          if (!parents.delete(node)) continue;
        }
        for (const child of node.children) pending.push(child);
      }
    }
    const changes = new MutationObserver(records => {
      if (!live) return;
      for (const {target,removedNodes,addedNodes} of records) {
        if (!parents.has(target)) continue;
        for (const node of removedNodes) if (node instanceof Element && node.parentNode !== target) track(node,false);
        for (const node of addedNodes) if (node instanceof Element) track(node,true);
      }
      check();
    });
    function stop() {
      if (!live) return;
      live = false;
      cancelAnimationFrame(first);
      clearTimeout(timer);
      changes.disconnect();
      sizes.disconnect();
      delete el.dataset.restoring;
      el.removeEventListener('scroll',yielded);
      el.removeEventListener('load',check,{capture:true});
      for (const type of input) el.removeEventListener(type,stop,{capture:true});
      ended();
    }
    el.dataset.restoring ??= '';
    const first = requestAnimationFrame(() => { if (live && timer === undefined) arm() });
    sizes.observe(el);
    for (const child of el.children) track(child,true);
    changes.observe(el,{childList:true,subtree:true,attributes:true,characterData:true});
    el.addEventListener('scroll',yielded,{passive:true});
    el.addEventListener('load',check,{capture:true});
    for (const type of input) el.addEventListener(type,stop,{capture:true,passive:true});
    return {kind:'waiting',stop,yielded};
  }

  const array = Array.isArray, finite = Number.isFinite;
  const position = (item,i) => v.viewport_value(array(item),finite(item?.[i]),finite(item?.[i+1]));
  function readPanes(value) {
    if (!array(value)) return;
    for (const pane of value) {
      if (!array(pane) || !v.viewport_pane(pane.length,array(pane[0]),position(pane,1),
          typeof pane[3] === 'boolean',array(pane[4]))) return;
      for (const step of pane[0]) {
        if (!array(step) || !v.viewport_segment(step.length,typeof step[0] === 'string',
            typeof step[1] === 'string',Number.isInteger(step[2]))) return;
      }
      for (const row of pane[4]) {
        if (!array(row) || !v.viewport_anchor(row.length,typeof row[0] === 'string',finite(row[1]))) return;
      }
    }
    return value;
  }

  function keep(map,key,value) {
    map.delete(key);
    map.set(key,value);
    while (v.viewport_evict(map.size)) map.delete(map.keys().next().value);
  }

  // Callers supply tab-scoped storage, if available. Keep refused writes
  // private to this frame. Always merge with the latest version on disk.
  class EntryRecord {
    #local = new Map();
    #storage; #name; #read;
    constructor(storage,name,read) {
      this.#storage = storage;
      this.#name = name;
      this.#read = read;
    }
    #current() {
      const record = new Map();
      try {
        const raw = JSON.parse(this.#storage?.getItem(this.#name) ?? 'null');
        if (raw && typeof raw === 'object' && !array(raw)) {
          for (const [id,item] of Object.entries(raw)) {
            const value = this.#read(item);
            if (value !== undefined) record.set(id,value);
          }
        }
      } catch { /* Unavailable or malformed storage. */ }
      return record;
    }
    get(id) { return this.#local.get(id) ?? this.#current().get(id) }
    set(id,item) {
      const value = this.#read(item);
      if (value !== undefined) this.#save(this.#current(),id,value);
    }
    move(from,to) {
      const record = this.#current();
      const value = this.#local.get(from) ?? record.get(from);
      if (value === undefined) return;
      this.#local.delete(from);
      record.delete(from);
      this.#save(record,to,value);
    }
    #save(record,id,value) {
      if (this.#storage) {
        keep(record,id,value);
        try {
          this.#storage.setItem(this.#name,JSON.stringify(Object.fromEntries(record)));
          this.#local.delete(id);
          return;
        } catch { /* Retain this frame's change below. */ }
      }
      keep(this.#local,id,value);
    }
  }
  class EntryPositions extends EntryRecord {
    constructor(storage,ns='vroom') {
      super(storage,ns + '.scroll',item => position(item,0) ? [item[0],item[1]] : undefined);
    }
  }
  function scrollerRecord(storage,ns='vroom') {
    return new EntryRecord(storage,ns + '.scrollers',readPanes);
  }
  return Object.freeze({restore,quietMs,EntryPositions,scrollerRecord,
    redraw:v.viewport_redraw,target:v.viewport_target});
})();
