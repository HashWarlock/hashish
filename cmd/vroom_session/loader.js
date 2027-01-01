'use strict';

// Session choices have no imports, host callbacks or access to room data.
globalThis.VroomSession = (() => {
  const bytes = Uint8Array.from(atob('@WASM@'),c => c.charCodeAt(0));
  const {exports:v} = new WebAssembly.Instance(new WebAssembly.Module(bytes));
  if (typeof v.retry_checkpoint_delay !== 'function' ||
      typeof v.provider_choice !== 'function' || typeof v.provider_command !== 'function' ||
      typeof v.tool_command !== 'function' || typeof v.thinking_rank !== 'function' ||
      typeof v.compact_command !== 'function' || typeof v.compact_focus_step !== 'function' ||
      typeof v.follow_probe !== 'function' || typeof v.follow_reply !== 'function') {
    throw Error('Incomplete Vroom session module');
  }
  // Wasm i32 arguments silently truncate fractions and wrap large integers.
  function retryWait(backoff,cap,hint,present,transient) {
    if (![backoff,cap].every(n=>Number.isInteger(n) && n>=1 && n<=600000) ||
        !Number.isSafeInteger(hint) || typeof present!=='boolean' || typeof transient!=='boolean') return 0;
    return v.retry_checkpoint_delay(backoff,cap,BigInt(hint),present,transient);
  }
  function follow_probe(enabled,visible,blocked,authorized,inFlight) {
    if (![enabled,visible,blocked,authorized,inFlight].every(flag => typeof flag === 'boolean')) return 0;
    return v.follow_probe(enabled,visible,blocked,authorized,inFlight);
  }
  function follow_reply(valid,since,count,revision) {
    if (typeof valid !== 'boolean' || ![since,count,revision].every(n =>
        Number.isInteger(n) && n >= -2147483648 && n <= 2147483647)) return -1;
    return v.follow_reply(valid,since,count,revision);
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
  // Flatten authorized mention labels only. Subjects and expansion data
  // stay out of the requested instructions. Validation on send is separate.
  function compactAsked(parts) {
    if (!Array.isArray(parts)) return;
    const said = [];
    for (const item of parts) {
      if (typeof item === 'string') said.push(item);
      else if (item?.kind === 'mention' && typeof item.label === 'string') said.push('@'+item.label);
      else return;
    }
    const request = compact(said.join(''));
    if (request) return request.focus ? {instructions:request.focus} : {};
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
  return Object.freeze({compact,compactAsked,compactFocus,retryWait,follow_probe,follow_reply,choice:v.provider_choice,command:v.provider_command,tools:v.tool_command,
    thinking:v.thinking_rank,levels:Object.freeze(@LEVELS@)});
})();
