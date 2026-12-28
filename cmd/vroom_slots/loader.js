'use strict';

// Roam page-slot.ts (MIT, docs/vroom/PI-LICENSE). The verified V module
// selects transitions. The adapter owns JS identities, listeners and Storage.
globalThis.VroomPageSlots = (() => {
  const bytes=Uint8Array.from(atob('@WASM@'),c=>c.charCodeAt(0));
  const {exports:v}=new WebAssembly.Instance(new WebAssembly.Module(bytes));
  const order=new WeakMap();
  let serial=0;
  function define(name,initial,options) {
    if (typeof name!=='string' || !/^[a-z0-9@/._-]{1,256}$/.test(name) ||
        (options!==undefined && (!Number.isSafeInteger(options?.version) ||
          typeof options.parse!=='function')) || serial>=2147483647) throw Error('Invalid slot declaration');
    const slot=Object.freeze({name,initial,stored:options && Object.freeze({...options})});
    order.set(slot,++serial);
    return slot;
  }

  function decode(text) {
    try {
      const r=JSON.parse(text);
      if (Number.isFinite(r?.version) && Number.isFinite(r.lastUse)) return r;
    } catch {}
  }
  function open(storage,now=Date.now) {
    const names=new Map(), bindings=new WeakMap();
    let identity=0, prefix='', flushing=false, closed=false;
    const key=(name,part)=>prefix+name+':'+part;
    function stored(id) {
      try { return decode(storage?.getItem(id)); } catch {}
    }
    function unread(id,r) {
      if (!r) return;
      const separator=id.indexOf(':',prefix.length);
      if (separator<0) return;
      const group=names.get(id.slice(prefix.length,separator));
      const part=group?.parts.get(id.slice(separator+1));
      if (part?.record===1 && group.version===r.version) return part;
    }
    function victims(target) {
      const candidates=[];
      for (let i=0;i<storage.length;i++) {
        const id=storage.key(i);
        if (typeof id!=='string' || !id.startsWith(prefix) || id===target) continue;
        const r=stored(id);
        const rank=v.slot_eviction(id.startsWith(prefix),id===target,r?.evict==='last',flushing,!!unread(id,r));
        if (rank>=0) candidates.push({id,rank,age:rank%2 ? 0 : r?.lastUse ?? 0});
      }
      return candidates.sort((a,b)=>a.rank-b.rank || a.age-b.age);
    }
    function attempt(id,text) {
      try { storage.setItem(id,text); return 1; }
      catch (e) { return e?.name==='QuotaExceededError' ? 0 : -1; }
    }
    function save(name,part,spec,value) {
      const id=key(name,part), removed=[];
      try {
        const text=JSON.stringify({version:spec.version,lastUse:now(),value,evict:spec.evict});
        const status=attempt(id,text);
        if (status!==0) return status===1;
        // Only scan records on quota failure. Preserve an unread value
        // for this page, without reviving an evicted record on disk.
        for (const victim of victims(id)) {
          const old=storage.getItem(victim.id);
          if (old===null) continue;
          storage.removeItem(victim.id);
          removed.push([victim.id,old]);
          const outcome=attempt(id,text);
          if (outcome<0) break;
          if (outcome===1) {
            for (const [other,prior] of removed) {
              const record=decode(prior), waiting=unread(other,record);
              if (waiting) waiting.evicted=record;
            }
            return true;
          }
        }
      } catch {}
      for (const [other,prior] of removed) attempt(other,prior);
      return false;
    }
    function erase(name,part) {
      if (identity===2) try { storage?.removeItem(key(name,part)); } catch {}
    }
    function notify(state,pending,changed) {
      if (!v.slot_signal(state.live && !closed,pending,changed)) return;
      state.pending=false;
      for (const fn of state.listeners) fn();
    }
    function identify(person) {
      if (closed || identity!==0) return;
      if (person!==null && (typeof person!=='string' || !/^[a-zA-Z0-9_-]{1,128}$/.test(person))) {
        throw Error('Invalid slot owner');
      }
      identity=person===null ? 1 : 2;
      if (person!==null) prefix='pi.page-slot:'+person+':';
      const sets=[], opening=[];
      for (const [name,group] of names) for (const [part,state] of group.parts) {
        if (state.record!==2) continue;
        const action=v.slot_flush(true,state.live,state.touched,identity===2);
        state.record=action===3 ? 1 : 0;
        if (action===1) erase(name,part);
        if (action===2) sets.push([name,part,{version:group.version,evict:state.evict},state.value]);
        if (action===3) { state.pending=true; opening.push(state); }
      }
      flushing=true;
      try { for (const args of sets) save(...args); }
      finally { flushing=false; }
      for (const state of opening) notify(state,state.pending,false);
    }
    function retire(group) {
      for (const state of group.parts.values()) {
        state.live=false;
        state.listeners.clear();
        state.value=state.evicted=undefined;
      }
      group.parts.clear();
    }
    function handle(slot,part='') {
      if (!order.has(slot) || typeof part!=='string' || closed) throw Error('Invalid page slot');
      if (!bindings.has(slot)) bindings.set(slot,new Map());
      const handles=bindings.get(slot);
      if (handles.has(part)) return handles.get(part);
      const {name,initial,stored:spec}=slot, place=order.get(slot);
      let group=names.get(name);
      const change=v.slot_declaration(place,group?.newest ?? 0,group?.floor ?? 0,group?.version===spec?.version);
      if (change===2 || change===3) {
        if (group) retire(group);
        group={version:spec?.version,newest:place,floor:change===2 ? place : 0,parts:new Map()};
        names.set(name,group);
      } else if (change===1) group.newest=place;
      let state=change<0 ? null : group.parts.get(part);
      if (!state) {
        state={value:initial,live:change>=0,record:v.slot_record(!!spec,identity),
          touched:0,pending:false,listeners:new Set()};
        if (state.live) group.parts.set(part,state);
      }
      function read() {
        if (!state.live || closed) return initial;
        if (state.record===1) {
          state.record=0;
          const evicted=state.evicted;
          state.evicted=undefined;
          const r=evicted ?? stored(key(name,part));
          const same=!!r && r.version===spec.version;
          let parsed;
          if (same) try { parsed=spec.parse(r.value); } catch {}
          const use=v.slot_adopt(same,parsed!==undefined,state.live && !closed,state.touched===0,!!evicted);
          if (use===2) save(name,part,spec,parsed);
          if (use) state.value=parsed;
        }
        return state.live && !closed ? state.value : initial;
      }
      function publish(value,remove) {
        const action=v.slot_write(state.live && !closed,!!spec,!!storage,identity);
        if (action<0) return false;
        state.touched=remove ? 1 : 2;
        state.evict=spec?.evict;
        if (state.record===1) state.record=0;
        state.evicted=undefined;
        if (remove && spec) erase(name,part);
        const saved=action===1 || (action===2 && !remove && save(name,part,spec,value));
        const changed=state.value!==value;
        state.value=value;
        notify(state,false,changed);
        return saved;
      }
      const ref=Object.freeze({
        read,
        set(next) {
          if (!state.live || closed) return false;
          // An updater can itself trigger a new plugin generation.
          return publish(typeof next==='function' ? next(read()) : next,false);
        },
        remove() { publish(initial,true); },
        subscribe(fn) {
          if (state.live && !closed) state.listeners.add(fn);
          return ()=>state.listeners.delete(fn);
        },
      });
      handles.set(part,ref);
      return ref;
    }
    return Object.freeze({handle,identify,close(){
      closed=true;
      for (const group of names.values()) retire(group);
      names.clear();
    }});
  }
  return Object.freeze({define,open,display:(allowed,attached,selected)=>
    v.slot_display(allowed===true,attached===true,selected===true)});
})();
