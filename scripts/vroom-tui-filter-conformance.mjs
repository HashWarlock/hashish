// Node 24. Execute the pinned filter in memory. Store only printable test
// names, hex recipes, counts and outcomes. Never print or replay frames.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';

const [repo,mode] = process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length !== 4)
  throw Error('Usage: node scripts/vroom-tui-filter-conformance.mjs <pi-repository> --check|--write');
const {revision,projects} = JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[0-9a-f]{40}$/);
const git = (...args) => execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'},
});
const root = revision + ':packages/chord';
assert.equal(git('cat-file','-t',revision).trim(),'commit');
assert.equal(git('rev-parse','--verify',root).trim(),projects['packages/chord'].tree);
const ts = git('cat-file','blob',root + '/src/node/tui/filter.ts');
const js = stripTypeScriptTypes(ts,{mode:'strip'});
assert.doesNotMatch(js,/\bimport\s*[(.'"]|^\s*import\s/m);
const {filterOutput,MAX_FRAME:limit} = await import('data:text/javascript;base64,' +
  Buffer.from(js).toString('base64'));
assert.equal(limit,65536);

const cases = [];
const hex = value => Buffer.from(value).toString('hex');
const repeat = (text,count) => ({hex:hex(text),count});
function sample(name,...pieces) {
  assert.ok(/^[ -~]+$/.test(name));
  const parts = pieces.map(p => typeof p === 'string' ? repeat(p,1) : p);
  const text = parts.map(p => Buffer.from(p.hex,'hex').toString().repeat(p.count)).join('');
  assert.ok(text.isWellFormed(),name);
  if (Buffer.byteLength(text) > limit) {
    assert.throws(() => filterOutput(text),RangeError,name);
    cases.push({name,parts,outcome:'rejected'});
    return;
  }
  const result = filterOutput(text);
  if (!result.isWellFormed()) {
    // An invalid ESC introducer or CSI final can consume only the high
    // surrogate. Record the leftover unit explicitly before encoding.
    const rest = result.replace(/[\udc00-\udfff]/u,'');
    const low = result.charCodeAt(1);
    assert.ok(low >= 0xdc00 && low <= 0xdfff && rest === 'ab',name);
    cases.push({name,parts,outcome:'adapted',low,keep:hex(rest)});
  } else if (text === result) {
    cases.push({name,parts,outcome:'same'});
  } else {
    cases.push({name,parts,outcome:'filtered',keep:hex(result)});
  }
}

// The drawing example, dropped controls and unfinished frame from Pi's
// packages/chord/test/node/tui/filter.test.ts, followed by boundary sweeps.
sample('drawing','\x1b[?1049h\x1b[2J\x1b[H\x1b[1;31mred\x1b[0m\r\n\x1b[38;2;1;2;3mtrue\x1b[39m\x1b[5;10H\x1b[K\x1b[?2004h\x1b[?25l\ttab');
sample('clipboard','a\x1b]52;c;aGVsbG8=\x07b');
sample('title','a\x1b]0;evil title\x1b\\b');
sample('DCS','a\x1bPq#0;2;0;0;0\x1b\\b');
sample('C1 OSC','a\x9d52;c;x\x9cb');
sample('unknown modes','\x1b[?1003h\x1b[?9h\x1b(0\x1bc\x07\x00x\x7f');
sample('unfinished OSC','ok\x1b]52;c;aGVsbG8=');
sample('next frame','then text');
sample('empty','');
sample('unicode','\u00a0\u00ff\u0915中🤝\u0301\u200d\ufeff\ufff9\ufffb');
for (const [lo,hi] of [[0,31],[127,159]]) {
  for (let code=lo;code<=hi;code++) sample('control '+code,'a'+String.fromCharCode(code)+'31mb');
}
for (const kind of [']','P','X','^','_','\x9d','\x90','\x98','\x9e','\x9f']) {
  const intro = kind.charCodeAt(0) < 128 ? '\x1b'+kind : kind;
  for (const end of ['\x07','\x1b\\','\x9c','']) {
    sample('string '+hex(intro)+' end '+(hex(end)||'none'),
      'a'+intro+'x中🤝\x1b[31m\x1bq'+end+'b');
  }
}
for (let code=0x40;code<=0x7e;code++) {
  for (const body of ['','1;2','2:3']) {
    sample('CSI '+code+' '+(body||'empty'),'a\x1b['+body+String.fromCharCode(code)+'b');
  }
}
for (const value of ['25','2004','2026','1049','7','1000','1002','1006','1004','9','1003',
  '1047','1048','025','25;7','','?25','25$']) {
  for (const final of ['h','l']) sample('mode '+value+final,'a\x1b[?'+value+final+'b');
}
for (const tail of ['H','f','A','d','J','K','m','r','s','u']) {
  for (const body of ['0','1','2','3','00','9999','99999',';','1;',';1','1;2;3','1;00000','+2','!','?']) {
    sample('parameters '+body+tail,'a\x1b['+body+tail+'b');
  }
}
for (const n of [127,128,129]) sample('body length '+n,'a\x1b[',repeat(':',n),'mb');
for (const [i,escape] of ['\x1b','\x1b(','\x1b(0','\x1b)B','\x1b /*Z','\x1b[','\x1b[333',
  '\x1b[0\x07','\x1b[31\x1b[2J','\x1b[0é','\x1b中','\x1b\x9d','\x9b31m'].entries())
  sample('escape '+i,'a'+escape);
for (const prefix of ['\x1b','\x1b(','\x1b[123','\x9b2']) {
  sample('astral final '+hex(prefix),'a'+prefix+'😀b');
}
for (const text of ['x','é','中','😀']) {
  const bytes = Buffer.byteLength(text), copies = Math.floor(limit/bytes);
  const padding = 'x'.repeat(limit-copies*bytes);
  sample('limit '+bytes,repeat(text,copies),padding);
  sample('over '+bytes,repeat(text,copies),padding+'x');
}
sample('long OSC','a\x1b]',repeat('p',limit-5),'\x07b');
sample('long CSI','a\x1b[',repeat('0',limit-5),'mb');
sample('oversized hidden','\x1b]',repeat('p',limit-1));
sample('all removed',repeat('\x00',limit));
sample('all colour',repeat('\x1b[m',21845),'x');

assert.equal(new Set(cases.map(c=>c.name)).size,cases.length);
const counts = Object.fromEntries(['same','filtered','rejected','adapted'].map(key =>
  [key,cases.filter(c=>c.outcome===key).length]));
assert.equal(counts.adapted,4);
const content = '{\n  "revision": "'+revision+'",\n  "limit": '+limit+',\n  "cases": [\n'+
  cases.map(c=>'    '+JSON.stringify(c)).join(',\n')+'\n  ]\n}\n';
assert.ok(/^[\x20-\x7e\n]+$/.test(content));
const path = new URL('../hashish/internal/chord/testdata/pi-tui-filter.json',import.meta.url);
if (mode === '--write') writeFileSync(path,content);
else assert.ok(readFileSync(path,'utf8')===content,'Chord terminal filter outputs changed');
console.log('Chord terminal filter:',cases.length,'cases',counts,mode);
