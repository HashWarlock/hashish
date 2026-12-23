// Execute only the pinned Chord module. No npm install or Pi worker required.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { readFileSync, writeFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';

const [repo, mode] = process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length !== 4)
  throw Error('Usage: node scripts/vroom-output-conformance.mjs <pi-repository> --check|--write');
const { revision } = JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json', import.meta.url)));
assert.match(revision,/^[0-9a-f]{40}$/);
const pin = revision + ':packages/chord/src/output.ts';
const source = execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',pin],{encoding:'utf8'});
const js = stripTypeScriptTypes(source,{mode:'strip'});
const pi = await import('data:text/javascript;base64,' + Buffer.from(js).toString('base64'));
const hex = text => Buffer.from(text).toString('hex');
const corpus = [
  '', '\n', '\n\n', '\n\nx', 'a\nb\nc\nd\ne\nf\n', 'ab\ncdef\ng', '\r\n\t \r\n',
  'é🙂\nβ😀\n🎨', '\ufeffab\n\ufeffc', 'e\u0301\u200d🤖', '🎨'.repeat(17) + '\n',
  '\0\tü\n\x0b\x1b[1;31mred\x1b[0m\r\n', '\x1b]8;;url\x07link\x1b]8;;\x1b\\',
  '\x1bPhello\x1b\\one\x1b^two\x07three\x1b_4\x07\x1bX5\x07',
  '\x1b[\x1b[\x1b]unfinished\ufff9word\ufffa\ufffb\x7f',
  Array.from({length:128},(_,i) => String.fromCharCode(i)).join(''),
];
let windows = 0;
const slices = corpus.map(text => {
  const raw = Buffer.from(text);
  const hash = createHash('sha256');
  for (let maxBytes = 0; maxBytes <= raw.length+1; maxBytes++) {
    hash.update(String(pi.characterEnd(raw, Math.min(maxBytes,raw.length))) + '\n');
    for (const retain of ['head','tail']) {
      for (let maxLines = 0; maxLines <= 6; maxLines++) {
        const s = pi.boundOutput(text,{retain,maxLines,maxBytes});
        hash.update([s.bytes,s.droppedBytes,s.droppedLines,hex(s.text)].join(',')+'\n');
        windows++;
      }
    }
  }
  return {input:hex(text),sanitized:hex(pi.sanitizeOutput(text)),digest:hash.digest('hex')};
});

const streams = [];
const skip = {bytes:27,newlines:3,endsWithNewline:true};
const scenarios = [
  [10,2,['one\n','two\n','three','\n','🙂\nx','yz\n','']],
  [14,3,[[239],[187],[191,65],[10,239,187,191],[240,159],[153,130],[226,130]]],
  [15,2,[[237,160],[128,0],[224,159,191],[240,143,191,191],[245,128],[194],'end']],
  [25,5,['\ufeffhi',[240,159],'!', [239,187,191],'\x1b[1mred\x1b[0m','\t\r\n']],
  [0,0,['never','\n',[239,187,191],'again']],
  [7,2,['a\nb\nc\n','12345678','\n\n','😀\n','😀','abc','\nxyz\n']],
  [4,1,['\x1b]note\x07x','\x1b','[31m','ab','é','\n']],
  [8,2,['first',[226,130],{chunk:'discard\none\ntwo\nthree\n',skip},'x','\n']],
  [4,2,[{chunk:[239,187,191,65,10,66,67],skip},[224],{chunk:[120,121,122,49,50],skip}]],
  [12,4,[{chunk:'',skip:{bytes:0,newlines:0,endsWithNewline:false}},[239,187,191,65]]],
];
for (const [maxBytes,maxLines,steps] of scenarios) {
  for (const retain of ['head','tail']) {
    if (retain === 'head' && steps.some(x=>x.skip)) continue;
    const b = new pi.OutputBuffer({maxBytes,maxLines,retain});
    const records = [];
    for (const step of [...steps,null]) {
      const chunk = step?.chunk ?? step;
      const value = Array.isArray(chunk) ? Uint8Array.from(chunk) : chunk;
      const kind = value === null ? 'end' : typeof value === 'string' ? 'text' : 'bytes';
      const accepted = value === null ? (b.end(),false) : b.push(value,step?.skip);
      const before = b.storedBytes;
      const view = b.snapshot();
      records.push({kind,input:hex(value ?? ''),skipped:!!step?.skip,omitted:step?.skip?.bytes ?? 0,
        newlines:step?.skip?.newlines ?? 0,terminated:step?.skip?.endsWithNewline ?? false,
        accepted,before,after:b.storedBytes,output:hex(view.text),bytes:view.droppedBytes,lines:view.droppedLines});
    }
    streams.push({retain,max_bytes:maxBytes,max_lines:maxLines,records});
  }
}
const fixture = {revision,windows,slices,streams};
const path = new URL('../hashish/internal/chord/testdata/pi-output.json',import.meta.url);
const content = JSON.stringify(fixture,null,2)+'\n';
if (mode === '--write') writeFileSync(path,content);
else assert.equal(readFileSync(path,'utf8'),content,'Chord output oracle changed');
console.log('Chord output:', windows, 'windows and',streams.length,'streams',mode);

if (process.env.HASHISH_CHORD_OUTPUT_BENCH === '1') {
  const input = Buffer.from('transfer 👋 1234\x1b[32m ready\x1b[0m\r\n'.repeat(8));
  const compiler = process.platform === 'win32' ? '.tools/v/v.exe' : '.tools/v/v';
  const cc = process.env.HASHISH_CC || (process.platform === 'darwin' ? 'clang' : 'gcc');
  const report = {revision,platform:process.platform,arch:process.arch,node:process.version,
    compiler:execFileSync(compiler,['version'],{encoding:'utf8'}).trim(),cc,
    warmup:5,samples:50,chunks:512,snapshotInterval:16,maxBytes:8192,maxLines:100};
  const stats = ns => {
    assert.equal(ns.length,report.samples);
    const sorted = [...ns].sort((a,b)=>a-b);
    const percentile = p => Math.round(sorted[Math.ceil(p*ns.length)-1]/1000);
    return {p50Us:percentile(.50),p95Us:percentile(.95),p99Us:percentile(.99),ns};
  };
  for (const retain of ['head','tail']) {
    const ns = [];
    let reference;
    for (let i=0;i<55;i++) {
      let peak = 0;
      const start = process.hrtime.bigint();
      const b = new pi.OutputBuffer({maxBytes:8192,maxLines:100,retain});
      for (let j=0;j<512;j++) {
        b.push(input);
        peak = Math.max(peak,b.storedBytes);
        if (j%16===15) b.snapshot();
      }
      b.end();
      const view = b.snapshot();
      const elapsed = Number(process.hrtime.bigint()-start);
      if (i>=5) ns.push(elapsed);
      const metrics = {peak,bytes:view.droppedBytes,lines:view.droppedLines,
        hash:createHash('sha256').update(view.text).digest('hex'),inputBytes:input.length*512};
      if (i===0) reference=metrics;
      else assert.deepEqual(metrics,reference);
    }
    report[retain] = {metrics:reference,pi:stats(ns)};
  }
  const v = JSON.parse(execFileSync(compiler,['-cc',cc,'hashish/internal/chord/output_parity_test.v'],
    {encoding:'utf8'}));
  for (const retain of ['head','tail']) {
    assert.deepEqual(v[retain].metrics,report[retain].metrics);
    report[retain].vroom=stats(v[retain].ns);
  }
  console.log('Chord output measurements '+JSON.stringify(report));
}
