'use strict';

// Keep File.size and the length of a drop out of Wasm until a lossless
// conversion is possible. For example, 4 GiB + 1 must never become one byte.
globalThis.VroomFiles = (() => {
  const bytes = Uint8Array.from(atob('@WASM@'),c => c.charCodeAt(0));
  const {exports:v} = new WebAssembly.Instance(new WebAssembly.Module(bytes));
  const count = n => Number.isInteger(n) && n >= 0 && n <= 0x7fffffff ? n : -1;
  return Object.freeze({
    accept:(writer,queued,picked) => Boolean(v.panel_accept(writer,count(queued),count(picked))),
    choice:(writer,path,size,total,exists,earlier,draft) =>
      v.panel_choice(writer,path,count(size),count(total),exists,earlier,draft),
    content:(size,read,decoded,text,secret,json) =>
      v.panel_content(count(size),count(read),decoded,text,secret,json),
    commit:(shown,current,same,active,idle,content) =>
      Boolean(v.panel_commit(count(shown),count(current),same,active,idle,count(content))),
    receipt:(same,advanced,event,version,bytes) =>
      v.panel_receipt(same,advanced,event,version,bytes)
  });
})();
