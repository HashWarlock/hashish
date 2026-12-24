'use strict';

// Session choices have no imports, host callbacks or access to room data.
globalThis.VroomSession = (() => {
  const bytes = Uint8Array.from(atob('@WASM@'),c => c.charCodeAt(0));
  const {exports:v} = new WebAssembly.Instance(new WebAssembly.Module(bytes));
  if (typeof v.provider_choice !== 'function' || typeof v.provider_command !== 'function' ||
      typeof v.tool_command !== 'function' || typeof v.thinking_rank !== 'function') {
    throw Error('Incomplete Vroom session module');
  }
  return Object.freeze({choice:v.provider_choice,command:v.provider_command,tools:v.tool_command,
    thinking:v.thinking_rank,levels:Object.freeze(@LEVELS@)});
})();
