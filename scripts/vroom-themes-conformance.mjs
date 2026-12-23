// Run the pure theme functions and input palettes from pinned Chord blobs.
// Neither the registry host nor Vitest is needed.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { readFileSync, writeFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';

const [repo, mode] = process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length !== 4)
  throw Error('Usage: node scripts/vroom-themes-conformance.mjs <pi-repository> --check|--write');
const { revision } = JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[0-9a-f]{40}$/);
function blob(path) {
  return execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',
    revision + ':packages/chord/' + path],{encoding:'utf8'});
}
function excerpt(source, from, until) {
  const start = source.indexOf(from);
  const end = until ? source.indexOf(until,start) : source.length;
  assert.ok(start >= 0 && end > start,'Missing pinned source for ' + from);
  return source.slice(start,end);
}
const source = blob('src/surfaces/themes.ts');
const examples = blob('test/surfaces/themes.test.ts');
const js = stripTypeScriptTypes([
  excerpt(source,'export const BASE_ROLES','export type BaseRole'),
  excerpt(source,'export const FALLBACK_THEMES'),
  excerpt(examples,'const COLORS =','describe("the active theme"'),
  'export { SOLARIZED, PAPER, NIGHT };',
].join('\n'),{mode:'strip'});
const pi = await import('data:text/javascript;base64,' + Buffer.from(js).toString('base64'));

// Theme names and modes in dashboard order. Synthetic palettes in this
// fixture test role handling independently of the dashboard stylesheet.
const themes = {
  paper:pi.PAPER,
  midnight:{...pi.NIGHT,id:'midnight',name:'Midnight'},
  grove:{...pi.PAPER,id:'grove',name:'Grove',web:{accent:'#215b45',font:'serif'}},
  solarized:pi.SOLARIZED,
  night:pi.NIGHT,
  bare:{id:'bare',name:'Bare',mode:'light',colors:{}},
  partial:{id:'partial',name:'Partial',mode:'dark',colors:{muted:'not a colour',warning:'#AaBbCc',
    success:'#fff',error:'#ggffff',link:'0',empty:'',extra:'#01EFab'},
    tui:{warning:'256',success:'007',bg:'255',fg:'',bad:'-1',custom:'0010',extra:'#aA00Ff'}},
  ...Object.fromEntries(Object.values(pi.FALLBACK_THEMES).map(theme => [theme.id,theme])),
};
const active = [];
function select(ids, picks) {
  for (const pick of picks) for (const mode of ['light','dark']) {
    const expected = pi.activeTheme(ids.map(id => themes[id]),pick,mode).id;
    active.push({themes:ids,pick,mode,expected});
  }
}
const first = {light:null,dark:null};
select(['paper','midnight','grove'],[first,{light:'grove',dark:'midnight'},
  {light:'gone',dark:'gone'},{light:'midnight',dark:'grove'}]);
select(['solarized','paper','night'],[first,{light:null,dark:'night'},{light:'gone',dark:'paper'}]);
select(['grove','night','paper','solarized'],[first,{light:'paper',dark:'solarized'}]);
for (const ids of [[],['solarized'],['paper']]) select(ids,[first]);

const variables = Object.entries(themes).map(([id,theme]) => ({id,expected:pi.themeVariables(theme)}));
const terminal = [];
for (const [id,roles] of Object.entries({
  solarized:[...pi.BASE_ROLES,'link','nobody'],night:['accent'],bare:['accent','muted'],
  partial:['accent','warning','error','success','bg','fg','muted','link','empty','bad','custom','extra'],
})) {
  for (const role of roles) for (const depth of ['truecolor','256']) for (const layer of ['fg','bg']) {
    const expected = pi.terminalColor(themes[id],role,depth,layer);
    assert.match(expected,/^(?:[34]9|[34]8;(?:5;\d{1,3}|2;\d{1,3};\d{1,3};\d{1,3}))$/);
    terminal.push({id,role,depth,layer,expected});
  }
}

// Hash the ordered SGR parameters to keep the oracle small. Exercise cube
// levels, both sides of quantization boundaries and the entire grey ramp.
const levels = [0,47,48,95,115,116,135,155,156,175,195,196,215,235,236,255];
const hash = createHash('sha256');
let count = 0;
function sample(r,g,b) {
  const color = '#' + Buffer.from([r,g,b]).toString('hex');
  const theme = {...themes.bare,colors:{sample:color}};
  hash.update(pi.terminalColor(theme,'sample','256','fg') + '\n');
  count++;
}
for (const r of levels) for (const g of levels) for (const b of levels) sample(r,g,b);
for (let grey = 0; grey <= 255; grey++) sample(grey,grey,grey);
const palette = {levels,count,digest:hash.digest('hex')};
const path = new URL('../hashish/internal/chord/testdata/pi-themes.json',import.meta.url);
// Keep one comparison per line for readable reviews of a pin change.
const rows = values => values.map(row => JSON.stringify(row)).join(',\n    ');
const content = [
  '{',
  '  "revision": ' + JSON.stringify(revision) + ',',
  '  "roles": ' + JSON.stringify(pi.BASE_ROLES) + ',',
  '  "themes": {',
  Object.entries(themes).map(([id,theme]) => '    ' + JSON.stringify(id) + ': ' + JSON.stringify(theme)).join(',\n'),
  '  },',
  '  "active": [\n    ' + rows(active) + '\n  ],',
  '  "variables": [\n    ' + rows(variables) + '\n  ],',
  '  "terminal": [\n    ' + rows(terminal) + '\n  ],',
  '  "palette": ' + JSON.stringify(palette),
  '}',
  '',
].join('\n');
if (mode === '--write') writeFileSync(path,content);
else assert.equal(readFileSync(path,'utf8'),content,'Chord theme oracle changed');
console.log('Chord themes:',active.length,'selections,',variables.length,'CSS maps,',
  terminal.length,'terminal roles,',count,'palette samples',mode);
