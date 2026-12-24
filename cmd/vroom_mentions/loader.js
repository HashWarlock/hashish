'use strict';

// A call lends the module bounded rows of UTF-16 code units. Only row
// indexes come back. Release all references before leaving the bridge.
globalThis.VroomMentions = (() => {
  let rows, output;
  const mentions = {
    unit: (row, col) => col === -1 ? rows[row].length : rows[row].charCodeAt(col),
    offer: row => output.push(rows[row]),
  };
  const bytes = Uint8Array.from(atob('@WASM@'), c => c.charCodeAt(0));
  const {exports:v} = new WebAssembly.Instance(new WebAssembly.Module(bytes), {mentions});
  const bounded = s => typeof s === 'string' && s.length <= 64;

  function token(text, start, end) {
    if (typeof text !== 'string' || !Number.isSafeInteger(start) || end !== start ||
        start < 0 || start > text.length) return null;
    const base = Math.max(0, start - 66);
    rows = [text.slice(base, start)];
    try {
      const index = v.token();
      return index < 0 ? null : {start:base + index, end, query:rows[0].slice(index + 1)};
    } finally { rows = undefined; }
  }
  function complete(query, paths) {
    if (!bounded(query) || !Array.isArray(paths) || paths.length > 64) return [];
    const input = [query];
    for (let i = 0, n = paths.length; i < n; i++) {
      const path = paths[i];
      if (bounded(path)) input.push(path);
    }
    rows = input;
    output = [];
    try {
      v.complete(input.length - 1);
      return output;
    } finally { rows = output = undefined; }
  }
  function rank(query, label) {
    if (!bounded(query) || !bounded(label)) return 0;
    rows = [query, label];
    try { return v.rank(); } finally { rows = undefined; }
  }
  function move(current, count, delta) {
    if ((current|0) !== current || (count|0) !== count || (delta|0) !== delta) return -1;
    return v.move(current, count, delta);
  }
  return Object.freeze({token, complete, rank, move});
})();
