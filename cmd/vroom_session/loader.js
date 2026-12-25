'use strict';

// Session choices have no imports, host callbacks or access to room data.
globalThis.VroomSession = (() => {
  const bytes = Uint8Array.from(atob('@WASM@'),c => c.charCodeAt(0));
  const {exports:v} = new WebAssembly.Instance(new WebAssembly.Module(bytes));
  if (typeof v.provider_choice !== 'function' || typeof v.provider_command !== 'function' ||
      typeof v.tool_command !== 'function' || typeof v.thinking_rank !== 'function' ||
      typeof v.compact_command !== 'function' || typeof v.compact_focus_step !== 'function') {
    throw Error('Incomplete Vroom session module');
  }
  // Pass original UTF-16 units to V. Keep the focus as typed, apart
  // from Roam's whitespace trimming, even if the UI must reject it.
  function compact(text) {
    if (typeof text !== 'string' || text.length < 8) return null;
    const pair = i => (text.charCodeAt(i) << 16) | text.charCodeAt(i + 1);
    if (!v.compact_command(pair(0),pair(2),pair(4),pair(6),
        text.length === 8 ? -1 : text.charCodeAt(8))) return null;
    return {focus:text.slice(8).trim()};
  }
  function compactFocus(focus) {
    if (typeof focus !== 'string' || focus !== focus.trim()) return false;
    let bytes = 0;
    for (const scalar of focus) {
      bytes = v.compact_focus_step(bytes,scalar.codePointAt(0));
      if (bytes < 0) return false;
    }
    return true;
  }
  return Object.freeze({compact,compactFocus,choice:v.provider_choice,command:v.provider_command,tools:v.tool_command,
    thinking:v.thinking_rank,levels:Object.freeze(@LEVELS@)});
})();
