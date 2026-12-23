import assert from 'node:assert/strict';
import test from 'node:test';

await import('../../hashish/internal/canvas/tiling.js');
const engine = globalThis.VroomPanes;

// Load the same browser adapter that handles submitted text and dictation.
// Only the DOM effects are replaced. The generated WebAssembly runs normally.
const previous = globalThis.window;
globalThis.window = { VroomPanes: engine };
let command;
try {
  await import('../../hashish/internal/canvas/dashboard.js');
  command = window.VroomDashboard.prototype.command;
} finally {
  if (previous === undefined) delete globalThis.window;
  else globalThis.window = previous;
}

const current = {id:'product:dispatch',title:'Dispatch',subtitle:'Product'};
const room = {id:'room:dispatch:1',title:'Delivery review',subtitle:'Dispatch'};
const hidden = {id:'metric:dispatch:tools',title:'Outils café',subtitle:'Dispatch'};
const catalog = [current,room,hidden];
const hint = 'Try “summary”, “add tile”, “move left” or “help”.';
const ambiguous = 'Several tiles match. Choose one in the tile library.';

function check(text, expected, options={}) {
  const calls = [];
  const ui = {
    state:{tiles:[current,room]},tile:current,selected:current.id,
    catalog:new Map(catalog.map(t=>[t.id,t])),zoomed:false,tiled:true,
    summary:t=>'summary '+t.id,
    step(direction,move) { calls.push(['step',direction,move]);return true; },
    select(id) { calls.push(['select',id]);this.selected=id; },
    ...options,
  };
  for (const name of ['say','toggleChat','help','library','remove','undo','reset','layout',
    'zoom','balance','theme','themePicker','inspect','shiftDivider','resize','split','reveal','add']) {
    ui[name] = (...args)=>calls.push([name,...args]);
  }
  command.call(ui,text);
  assert.deepEqual(calls,[['toggleChat',true],['say',text,'user'],...expected],text);
}

test('command boundary rejects malformed token windows and state',()=>{
  for (const args of [
    [0,0,0,0,0,0,0],[301,0,0,0,0,0,1],[-1,0,0,0,0,0,1],
    [1,1,0,0,1,2,1],[1,1,0,0,1,0,-1],[1,1,1,0,1,0,1],
    [2,1,1,0,2,0,1],[3,1,1,1,2,0,1],[4,1,0,-1,1,0,1],[4,1,0,0,255,0,1],
  ]) assert.equal(engine.pane_command(...args),0);
  // A bare catalog name is distinct from an invalid command.
  assert.notEqual(engine.pane_command(1,0,0,0,0,0,1),0);
});

test('simple commands, aliases, layout and zoom honor the current view',()=>{
  for (const [name,phrases] of [
    ['help',['help','shortcuts','  /HELP?!  ']],['library',['add','add tile','library']],
    ['remove',['remove','remove tile']],['undo',['undo']],['reset',['reset layout']],
    ['balance',['balance','balance panes']],['zoom',['zoom','zoom tile','zoom in']],
    ['themePicker',['theme']],['inspect',['details','open']],
  ]) for (const phrase of phrases) check(phrase,[[name]]);
  check('panes',[['layout',true]]);
  check('grid',[['layout',false]]);
  check('zoom out',[['zoom']],{zoomed:true});
  check('zoom out',[['say',hint]]);
  check('zoom in',[['say',hint]],{zoomed:true});
  for (const phrase of ['summary','what’s here',"what's here",'what is here','status','explain']) {
    check(phrase,[['say','summary '+current.id]]);
    check(phrase,[['say',hint]],{tile:null,selected:null});
  }
});

test('theme, size, motion and divider phrases keep distinct actions',()=>{
  for (const prefix of ['theme','set theme','switch to']) check(prefix+' system grove',[['theme','system-grove']]);
  for (const theme of ['paper','grove','midnight','system','system-grove']) {
    for (const prefix of ['theme','set theme','switch to']) {
      for (const suffix of ['',' theme']) check(prefix+' '+theme+suffix,[['theme',theme]]);
    }
  }
  for (const size of ['small','wide','large']) {
    for (const prefix of ['','size ','size tile ','resize ','resize tile ','make ','make tile ']) {
      check(prefix+size,[['resize',size]]);
    }
    check(size,[['say',hint]],{tile:null,selected:null});
    check(size,[['resize',size],['say','Dispatch is '+size+'.']],{tiled:false});
    check(size,[['resize',size]],{tiled:false,zoomed:true});
  }
  for (const direction of ['left','right','up','down']) {
    check('resize '+direction,[['shiftDivider',direction]]);
    for (const prefix of ['','go ','go tile ','move ','move tile ','select ','select tile ']) {
      check(prefix+direction,[['step',direction,prefix.startsWith('move')],['say','Dispatch selected.']]);
    }
  }
  check('move left',[],{step:()=>false});
});

test('split commands resolve one unselected tile by title or ID or open the library',()=>{
  for (const [direction,axis] of [['right','x'],['down','y']]) {
    const prefix='split '+direction;
    for (const suffix of ['',' with Dispatch',' missing']) check(prefix+suffix,[['library',axis]]);
    for (const suffix of [' Delivery review',' with delivery review',' WITH room:dispatch:1']) {
      check(prefix+suffix,[['split',axis,room]]);
    }
  }
  const duplicate={...room,id:'room:returns:1',subtitle:'Returns'};
  const choices={catalog:new Map([...catalog,duplicate].map(t=>[t.id,t]))};
  check('split down with delivery review',[['library','y']],choices);
  check('show delivery review',[['say',ambiguous]],choices);
  check('pin delivery review',[['say',ambiguous]],choices);
});

test('catalog questions preserve full names and inspect only a visible matching tile',()=>{
  const show=[['select',room.id],['reveal'],['say','summary '+room.id]];
  for (const prefix of ['why is ','tell me about ','what is ','explain ','show ','select ']) {
    for (const suffix of ['',' blocked']) check(prefix+'delivery review'+suffix,show);
  }
  check('Delivery review',show);
  check('/show\t  Dispatch  delivery review?  ',show);
  check('open '+room.id,[...show,['inspect']]);
  check('open Outils Cafe\u0301',[['say','summary '+hidden.id]]);
  check('add '+hidden.id,[['add',hidden]]);
  check('pin dispatch outils café blocked',[['add',hidden]]);
  const named={id:'room:blocked',title:'Blocked',subtitle:'Dispatch'};
  const blocked={catalog:new Map([[named.id,named]])};
  check('pin blocked',[['add',named]],blocked);
  check('add blocked blocked',[['add',named]],blocked);
  for (const invalid of ['','/','select','split left','split up','theme purple','set theme paper layout',
    'go tile','reset','why is','show unknown','move up now','__proto__','constructor','undo then remove']) {
    check(invalid,[['say',hint]]);
  }
});
