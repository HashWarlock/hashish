// Record the operations and outcomes exercised by the pinned coding area
// assertions. Only group IDs and the IDs of synthetic things come from here.
import assert from 'node:assert/strict';
import {evaluate,source,save} from './lib-pinned-roam.mjs';

let fresh=0;
const crypto={getRandomValues(words){words[1]=++fresh;return words}};
const tree=evaluate(source('plugins/layout/tree.ts'),{crypto},
  '{activatePane,applyPaneEdit,closePanes,groupOf,groupsOf,keepPane,keepPanes,markPending,'+
  'openPane,openPending,panesOf,paneTree,parsePaneTree,splitPane}');
const area=evaluate(source('plugins/coding/area-grid.ts'),{
  ...tree,codingWeb:{pageSlot:(_,options)=>options},
},'{FRESH_AREA,TRANSCRIPT,TRANSCRIPT_ABOVE_SHARE,TRANSCRIPT_SHARE,arranged,closeViews,'+
  'openView,paneOfView,parseAreaGrid,seen,withFocused,withPiece}');

const grids=[],ids=new Map(),steps=[],cases=[];
function record(value) {
  if (value===undefined) return -1;
  const key=JSON.stringify(value);
  if (!ids.has(key)) {
    ids.set(key,grids.length);
    grids.push(JSON.parse(key));
  }
  return ids.get(key);
}
function trace(before,command,apply) {
  const input=record(before);
  const result=apply();
  const after=command.kind==='close' ? result.grid : result;
  steps.push({input,command,output:record(after),focus:result?.focus??'',
    fresh:'g-'+fresh.toString(16).padStart(16,'0'),same:result===before});
  return result;
}
const replay={
  ...area,
  openView:(grid,view,options)=>trace(grid,{kind:'open',view,...options},()=>area.openView(grid,view,options)),
  arranged:(grid,edit)=>trace(grid,{kind:'arrange',edit},()=>area.arranged(grid,edit)),
  closeViews:(grid,closed,focused)=>trace(grid,{kind:'close',closed,focused},()=>area.closeViews(grid,closed,focused)),
  withFocused:(grid,focus,placement)=>trace(grid,{kind:'focus',...('view' in focus?{view:focus.view}:{}),placement},
    ()=>area.withFocused(grid,focus,placement)),
  seen:(grid,pane)=>trace(grid,{kind:'seen',pane},()=>area.seen(grid,pane)),
  withPiece:(grid,pane,piece)=>trace(grid,{kind:'piece',pane,piece},()=>area.withPiece(grid,pane,piece)),
  parseAreaGrid:value=>trace(value,{kind:'parse'},()=>area.parseAreaGrid(value)),
};
record(area.FRESH_AREA);
evaluate(source('plugins/coding/test/area-grid.test.ts'),{
  ...tree,...replay,assert,ids:{thing:name=>name},
  describe:(_,run)=>run(),it:(name,run)=>{
    const start=steps.length;
    assert.equal(run(),undefined);
    cases.push({name,start,count:steps.length-start});
  },
});
assert.equal(cases.length,33);
const pinned=steps.length;
// Include host actions absent from the unit callbacks, with their own
// expected results from the same upstream functions.
const view={kind:'part',part:'files',tabs:'one',piece:['a']};
const id=area.paneOfView(view);
const grid=replay.openView(area.FRESH_AREA,view,{focus:false});
const seen=replay.seen(grid,id);
replay.seen(seen,id);
replay.withPiece(seen,id,['a']);
replay.withPiece(seen,id,['b','a/b']);
replay.withPiece(seen,'missing',['ignored']);
for (const piece of [['a/b'],['a','b'],['∆','!()*','%','?','#','a b']])
  replay.openView(grid,{...view,part:'file',tabs:'each',piece},{focus:true,placement:'grouped'});
save('internal/dashboard/testdata/pi-coding-area.json',{cases,pinned,steps,grids});
console.log(cases.length,'pinned coding area callbacks,',pinned,'steps,',steps.length-pinned,'supplemental steps,',grids.length,'states');
