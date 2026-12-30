'use strict';

// Stateless V policy for the active page. The embedder owns DOM nodes,
// AbortControllers and the current permission snapshot.
globalThis.VroomSheets = (() => {
  const bytes = Uint8Array.from(atob('@WASM@'),c => c.charCodeAt(0));
  const {exports:v} = new WebAssembly.Instance(new WebAssembly.Module(bytes));
  const reason = Object.freeze(['','escape','cancel','outside','back']);
  const form = Object.freeze(['','modal','drawer','popover']);
  const action = Object.freeze(['ignored','cancelled','closed','aborted']);
  const reply = Object.freeze(['dropped','retry','closed','saved','navigate']);
  function dismiss(event,top,editing,only,pending) {
    return action[v.sheet_dismiss(reason.indexOf(event),top,editing,only,pending)];
  }
  function focus(trigger,frame) {
    if (!trigger) return false;
    const doc = trigger.ownerDocument, active = doc.activeElement;
    const moved = active && active !== doc.body && !frame?.contains(active);
    return v.sheet_return_focus(trigger.isConnected,trigger.disabled,!!moved) ? trigger : false;
  }
  return Object.freeze({
    dismiss,focus,
    form:(kind,phone,current='')=>form[v.sheet_form(kind==='picker',kind==='popover',phone,form.indexOf(current))],
    start:(top,allowed,pending)=>!!v.sheet_start(top,allowed,pending),
    dispatch:(live,id,top)=>!!v.sheet_dispatch(live,id,top),
    save:(active,editable,pending,draft,name)=>v.sheet_save(active,editable,pending,
      draft.length<=200 && !draft.includes('\0') && draft.isWellFormed(),!draft.trim(),draft.trim()===name),
    reply:(current,allowed,aborted,ok,editing,only,deleting)=>
      reply[v.sheet_reply(current,allowed,aborted,ok,editing,only,deleting)],
    settings:a=>({
      rename:!!v.settings_rename(a.here,a.fixed,a.admitted,a.rename,a.own_title),
      move:!!v.settings_move(v.settings_change(a.here,a.fixed,a.kept,a.places,a.move,a.face_move,a.request_move),a.admitted,a.share),
      delete:!!v.settings_change(a.here,a.fixed,a.kept,a.places,a.move,a.face_delete,a.request_delete),
      opener:!!v.settings_opener(a.here,a.fixed,a.admitted,a.request_opener,a.has_choices)
    })
  });
})();
