'use strict';

// Product authorization and navigation decisions come from page_order.v and page_links.v.
// Keep the browser API to booleans and small integers. The host owns the
// current product, DOM elements and history calls.
globalThis.VroomPageOrder = (() => {
  const bytes = Uint8Array.from(atob('@WASM@'),c => c.charCodeAt(0));
  const {exports:v} = new WebAssembly.Instance(new WebAssembly.Module(bytes));
  // Browser Unicode normalization follows Pi things/fold.ts. Filter only
  // the titles already disclosed to the active user.
  const words = text => text.normalize('NFKD').replace(/\p{M}/gu,'').toLowerCase().match(/[\p{L}\p{N}]+/gu) || [];
  // The embedder supplies the authenticated link base and its own router.
  // Never infer room access from a URL. Resolve against the live document,
  // including anchors already unmounted by a menu or a shadow-root handler.
  function follow(doc,host) {
    const view = doc.defaultView;
    const click = event => {
      const anchor = event.composedPath().find(el => el instanceof view.HTMLAnchorElement);
      if (!anchor) return;
      const href = anchor.href, at = href.indexOf('#');
      const loc = view.location, here = loc.pathname + loc.search;
      if (!v.page_link_click(event.cancelable,event.defaultPrevented,event.button === 0,
        event.metaKey || event.ctrlKey || event.shiftKey || event.altKey,anchor.hasAttribute('href'),
        anchor.hasAttribute('download'),['','_self'].includes(anchor.target.toLowerCase()),
        anchor.isContentEditable,at >= 0 && href.slice(0,at) === loc.href.split('#',1)[0])) return;
      let url;
      try { url = new URL(href); } catch { return; }
      const scope = host.current();
      if (!scope) { event.preventDefault(); return; }
      const base = scope.base ? new URL(scope.base) : null;
      const prefix = base && base.pathname !== '/' ? base.pathname : '';
      const path = url.pathname;
      const via = v.page_link_origin(['https:','http:'].includes(url.protocol),url.origin === loc.origin,
        base && url.origin === base.origin,path === prefix || path.startsWith(prefix + '/'));
      if (!via) return;
      const address = ((via === 1 ? path : path.slice(prefix.length)) || '/') + url.search;
      const page = host.pageOf(address), current = host.pageOf(here);
      const to = host.routeOf(address);
      if (!v.page_link_address(!address.startsWith('//'),to.kind !== 'unknown',page !== address,page === current)) return;
      event.preventDefault();
      const from = host.routeOf(here);
      const named = page === address && to.kind === 'at' && from.kind === 'target';
      const face = named && to.face.kind === from.face.kind && ['app','view'].includes(to.face.kind);
      if (v.page_link_reactivate(anchor.hasAttribute('data-pi-roam-reactivate'),current === here,
        address === here,named,named && host.sameTarget(to.target,from.target),
        face && to.face[to.face.kind] === from.face[from.face.kind],
        named && to.piece.length === from.piece.length && to.piece.every((x,i) => x === from.piece[i]))) {
        scope.reactivate();
      } else scope.navigate(address);
    };
    doc.addEventListener('click',click);
    return () => doc.removeEventListener('click',click);
  }
  return Object.freeze({
    follow,
    // The host owns the current grant, target resolution and history.
    // A provider consumes the original destination without touching history.
    links(current) {
      function move(target,to,replace) {
        const context = current();
        const op = v.page_link_step(!!context,!!context?.provider,replace,!!context?.sheet);
        if (op === 1) return context.provider.open(target,to);
        if (op === 2) return context.push(target,to);
        if (op === 3) return context.replace(target,to);
      }
      return Object.freeze({open:(t,to) => move(t,to,false),replace:(t,to) => move(t,to,true)});
    },
    searchable:count => !!v.page_app_search(count),
    matches:(title,query) => {
      const own = words(title);
      return words(query).every(prefix => own.some(word => word.startsWith(prefix)));
    },
    display:(person,product,read,present) => v.page_app_display(person,product,read,present),
    fallback:(ready,state,target) => v.page_default_action(ready,state === 'loading',state === 'view',
      state === 'settings',target === 'workspace' || target === 'thing'),
    tile:(ready,listed,drawing) => !!v.page_app_tile(ready,listed,drawing),
    select:(count,asked,preferred,settings) => v.page_view_index(count,asked,preferred,settings),
    pick:(loading,view,asked,inherited) => v.page_app_pick(loading,view,asked,inherited),
  });
})();
