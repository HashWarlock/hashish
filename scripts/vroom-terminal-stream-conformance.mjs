// Run the pinned keyboard with its real libghostty-vt encoder. Only the
// field, screen clock and local socket are stand-ins. No program runs.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {createHash} from 'node:crypto';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo,mode]=process.argv.slice(2);
if (!repo || !['--write','--check'].includes(mode) || process.argv.length!==4)
  throw Error('Usage: node scripts/vroom-terminal-stream-conformance.mjs <pi-repository> --check|--write');
const {revision,projects}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[a-f0-9]{40}$/);
const git=(...args)=>execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  maxBuffer:2*1024*1024,env:{...process.env,GIT_NO_LAZY_FETCH:'1'}
});
const root=revision+':apps/roam';
assert.equal(git('rev-parse','--verify',root).toString().trim(),projects['apps/roam'].tree);
const blob=file=>git('cat-file','blob',root+'/plugins/terminals/'+file);
const source=file=>blob(file+'.ts').toString('utf8');
async function load(text){
  const js=stripTypeScriptTypes(text,{mode:'strip'});
  assert.doesNotMatch(js,/\bimport\s*[(.'"]|^\s*import\s/m);
  return import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));
}
const hex=bytes=>Buffer.from(bytes??[]).toString('hex');
const {Ghostty}=await load(source('ghostty'));
const ghost=await Ghostty.load(blob('vendor/ghostty/ghostty-vt.wasm'));
const terminal=()=>ghost.terminal({cols:80,rows:24,scrollback:0});
const write=(t,s)=>t.write(new TextEncoder().encode(s));
const named=['ArrowUp','ArrowDown','ArrowLeft','ArrowRight','Home','End','Insert','Delete',
  'PageUp','PageDown','Enter','Backspace','Tab','Escape',...Array.from({length:24},(_,i)=>'F'+(i+1))];
const codeOf=key=>/^[a-z]$/i.test(key)?'Key'+key.toUpperCase():/^\d$/.test(key)?'Digit'+key:
  key===' '?'Space':key.length===1?'':key;
const encodeTable=[];
let combinations=0;
for (const app of [false,true]) {
  const t=terminal();
  if(app) write(t,'\x1b[?1h');
  for(const key of named.concat(app?[]:Array.from({length:95},(_,n)=>String.fromCharCode(n+32)))){
    const encodings=[];
    for(let mask=0;mask<8;mask++){
      const bytes=t.encodeKey({key,code:codeOf(key),shift:!!(mask&1),alt:!!(mask&2),ctrl:!!(mask&4)});
      encodings.push(hex(bytes));
      combinations++;
    }
    encodeTable.push({key,app,encodings});
  }
  t.free();
}

const keyboardSource=source('typed-change')+'\n'+source('keyboard-input')
  .replace(/^import .* from "\.\/typed-change.ts";$/m,'');
const events=[];
const down=(key,options={})=>({kind:'keydown',key,code:codeOf(key),...options});
const input=value=>({kind:'input',value});
const before=(input_type,start=0,end=start)=>({kind:'beforeinput',input_type,start,end});
const modifiers=(ctrl,alt=false)=>({kind:'modifiers',ctrl,alt});
const paste=(value,bracketed=false)=>({kind:'paste',value,bracketed});
const group=async(apple,steps)=>{
  const {KeyboardInput,document}=await load('const navigator={platform:"'+(apple?'MacIntel':'Win32')+'"};\n'+
    'export const document={activeElement:null};\n'+keyboardSource);
  const vt=terminal();
  const field=Object.assign(new EventTarget(),{value:'',selectionStart:0,selectionEnd:0});
  let held={},sent=[],taken=false;
  const handler=new KeyboardInput(field,{
    modifiers(){const m=held;held={};return m},
    encodeKey:k=>vt.encodeKey(k),encodePaste:text=>vt.encodePaste(text),
    send:b=>sent.push(hex(b)),takes:()=>taken
  });
  for(const e of [{kind:'focus'},...steps]){
    sent=[];
    taken=!!e.command;
    const {kind,key='',code='',value='',ctrl=false,alt=false,shift=false,meta=false}=e;
    write(vt,e.application?'\x1b[?1h':'\x1b[?1l');
    write(vt,e.bracketed?'\x1b[?2004h':'\x1b[?2004l');
    const event=Object.assign(new Event(kind,{cancelable:true}),{
      key,code,ctrlKey:ctrl,altKey:alt,shiftKey:shift,metaKey:meta,keyCode:e.key_code??0,
      isComposing:!!e.composing,inputType:e.input_type,clipboardData:{getData:()=>value}
    });
    if(['input','compositionend','caret'].includes(kind))field.value=value;
    field.selectionStart=e.start??field.value.length;
    field.selectionEnd=e.end??field.selectionStart;
    if(kind==='modifiers')held={ctrl,alt};
    else if(kind==='caret'){document.activeElement=e.focused?field:null;handler.caretMoved()}
    else if(kind==='key')handler.key({key,code,ctrl,alt,shift});
    else field.dispatchEvent(event);
    assert.ok(sent.length<=1);
    events.push({event:{...e,apple},data:sent.join(''),handled:event.defaultPrevented||kind==='key',units:field.value.length});
  }
  handler.stop();vt.free();
};
await group(false,[
  down('e'),input('echo teh'),input('echo the '),input('echo the 😀'),input('echo the '),
  input('echo the 🚲!'),{kind:'caret',focused:true,start:9,end:9,value:'echo the 🚲!'},
  down('ArrowRight'),down('Enter'),paste('echo test'),before('deleteContentBackward'),
  modifiers(true),down('Unidentified',{key_code:229}),before('insertLineBreak'),input('c'),
  before('deleteContentBackward',1),input(''),before('historyUndo'),before('historyRedo'),
  before('insertParagraph'),input('ab\r\ncd\n'),modifiers(true),down('Control'),input('c'),
  modifiers(false,true),input('7'),modifiers(true),input('ls'),down('k',{ctrl:true,command:true}),
  down('K',{ctrl:true,shift:true,command:true}),down('R',{ctrl:true,shift:true}),
  down('C',{ctrl:true,shift:true}),down('V',{ctrl:true,shift:true}),down('a',{meta:true}),
  down('Dead'),down('Enter',{composing:true}),down('Enter',{key_code:229}),
  {kind:'compositionstart'},input('に'),input('日本'),{kind:'compositionend',value:'日本'},
  {kind:'caret',value:'日本',focused:true,start:0,end:1},down('End',{application:true}),
  input('x'.repeat(500)),input('x'.repeat(501)),input('status'),down('Backspace'),input('!'),
  {kind:'key',key:'ArrowUp',code:'ArrowUp',application:true},{kind:'key',key:'Tab',code:'Tab',shift:true},
  paste('α\r\nβ\n'),paste('α\r\nβ\n',true),
  paste(String.fromCharCode(...Array.from({length:32},(_,i)=>i))+'\x7f'),
  paste('\x1b[201~hello\tthere',true),down('unknown'),input('done'),down('Enter')
]);
await group(true,[down('å',{alt:true,code:'KeyA'}),input('å'),down('ArrowLeft',{alt:true}),down('Enter')]);

const {OutputPump,step}=await load([
  'let callbacks=[],now=0;',
  'const performance={now:()=>now};',
  'const requestAnimationFrame=f=>callbacks.push(f);',
  'const cancelAnimationFrame=()=>{callbacks=[]};',
  'export function step(cost){const copy=callbacks;callbacks=[];for(const f of copy)f();now+=cost}',
  source('output-pump')
].join('\n'));
let cost=0,ready=false;
const applied=[],frames=[];
const digest=createHash('sha256');
const pump=new OutputPump({
  ready:()=>ready,
  apply:msg=>{
    if(msg.kind==='bytes')digest.update(msg.bytes);
    applied.push([msg.kind,msg.cols??0,msg.rows??0,msg.bytes?.length??0].join('/'));
    step(cost);
  },
  parsed:n=>frames.push(n)
});
const packet=(size,offset)=>Uint8Array.from({length:size},(_,i)=>(offset+i*29)&255);
const packets=[
  {kind:'snapshot',cols:80,rows:24,size:3*65536+1},
  {kind:'bytes',size:65536*4+23},
  {kind:'size',cols:124,rows:32,size:0},
  {kind:'bytes',size:17},
  {kind:'bytes',size:0},
  {kind:'size',cols:42,rows:18,size:0},
  {kind:'bytes',size:3}
];
for (const [i,p] of packets.entries()){
  pump.push(p.kind==='size'?p:{...p,bytes:packet(p.size,i)});
}
step(0);
assert.equal(applied.length,0);
ready=true;
pump.resume();
const costs=[8,3,5,8,8,2,0];
for(const ms of costs){cost=ms;step(0)}
assert.equal(frames.reduce((a,b)=>a+b,0),packets.reduce((n,p)=>n+p.size,0));
assert.equal(applied.at(-1),'bytes/0/0/3');
const pumpFixture={packets,costs:costs.slice(0,frames.length),applied,frames,digest:digest.digest('hex')};

// Feed valid, already-typed acknowledgements to the pinned viewer. The
// adapter stands in for the Roam schema and the socket's message loop.
const viewerSrc=source('viewer');
const protocol=source('socket-protocol');
const constants=protocol.match(/^export const (?:OUTPUT_WINDOW|PING_MS|CLOSE_\w+) = .*;$/gm);
assert.ok(constants?.length>=5);
const {Viewer}=await load([...constants,
  'const ViewerMessage={},checkValue=()=>undefined;',
  viewerSrc.slice(viewerSrc.indexOf('const MAX_BACKLOG'))].join('\n'));
const windows=[];
for(const access of ['read','use']){
  let snapshotSize=300000,receive,inputs=0;
  const output=[];
  const socket={readyState:1,OPEN:1,bufferedAmount:0,on:(_,fn)=>receive=fn,once(){},
    send:b=>{if(typeof b!=='string')output.push(b.length)},close(){}};
  const term={row:{run:{kind:'running'}},addViewer(){},removeViewer(){},input:()=>inputs++,
    vt:{cols:80,rows:24,snapshot:()=>new Uint8Array(snapshotSize)}};
  const viewer=new Viewer(socket,term,access);
  const actions=[];
  try{
    viewer.start();
    receive(new Uint8Array([65]),true);
    const ack=bytes=>receive(new TextEncoder().encode(JSON.stringify({type:'ack',bytes})),false);
    for(const [kind,n] of [['output',262144],['output',1],['output',64],['ack',300000],
      ['ack',196608],['output',64],['ack',1],['output',128],['ack',900000],
      ['output',262145],['output',1],['ack',200000],['output',2],['ack',999999]]){
      const at=output.length;
      snapshotSize=111;
      if(kind==='output')viewer.output(new Uint8Array(n));
      else ack(n);
      actions.push({kind,n,delivered:output.length!==at?output.at(-1):-1});
    }
    windows.push({access,inputs,actions});
  }finally{viewer.stop()}
}
const fixture={revision,combinations,keys:encodeTable,events,pump:pumpFixture,windows};
const path=new URL('../hashish/internal/roomterminal/testdata/stream.json',import.meta.url);
const json=JSON.stringify(fixture,null,2)+'\n';
if(mode==='--write')writeFileSync(path,json);
else assert.equal(readFileSync(path,'utf8'),json);
console.log('Pi terminal',combinations,'key combinations,',events.length,'field events,',frames.length,'parse frames,',windows.length,'viewers');
