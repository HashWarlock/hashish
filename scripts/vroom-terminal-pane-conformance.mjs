// Compare actual pinned React components, command scope and keyboard
// against the V pane. Network and program I/O are synthetic in both.
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {renderCases,source} from './lib-pinned-react.mjs';
import {save} from './lib-pinned-roam.mjs';
import {blob,source as vt,load,hex} from './vroom-terminal-reference.mjs';
import {terminalTrace} from './lib-terminal-trace.mjs';

const local=name=>readFileSync(new URL('../hashish/internal/canvas/'+name,import.meta.url),'utf8');
const part=(name,start,end)=>source('plugins/terminals/'+name,start,end);
const trace=terminalTrace('PANE');
const keyScope=source('src/api/v1/web/key-dispatch.ts','const LETTER_PLACE','/** Why ');
// Exercise Pi's actual Win32 keyboard path with its pinned WASM.
const {isControlKey}=await load(keyScope+'\nexport {isControlKey};');
const {Ghostty}=await load(vt('ghostty'));
const ghost=await Ghostty.load(blob('vendor/ghostty/ghostty-vt.wasm'));
const terminal=ghost.terminal({cols:80,rows:24,scrollback:0});
const {KeyboardInput}=await load('const navigator={platform:"Win32"};\n'+
  'export const document={activeElement:null};\n'+vt('typed-change')+'\n'+
  vt('keyboard-input').replace(/^import .* from "\.\/typed-change.ts";$/m,''));
const field=Object.assign(new EventTarget(),{value:'',selectionStart:0,selectionEnd:0});
let bytes='',taken=false;
const handler=new KeyboardInput(field,{modifiers:()=>({}),encodeKey:k=>terminal.encodeKey(k),
  encodePaste:s=>terminal.encodePaste(s),send:b=>bytes+=hex(b),takes:()=>taken});
const shortcuts=[];
for(const [key,code,command=true,shift=false,alt=false,meta=false] of [
  ['k','KeyK'],['r','KeyR',false],['=','Equal'],['c','KeyC'],['C','KeyC',true,true],
  ['_','Minus',true,true],['@','Digit2',true,true],['^','Digit6',true,true],
  ['[','BracketLeft'],[']','BracketRight'],['\\','Backslash'],['/','Slash'],[' ','Space'],
  ...[...'!@#$%^&*()'].flatMap((key,index)=>[false,true].map(alt=>[key,'Digit'+((index+1)%10),false,true,alt])),
  ['k','KeyK',true,false,true],['k','KeyK',true,false,false,true],['a','KeyA',true,true]
]){
  const event=Object.assign(new Event('keydown',{cancelable:true}),{
    key,code,ctrlKey:true,metaKey:meta,altKey:alt,shiftKey:shift,keyCode:0,isComposing:false
  });
  const keep=isControlKey(event);
  taken=command&&!keep;
  bytes='';
  field.dispatchEvent(event);
  shortcuts.push({event:{kind:'keydown',key,code,ctrl:true,meta,alt,shift,command},keep,handled:event.defaultPrevented,data:bytes});
}
handler.stop(); terminal.free();
assert.deepEqual(shortcuts.slice(0,3).map(s=>s.data),['0b','12','']);
const fragment=[
  part('messages.ts','export const messages'),
  part('pane-controls.ts','export function accessTo'),
  part('terminal-mark.tsx','export function useTerminalNames'),
  part('terminal-footer.tsx','export function TerminalFooter'),
  part('terminal-list.tsx','export function TerminalList'),
  part('terminal-switcher.tsx','export function Switcher'),
  part('terminal-view.tsx','export const TerminalView','/** The terminal\'s own commands'),
  part('terminals-pane.tsx','const Pane = memo'),
  local('terminal.js'),
  'const layout='+JSON.stringify(local('terminal.css'))+';',
  'const playback='+JSON.stringify(trace).replaceAll('<','\\u003c')+';',
].join('\n');
const {cases,activity}=await renderCases('pi-terminal-pane.tsx',fragment);
assert.equal(cases.length,14);
assert.ok(cases.some(c=>c.expected.watching==='Watching only'));
assert.ok(cases.some(c=>c.expected.note!=='' && c.expected.shown));
assert.equal(cases.filter(c=>c.expected.keys).length,1);
assert.equal(cases.filter(c=>c.expected.again).length,1);
assert.ok(cases.some(c=>c.expected.status==='Exited with code 7'));
save('internal/roomterminal/testdata/pi-terminal-pane.json',{cases,shortcuts});
console.log('PASS',cases.length,'pinned React panes,',shortcuts.length,'scoped keys,',activity);
