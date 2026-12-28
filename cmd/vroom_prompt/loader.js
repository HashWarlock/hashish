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
  return Object.freeze({splice,key,ready,revert});
})();
