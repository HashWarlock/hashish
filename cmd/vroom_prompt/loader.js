'use strict';

// Pack only in-memory references. Object identity never comes from the
// document's attributes, clipboard, file name or prompt text.
globalThis.VroomPrompt = (() => {
  let rows, output;
  const prompt = {
    unit: (row,col) => rows[row][col],
    emit: unit => output.push(unit)
  };
  const bytes = Uint8Array.from(atob('@WASM@'), c => c.charCodeAt(0));
  const {exports:v} = new WebAssembly.Instance(new WebAssembly.Module(bytes),{prompt});

  function splice(parts,first,last,insert=[]) {
    if ((first|0)!==first || (last|0)!==last) return null;
    const refs = [];
    function pack(list) {
      if (!Array.isArray(list) || list.length > 4096) return null;
      const units = [];
      for (const part of list) {
        if (typeof part === 'string') {
          if (units.length + part.length > 4096) return null;
          for (let i=0; i<part.length; i++) units.push(part.charCodeAt(i));
        } else {
          if (!part || typeof part !== 'object' || units.length === 4096) return null;
          if (!refs.includes(part)) refs.push(part);
          if (refs.length > 8) return null;
          units.push(-1 - refs.indexOf(part));
        }
      }
      return units;
    }
    const before = pack(parts), addition = pack(insert);
    if (!before || !addition) return null;
    rows = [before,addition];
    output = [];
    try {
      const caret = v.splice(before.length,first,last,addition.length);
      if (caret < 0) return null;
      const parts = [];
      let start = 0;
      for (let i=0; i<=output.length; i++) {
        if (i<output.length && output[i]>=0) continue;
        if (start<i) parts.push(String.fromCharCode(...output.slice(start,i)));
        if (i<output.length) parts.push(refs[-1-output[i]]);
        start = i+1;
      }
      return {parts,caret};
    } finally {
      rows = output = undefined;
    }
  }
  // Wasm receives i32 values for V booleans. Normalize all host flags so
  // a nonzero bit mask can never invert the meaning of a negated guard.
  function key(enter,blocked,modified,shift,repeat,touch,alt,followUp) {
    return v.prompt_key(!!enter,!!blocked,!!modified,!!shift,!!repeat,!!touch,!!alt,!!followUp);
  }
  function ready(staged,composing,waiting,count,reviewed) {
    return (count|0)===count && !!v.prompt_ready(!!staged,!!composing,!!waiting,count,!!reviewed);
  }
  function revert(backspace,start,end,chip) {
    if ([start,end,chip].some(n=>(n|0)!==n)) return false;
    return !!v.prompt_revert(!!backspace,start,end,chip);
  }
  // Each session host supplies its approved command matches and current
  // mode. Bindings may overlap. The V module decides which one wins.
  const commands = ['pass','consume','send','queue','other','toggle','stop'];
  const modes = ['solo','direct','chat'];
  function sessionKey(event,match,state) {
    const editor = event.key === 'Enter' && !event.shiftKey && (event.ctrlKey || event.metaKey);
    return commands[v.prompt_session(!!event.isComposing,event.keyCode,!!event.defaultPrevented,
      !!state.popup,!!state.touch,!!match.queue,!!match.send,!!match.toggle,!!match.other,
      modes.indexOf(state.mode)>0,!!editor,!!match.stop,!!state.running,!!state.empty)];
  }
  // Keyboard, button and replacement submissions pass through the same
  // gate before the draft is cleared. The server revalidates on receipt.
  const routes = [null,
    Object.freeze({whenBusy:'steer',to:'agent'}),
    Object.freeze({whenBusy:'followUp',to:'agent'}),
    Object.freeze({whenBusy:'steer',to:'people'}),
    Object.freeze({whenBusy:'followUp',to:'people'})];
  function delivery(command,state) {
    return routes[v.prompt_delivery(commands.indexOf(command),modes.indexOf(state.mode),
      state.grant===true,state.pending!==false,!!state.content,!!state.failed)];
  }
  function noticeChanged(before,after) {
    return !!v.prompt_notice(!!before,before?.header===after.header,
      before?.notice?.text===after.notice?.text);
  }
  // The browser owns callback references, native events and promises.
  // Read fresh state on every press. No in-flight promise is kept here,
  // so each send and stop returns its own completion to the placing view.
  function session(read) {
    let current;
    return Object.freeze({
      update(next) {
        const changed = noticeChanged(current,next);
        current = next;
        return changed;
      },
      dismiss() { current?.notice?.onClose?.(); },
      send(command,parts) {
        const how = delivery(command,read());
        if (!how || !current?.send) return null;
        return current.send(parts,how);
      },
      stop() { return current?.stop?.(); },
      detach() { current = undefined; }
    });
  }
  return Object.freeze({splice,key,ready,revert,sessionKey,delivery,noticeChanged,session});
})();
