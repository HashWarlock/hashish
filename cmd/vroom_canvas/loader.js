'use strict';

// Only the embedded module can be instantiated here. No user-supplied code,
// dynamic JS, network imports, WASI, or application memory enter the engine.
globalThis.VroomPanes = (() => {
  const cells = new Int32Array(192 * 52);
  const canvas = {
    get: (r,c) => cells[r*52+c],
    set: (r,c,value) => { cells[r*52+c]=value; },
  };
  const bytes = Uint8Array.from(atob('@WASM@'), c => c.charCodeAt(0));
  const {exports:v} = new WebAssembly.Instance(new WebAssembly.Module(bytes), {canvas});
  const api = {cells,words:Object.freeze(@WORDS@),keys:Object.freeze(@KEYS@),
    mobileWords:Object.freeze(@MOBILE_WORDS@)};
  for (const name of ['pane_layout','divider_key','resize_ratio','clamp_ratio',
    'navigation_score','pane_minimum','pane_size_next','pane_command',
    'map_initial','map_bound','map_world','map_scale','map_origin','map_fit',
    'map_side','map_reach','map_drag','map_nudge','map_panel','map_gesture',
    'watch_answer','merge_answer','completion_notice','transcript_scroll','transcript_end','pane_scroll',
    'generation_deadline','generation_due','poll_number',
    'generation_timing','review_batch','review_anchor','review_evidence','review_shift','review_note',
    'key_available','pane_key','composer_key','composer_input','active_theme','pane_theme','next_theme',
    'panel_index','panel_swipe','mobile_key','mobile_command']) {
    if (typeof v[name] !== 'function') throw Error('Incomplete Vroom pane engine');
    api[name]=v[name];
  }
  return Object.freeze(api);
})();
