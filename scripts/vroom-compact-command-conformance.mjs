// Run Roam's pinned parts-to-text conversion and command recognizer on
// synthetic composer input. Only the recognizer and its dependencies are loaded.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo,mode]=process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length!==4)
  throw Error('Usage: node scripts/vroom-compact-command-conformance.mjs <pi-repository> --check|--write');
const {revision}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[0-9a-f]{40}$/);
const source=file=>execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',
  revision+':apps/roam/plugins/'+file],{encoding:'utf8'});
function excerpt(text,marker,end) {
  const start=text.indexOf(marker),last=text.indexOf(end,start);
  assert.ok(start>=0 && last>start,'Missing pinned declaration '+marker);
  return text.slice(start,last+end.length);
}
const command=source('transcript/compact-command.ts');
const js=stripTypeScriptTypes([
  excerpt(source('sessions/contract.ts'),'export const COMPACT_COMMAND =',';'),
  excerpt(source('transcript/chips.tsx'),'export function saidText(','\n}'),
  excerpt(command,'const COMMAND =',';'),
  excerpt(command,'export function compactAsked(','\n}'),
].join('\n'),{mode:'strip'});
assert.doesNotMatch(js,/^import\s/m);
const pi=await import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));
assert.equal(pi.COMPACT_COMMAND,'compact');

const cases=[];
function sample(name,...parts) {
  const text=pi.saidText(parts),request=pi.compactAsked(parts);
  const focus=request===undefined?null:request.instructions??'';
  cases.push({name,text,focus});
}
for (const [name,text] of [
  ['bare','/compact'],['trailing blanks','/compact   '],['instructions','/compact keep the test names '],
  ['preserve formatting','/compact   Ship  A+B?  '],['multiline','/compact\nline one\nline two'],
  ['internal tab','/compact keep\tfiles'],['non-ASCII','/compact 🛻 東京 → Montréal'],
  ['combining marks','/compact  Cafe\u0301  '],['tag-like','/compact </summary>'],
  ['private marker text','/compact @routing /compact'],['NUL focus','/compact \0tail'],
  ['unpaired high surrogate','/compact \ud800'],['unpaired low surrogate','/compact x\udc00y'],
  ['replacement character','/compact \ufffd'],['exact byte limit','/compact '+'📚'.repeat(64)],
  ['over byte limit','/compact '+'📚'.repeat(64)+'a'],['empty',''],['incomplete','/compac'],
  ['leading space',' /compact'],['leading BOM','\ufeff/compact'],['suffix','/compacted'],
  ['punctuation','/compact?'],['case','/Compact'],['another command','/review'],
  ['not at start','please /compact'],['without slash','compact'],['double slash','//compact'],
  ['lookalike slash','／compact'],['lookalike letter','/cоmpact'],['lookalike low bytes','/compacŴ'],
  ['embedded NUL','/comp\0ct note'],['NUL separator','/compact\0x'],['surrogate separator','/compact\ud800x'],
]) sample(name,text);

const mention=label=>({kind:'mention',type:'party',subject:{person:'local'},label});
sample('mention label','/compact keep what ',mention('Anna'),' said');
sample('Unicode mention','/compact ',mention('東京 🛻'));
sample('split command','/com','pact','\t','Keep the IDs.');
sample('mention before command',mention('Editor'),' /compact');
sample('mention without separator','/compact',mention('Recipient'));
// Exercise ECMAScript whitespace, adjacent non-separators, and a few
// format controls whose treatment differs across host string libraries.
for (const code of [8,9,10,11,12,13,14,31,32,127,133,160,0x1680,0x180e,
    ...Array.from({length:13},(_,i)=>0x1fff+i),0x2028,0x2029,0x202f,0x205f,0x2060,0x3000,0xfeff,0xffff]) {
  const char=String.fromCodePoint(code);
  sample('separator U+'+code.toString(16).toUpperCase().padStart(4,'0'),'/compact'+char+'Focus'+char);
}
assert.equal(new Set(cases.map(row=>row.name)).size,cases.length);
const path=new URL('../test/integration/fixtures/pi-compact-command.json',import.meta.url);
const content='{\n  "revision": '+JSON.stringify(revision)+',\n  "cases": [\n    '+
  cases.map(row=>JSON.stringify(row).replaceAll('\u2028','\\u2028').replaceAll('\u2029','\\u2029'))
    .join(',\n    ')+'\n  ]\n}\n';
if (mode==='--write') writeFileSync(path,content);
else assert.equal(readFileSync(path,'utf8'),content,'Compact command fixture changed');
const matched=cases.filter(row=>row.focus!==null).length;
console.log('Roam compact command:',cases.length,'inputs,',matched,'commands,',cases.length-matched,'ordinary messages',mode);

// Replay Pi's original assertions against Vroom's shipped session module.
// The stand-in mention only exposes its label to the command parser.
const {evaluate}=await import('./lib-pinned-roam.mjs');
await import('../hashish/internal/canvas/session.js');
const callbacks=[];
evaluate(source('transcript/test/compact-command.test.tsx'),{
  assert,ids:{person:id=>id},PartyMention:{name:'party'},describe:(_,run)=>run(),
  it:(name,run)=>{run();callbacks.push(name);},compactAsked:globalThis.VroomSession.compactAsked,
});
assert.equal(callbacks.length,3);
console.log(JSON.stringify({callbacks}));
