// Replay Roam's terminal key aliases and Pi's separate SelectList component.
// The pinned browser code receives plain synthetic keyboard events. Rendering,
// terminal drivers and plugins are never started.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync, writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo,mode] = process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length !== 4)
  throw Error('Usage: node scripts/vroom-navigation-conformance.mjs <pi-repository> --check|--write');
const {revision} = JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[a-f0-9]{40}$/);
function pinned(path) {
  return execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',revision+':'+path],{encoding:'utf8'});
}
function load(source) {
  const js = stripTypeScriptTypes(source,{mode:'strip'});
  // No unpinned Pi imports, local module resolution or dependency installation.
  assert.doesNotMatch(js,/^import\s/m);
  return import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));
}
const {tmuxKey} = await load(pinned('apps/roam/plugins/terminals/keys.ts'));
const {pressedOf} = await load(pinned('apps/roam/src/api/v1/web/key-events.ts'));
const aliases = [];
for (const key of ['Up','Down','PgUp','PgDn','PPage','NPage','PageUp','PageDown',
  'Home','End','Enter','Escape','C-[','^[','C-c','C-C','^c','^C']) {
  const {key:label,code,ctrl=false,alt=false,shift=false} = tmuxKey(key);
  const event = pressedOf({key:label,code,ctrlKey:ctrl,altKey:alt,shiftKey:shift,metaKey:false});
  assert.ok(event.name && !event.shift && !event.alt && !event.meta);
  aliases.push({key,expected:(event.ctrl ? 'ctrl+' : '') + event.name.toLowerCase()});
}

// The picker only calls the width helpers when rendering. Exercise its actual
// keyboard manager, defaults, input handlers, selection and viewport calculation.
const bindings = pinned('packages/tui/src/keybindings.ts');
const picker = pinned('packages/tui/src/components/select-list.ts');
assert.match(bindings,/^import \{ type KeyId, matchesKey \} from "\.\/keys\.ts";/);
assert.ok(picker.includes('const DEFAULT_PRIMARY_COLUMN_WIDTH'));
const pi = await load([
  pinned('packages/tui/src/keys.ts'),
  bindings.slice(bindings.indexOf('\n')),
  picker.slice(picker.indexOf('const DEFAULT_PRIMARY_COLUMN_WIDTH')),
  'export { LEGACY_KEY_SEQUENCES };',
].join('\n'));
const sequences = [];
const all = ['up','down','pageUp','pageDown','home','end','enter','escape','ctrl+c'];
const legacy = {...pi.LEGACY_KEY_SEQUENCES,enter:['\r','\n','\x1bOM'],escape:['\x1b'],'ctrl+c':['\x03']};
const hex = key => Buffer.from(key).toString('hex');
for (const name of all) for (const key of legacy[name]) {
  const actual = all.filter(candidate => pi.matchesKey(key,candidate));
  assert.deepEqual(actual,[name]);
  sequences.push({input:hex(key),expected:actual[0].toLowerCase()});
}

const cases = [];
const inputs = [...sequences.filter(k => k.expected!=='home' && k.expected!=='end')
  .map(k => Buffer.from(k.input,'hex').toString()),'','x','\x1b[D','\x1b[1;2B','\x1b[','\r\r'];
for (const [count,height,index] of [
  [0,1,0],[0,7,-1],[1,1,0],[1,10,2],[2,1,-1],[2,1,1],[4,8,2],[6,6,5],
  [15,3,0],[15,3,1],[15,3,8],[15,3,13],[15,3,14],[19,4,7],[19,4,18],[20,19,17],
  [21,20,20],[32,2,30],[59,17,99],[71,7,47],[199,120,54],
]) {
  const rows = Array.from({length:count},(_,n) => ({value:String(n),label:String(n)}));
  for (const key of inputs) {
    const list = new pi.SelectList(rows,height,{});
    list.setSelectedIndex(index);
    let selected, back = false;
    list.onSelect = item => { selected = item; };
    list.onCancel = () => { back = true; };
    list.handleInput(key);
    const current = list.getSelectedItem();
    if (selected) assert.equal(current,selected);
    const {startIndex:start,endIndex:end} = list.getVisibleRange();
    // Compare the visible selection. Empty lists return null regardless of
    // the private cursor the picker advances on an arrow.
    const expected = {index:current ? Number(current.value) : 0,start,end,activate:!!selected,back};
    cases.push({count,height,index,input:hex(key),expected});
  }
}
const path = new URL('../hashish/internal/roomterminal/testdata/pi-navigation.json',import.meta.url);
const rows = values => values.map(row => JSON.stringify(row)).join(',\n    ');
const content = [
  '{',
  '  "revision": '+JSON.stringify(revision)+',',
  '  "aliases": [\n    '+rows(aliases)+'\n  ],',
  '  "sequences": [\n    '+rows(sequences)+'\n  ],',
  '  "cases": [\n    '+rows(cases)+'\n  ]',
  '}',
  '',
].join('\n');
if (mode === '--write') writeFileSync(path,content);
else assert.equal(readFileSync(path,'utf8'),content,'Pi navigation fixture changed');
console.log('Roam key aliases:',aliases.length,'Pi terminal sequences:',sequences.length,
  'selection transitions:',cases.length, mode);
