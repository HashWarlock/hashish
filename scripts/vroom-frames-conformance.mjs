// Node 24. Run the reviewed splitter and filter from Git objects. Terminal
// data stays in memory. Persist only hex recipes and numeric frame lengths.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';

const [repo,mode] = process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length !== 4)
  throw Error('Usage: node scripts/vroom-frames-conformance.mjs <pi-repository> --check|--write');
const { revision,projects } = JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[0-9a-f]{40}$/);
const git = (...args)=>execFileSync('git',['--no-replace-objects','-C',repo,...args],
  {encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}});
const root = revision+':packages/chord';
assert.equal(git('cat-file','-t',revision).trim(),'commit');
assert.equal(git('rev-parse','--verify',root).trim(),projects['packages/chord'].tree);
async function source(path) {
  const text = git('cat-file','blob',root+'/src/'+path);
  const js = stripTypeScriptTypes(text,{mode:'strip'});
  return import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));
}
const { splitFrames,FRAME_UNITS:limit } = await source('tui/frames.ts');
const { filterOutput,MAX_FRAME } = await source('node/tui/filter.ts');
assert.equal(limit,16384);
assert.equal(MAX_FRAME,65536);

const cases = [];
const repeat = (text,count=1)=>({hex:Buffer.from(text).toString('hex'),count});
const pad = (room)=>repeat('a',limit-room);
function sample(name,parts,paint=0) {
  let input = parts.map(p=>Buffer.from(p.hex,'hex').toString().repeat(p.count)).join('');
  // Same true-colour paint as packages/chord/test/tui/frames.test.ts.
  for (let cell=0;cell<paint;cell++)
    input += '\x1b[38;2;'+cell%256+';12;200m'+(cell%7===0?'😀':'é');
  assert.ok(input.isWellFormed());
  const frames = splitFrames(input);
  assert.ok(frames.join('')===input);
  if (paint) {
    assert.ok(frames.length>1);
    for (const frame of frames) {
      assert.ok(frame.length<=limit && Buffer.byteLength(frame)<=MAX_FRAME);
      assert.ok(filterOutput(frame)===frame);
    }
  }
  const units = frames.map(frame=>frame.length);
  // Encoding an unpaired surrogate with Buffer would silently replace it.
  const bytes = frames.every(frame=>frame.isWellFormed()) ? frames.map(frame=>Buffer.byteLength(frame)) : [];
  if (bytes.some(n=>n>MAX_FRAME))
    assert.throws(()=>filterOutput(frames[bytes.findIndex(n=>n>MAX_FRAME)]),RangeError);
  cases.push({name,parts,paint,units,bytes});
}
sample('empty',[]);
sample('small',[repeat('hello')]);
sample('true colour',[],20000);
sample('exact',[pad(0)]);
sample('one over',[pad(0),repeat('x')]);
sample('three byte maximum',[repeat('中',limit+1)]);
sample('astral exact',[repeat('😀',limit/2),repeat('x')]);
sample('astral over',[pad(1),repeat('😀!')]);
sample('combining mark',[pad(1),repeat('e\u0301')]);
sample('embedded nul',[pad(1),repeat('\0!')]);
sample('C1 is ordinary text',[pad(1),repeat('\u009b31m')]);
sample('trailing escape',[pad(0),repeat('\x1b')]);
sample('short',[pad(1),repeat('\x1bZ!')]);
sample('short multibyte',[pad(1),repeat('\x1bé!')]);
sample('CSI exact',[pad(5),repeat('\x1b[31m!')]);
sample('CSI crosses',[pad(4),repeat('\x1b[31m!')]);
sample('CSI mixed parameters',[pad(6),repeat('\x1b[ ?;!@!')]);
sample('CSI unterminated',[pad(4),repeat('\x1b[123')]);
sample('CSI oversized',[repeat('x\x1b['),repeat('9',limit),repeat('m!')]);
for (const kind of ']PX^_') {
  for (const end of ['\x07','\x1b\\','']) {
    const suffix = end ? (end.length===1?'bell':'ST') : 'unfinished';
    sample(kind+' '+suffix,[pad(7),repeat('\x1b'+kind+'é😀\x1bX中'+end+'!')]);
  }
}
sample('oversized control string',[repeat('\x1b]'),repeat('中',24000),repeat('\x07!')]);
sample('oversized unfinished',[repeat('x\x1bP'),repeat('😀',9000)]);
sample('malformed short at cut',[pad(2),repeat('\x1b😀')]);
sample('malformed CSI at cut',[pad(3),repeat('\x1b[😀')]);
sample('malformed short fits',[pad(3),repeat('\x1b😀!')]);
sample('malformed CSI fits',[pad(4),repeat('\x1b[😀!')]);

const adapted = cases.filter(t=>!t.bytes.length);
assert.deepEqual(adapted.map(t=>t.name),['malformed short at cut','malformed CSI at cut']);
assert.ok(adapted.every(t=>t.units.length===2 && t.units[0]===limit && t.units[1]===1));
const content = '{\n  "revision": "'+revision+'",\n  "limit": '+limit+',\n  "cases": [\n'+
  cases.map(t=>'    '+JSON.stringify(t)).join(',\n')+'\n  ]\n}\n';
const path = new URL('../hashish/internal/chord/testdata/pi-frames.json',import.meta.url);
if (mode==='--write') writeFileSync(path,content);
else assert.equal(readFileSync(path,'utf8'),content,'Chord terminal boundaries changed');
console.log('Chord frames:',cases.length-adapted.length,'direct,',adapted.length,'UTF-8 adaptations',mode);
