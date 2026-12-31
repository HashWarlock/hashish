// Pinned Pi terminal text, transcript cards and side commands. Turn the
// selected messages into inert templates. V never evaluates catalog code.
// Pi sources are MIT licensed. See docs/vroom/PI-LICENSE.
import {terminalTrace} from './lib-terminal-trace.mjs';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {source,evaluate,save} from './lib-pinned-roam.mjs';
import {source as fragment,renderCases} from './lib-pinned-react.mjs';

const file=name=>'plugins/terminals/'+name;
const english=source(file('messages.ts'));
const languages=['en','de','es','fr','ja','ko','zh-Hans','zh-Hant'];
const args={},tables={},examples=[];
const spacingSource=l=>source('plugins/translations/catalogs/'+l+'/spacing.ts');
const edges={};
for(const locale of ['zh-Hans','zh-Hant']){
const spacing=evaluate(spacingSource(locale),{},'({afterHan,spaced})');
const latin=edges[locale]=[];
for(let i=0;i<65536;i++){
  const c=String.fromCharCode(i);
  if(spacing.afterHan(c)===c)continue;
  if(latin.length&&latin.at(-1)===i-1)latin[latin.length-1]=i;
  else latin.push(i,i);
}
}
const make=(locale,formatNumber,template=false)=>{
  if(locale==='en')return evaluate(english,{terminalsPlugin:{messages:v=>v},formatNumber},'messages.en');
  const rules=!locale.startsWith('zh-')?{}:template?{afterHan:()=>'{a}',spaced:()=>'{b}'}:
    evaluate(spacingSource(locale),{},'({afterHan,spaced})');
  const catalog=evaluate(source('plugins/translations/catalogs/'+locale+'/terminals.ts'),{formatNumber,...rules},'catalog');
  assert.equal(catalog.namespace,'pi.terminals');
  assert.equal(catalog.locale,locale);
  return catalog.messages;
};
const calls=make('en',String);
for(const [key,entry] of Object.entries(calls)){
  if(typeof entry==='string'){args[key]='';continue}
  if(key==='cardTerminals'){args[key]='np';continue}
  const types=english.match(new RegExp('\\b'+key+': \\(([^)]*)\\) =>'))[1];
  args[key]=types.split(',').map(t=>t.endsWith(': number')?'n':'s').join('');
  assert.equal(entry.length,args[key].length);
}
for(const locale of languages){
  const tokens=make(locale,()=>'{0}',true);
  const texts=make(locale,new Intl.NumberFormat(locale).format);
  const status=source(locale==='en'?'plugins/transcript/messages.ts':'plugins/translations/catalogs/'+locale+'/transcript.ts');
  const table={statusError:JSON.parse(status.match(/statusError: ("[^"]+")/)[1])};
  for(const [key,signature] of Object.entries(args)){
    const entry=tokens[key]??calls[key],reference=texts[key]??calls[key];
    if(key==='cardTerminals'){
      for(const place of ['first','later']){
        for(const n of [0,1,2])table[key+'.'+place+'.'+n]=entry(n,place);
        for(const n of [0,1,2,1234,1234567])
          examples.push({locale,key,values:[String(n),place],text:reference(n,place)});
      }
    }else{
      const input=Array.from(signature,(k,i)=>k==='n'?7:'Build '+i+' {1} <a> 界');
      table[key]=signature?entry(...input.map((_,i)=>'{'+i+'}')):entry;
      assert.equal(typeof table[key],'string');
      if(table[key].includes('{a}')||table[key].includes('{b}')){
        assert.equal(signature,'s');
        for(const value of ['Build1','名前','é2', '3号','', '🛠','٤'])
          examples.push({locale,key,values:[value],text:reference(value)});
      }
      examples.push({locale,key,values:input.map(String),text:signature?reference(...input):reference});
    }
  }
  tables[locale]=table;
}
save('internal/roomterminal/terminal_text.json',{args:{...args,statusError:''},edges,tables});
console.log('PASS',languages.length,'languages,',Object.keys(args).length,'terminal messages,',examples.length,'rendered examples');

const views=terminalTrace('UI');
const local=readFileSync(new URL('../hashish/internal/canvas/terminal.js',import.meta.url),'utf8');
const term=(name,start,end)=>fragment(file(name),start,end);
const harness=[
  local,
  'const terminalCSS='+JSON.stringify(readFileSync(new URL('../hashish/internal/canvas/terminal.css',import.meta.url),'utf8'))+';',
  'const en='+JSON.stringify(tables.en)+';',
  'const views='+JSON.stringify(views).replaceAll('<','\\u003c')+';',
  term('contract.ts','export const TerminalId =','/** The terminal tools'),
  term('tool-names.ts','export const TERMINAL_TOOLS'),
  term('call-line.ts','export type LineOf'),
  term('tool-cards.tsx','export function terminalToolCards'),
  term('commands.ts','export const PasteInTerminal'),
  term('pane-controls.ts','export const DEFAULT_SIZE','/**'),
  term('side-commands.tsx','const NO_READ'),
  fragment('src/api/v1/shared/full-paths.ts','const POSIX_PATHS','export function pathSegments'),
  term('location-words.ts','export function folderWords','export function useHome'),
  term('machine-terminals-part.tsx','const READ =')
].join('\n');
const {cards,menus,panels}=await renderCases('pi-terminal-ui.tsx',harness);
assert.ok(cards.length>=20 && menus.length>=6 && panels.length>=4);
assert.ok(cards.some(c=>c.expected.label==='Open Terminal 3'));
assert.ok(menus.some(m=>m.expected[1]?.key==='mod+shift+t'));
assert.ok(panels.some(p=>p.expected.items.find(r=>r.label==="a session you can't see"&&!r.session)));
save('internal/roomterminal/testdata/pi-terminal-ui.json',{examples,cards,menus,panels});
console.log('PASS Pi React',cards.length,'card cases,',menus.length,'command scopes,',panels.length,'machine lists,',
  views?'V DOM focus, Escape, consent and scoped keys':'pinned reference');
