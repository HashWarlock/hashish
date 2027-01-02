'use strict';

globalThis.VroomTabControls = (() => {
  const bytes = Uint8Array.from(atob('@WASM@'), c=>c.charCodeAt(0));
  const {exports:v} = new WebAssembly.Instance(new WebAssembly.Module(bytes));
  // Translate V action numbers to the same host events as pane-commands.
  // Only the server's visible groups and neighbours are supplied here.
  function events(plan,pane,group,near,closable) {
    if (!group || plan<3 || plan>25) return [];
    const {tabs,paneGroup}=group;
    if (plan<=10) {
      const move=plan>=7;
      const other=near(['left','right','up','down'][plan-(move?7:3)]);
      if (!other) return [];
      return move?[{kind:'move',pane,paneGroup:other.paneGroup,before:null}]:
        [{kind:'focus',pane:other.active,by:'press'}];
    }
    if (plan<=12) return tabs.length<2?[]:
      [{kind:'split',pane,paneGroup,edge:plan===11?'right':'bottom'}];
    if (plan===13) return closable?[{kind:'close',closed:[pane]}]:[];
    if (plan===14) return [{kind:'zoom',pane:group.zoomed?null:pane}];
    const index=v.tab_target(plan,tabs.indexOf(pane),tabs.length);
    return index<0?[]:[{kind:'activate',pane:tabs[index]},{kind:'focus',pane:tabs[index],by:'tab'}];
  }
  return Object.freeze({events,dashboardKey:v.dashboard_key,key:v.tab_key, target:v.tab_target, drop:v.tab_drop, reply:v.tab_reply, share:v.tab_share});
})();
