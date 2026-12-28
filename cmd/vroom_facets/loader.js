'use strict';

// Only the V host inserts the embedded asset manifest at build startup.
// Product data may select a slot but never supplies a URL, hash or module.
globalThis.VroomFacets = (entries => {
  const bytes = Uint8Array.from(atob('@WASM@'), c => c.charCodeAt(0));
  const {exports:v} = new WebAssembly.Instance(new WebAssembly.Module(bytes));
  const allowed = new Map(entries.map(e => [e.name,Object.freeze(e)]));
  const waiting = new Map(), installed = new Map();
  const wrapped = new WeakMap();
  const pageSlots=globalThis.VroomPageSlots;
  const unmounts=new Set();
  const actions=new Map([['vroom.components','components'],['vroom.rooms','rooms']]);
  let current, page, owner;

  // Chord registered.ts and web/scripts.ts (MIT, docs/vroom/PI-LICENSE).
  // Match the element too, so one in-flight script cannot answer for another.
  Object.defineProperty(globalThis,'chordFacet',{value(name,digest,run) {
    const load = waiting.get(document.currentScript);
    if (!load) return;
    const ok = v.facet_register(!load.seen,load.entry.name === name,
      load.entry.digest === digest,typeof run === 'function');
    load.seen = true;
    load.run = ok ? run : null;
  }});

  function interop(value) {
    if (!value || typeof value !== 'object' || Object.prototype.toString.call(value) !== '[object Module]') return value;
    if (!wrapped.has(value)) wrapped.set(value,Object.freeze({...value,__esModule:true}));
    return wrapped.get(value);
  }

  const modules = Object.freeze({
    '@hashish/vroom/map':Object.freeze({
      [Symbol.toStringTag]:'Module', defineFacet:setup => Object.freeze({setup}),
    }),
  });
  function evaluate(run,entry) {
    const mod = {exports:{}};
    const require = name => {
      const text = typeof name === 'string';
      if (!v.facet_require(text,text && Object.hasOwn(modules,name))) throw Error('Unsupported facet import');
      return interop(modules[name]);
    };
    run(require,mod,mod.exports);
    const facet = mod.exports?.default;
    if (!v.facet_export(facet !== null && typeof facet === 'object',typeof facet?.setup === 'function')) {
      throw Error('Invalid facet export');
    }
    // This slot accepts one synchronous action, never code, HTML or URLs.
    let count = 0, action;
    const result = facet.setup(Object.freeze({action(value) { count++; action = value; }}));
    if (!v.facet_contribution(count === 1,actions.has(entry.name) && actions.get(entry.name) === action,result === undefined)) {
      throw Error('Invalid map contribution');
    }
    return action;
  }

  function load(entry) {
    const prior = installed.get(entry);
    if (prior) return prior.promise;
    const element = document.createElement('script');
    const job = {entry,seen:false,run:null};
    installed.set(entry,job);
    waiting.set(element,job);
    job.promise = new Promise(resolve => {
      const finish = complete => {
        if (!waiting.delete(element)) return;
        clearTimeout(timer);
        element.remove();
        let action = null;
        if (v.facet_loaded(complete,typeof job.run === 'function',installed.get(entry) === job)) {
          try { action = evaluate(job.run,entry); } catch { /* Isolate a failed optional contribution. */ }
        }
        job.run = null;
        job.cancel = null;
        // Remember refusals for this snapshot. Repainting or opening a
        // product must not start another request for a failed script.
        job.failed = !action;
        resolve(action);
      };
      const timer = setTimeout(() => finish(false),5000);
      job.cancel = () => finish(false);
      element.onload = () => finish(true);
      element.onerror = job.cancel;
      element.integrity = entry.integrity;
      element.src = entry.url;
      document.head.append(element);
    });
    return job.promise;
  }

  // A new principal gets a fresh page, including in-memory preferences.
  // Refuse persistence unless both partition keys came from the host.
  const validKey = key => typeof key === 'string' && /^[a-f0-9]{64}$/.test(key);
  const declarations = new Map();
  function detach() {
    for (const off of unmounts) off();
    unmounts.clear();
  }
  function update(snapshot) {
    detach();
    current = snapshot;
    const key = snapshot?.presentation?.slotOwner;
    const identity = validKey(key) ? key : null;
    if (!page || identity !== owner || !snapshot) {
      page?.close();
      owner = identity;
      let storage;
      if (owner) try { storage = globalThis.localStorage; } catch {}
      page = pageSlots.open(storage);
      page.identify(owner);
    }
    for (const [entry,job] of installed) {
      if (job.failed || !snapshot?.products.some(p=>eligible(snapshot,p,entry,true))) {
        installed.delete(entry);
        job.cancel?.();
      }
    }
  }
  function eligible(snapshot,p,entry,ready) {
    const ids = snapshot?.presentation?.facets?.[entry.name];
    const content = entry.name === 'vroom.rooms' ? p.permissions.includes('vroom.read') :
      p.nodes.some(n=>n.kind === 'component' || n.kind === 'api');
    return !!v.facet_mount(snapshot === current && !!current?.products.includes(p),
      Array.isArray(ids) && ids.includes(p.id),p.permissions.includes('map.view'),content,ready);
  }
  function mount(name,p,anchor,render) {
    const entry = allowed.get(name);
    const snapshot = current;
    if (!entry || !eligible(snapshot,p,entry,true)) return;
    load(entry).then(action => {
      const active = () => anchor.isConnected && eligible(snapshot,p,entry,!!action);
      if (!active()) return;
      const key = snapshot.presentation.slotParts?.[p.id];
      if (owner && !validKey(key)) return;
      if (!declarations.has(name)) declarations.set(name,pageSlots.define(name+'.visible',true,{
        version:1,parse:value=>typeof value === 'boolean' ? value : undefined,
      }));
      const ref = page.handle(declarations.get(name),owner ? key : p.id);
      const draw = render(active,value=>active() && ref.set(value));
      function sync() {
        const state = pageSlots.display(eligible(snapshot,p,entry,!!action),anchor.isConnected,ref.read());
        if (state) draw(state === 2);
      }
      unmounts.add(ref.subscribe(sync));
      sync();
    });
  }
  return Object.freeze({update,mount,detach});
})(/*@approved*/[]);
