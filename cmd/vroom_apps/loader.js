'use strict';

// Product authorization and navigation decisions come from page_order.v.
// Keep the browser API to booleans and small integers. The host owns the
// current product, DOM elements and history calls.
globalThis.VroomPageOrder = (() => {
  const bytes = Uint8Array.from(atob('@WASM@'),c => c.charCodeAt(0));
  const {exports:v} = new WebAssembly.Instance(new WebAssembly.Module(bytes));
  // Browser Unicode normalization follows Pi things/fold.ts. Filter only
  // the titles already disclosed to the active user.
  const words = text => text.normalize('NFKD').replace(/\p{M}/gu,'').toLowerCase().match(/[\p{L}\p{N}]+/gu) || [];
  return Object.freeze({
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
