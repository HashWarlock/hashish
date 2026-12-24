// Node 24. Compare the pinned Roam file mention text helpers on bytes in memory.
// The supplied Pi checkout must be trusted. No file reader or environment runs.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { readFileSync, writeFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';

const [repo,mode] = process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length !== 4)
  throw Error('Usage: node scripts/vroom-file-expansion-conformance.mjs <pi-repository> --check|--write');
const {revision,projects}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[0-9a-f]{40}$/);
const git=(...args)=>execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'},
});
assert.equal(git('cat-file','-t',revision).trim(),'commit');
const root=revision+':apps/roam';
assert.equal(git('rev-parse','--verify',root).trim(),projects['apps/roam'].tree);
const file=git('cat-file','blob',root+'/plugins/files/file-expansion.ts');
const helpers=['textOf','textIn'].map(name=>{
  const start=file.indexOf('function '+name+'(');
  const end=file.indexOf('\n}',start);
  assert.ok(start>=0 && end>start,'Missing Pi declaration '+name);
  return file.slice(start,end+2);
});
const js=stripTypeScriptTypes(helpers.join('\n'),{mode:'strip'});
assert.doesNotMatch(js,/\bimport\s*[(.'"]|^\s*import\s/m);
const textOf=new Function(js+'\nreturn textOf;')();

// Preserve Pi's shown line count from its cut message. A whole empty file
// still has one line. The V adapter reports binary input as a refusal.
let cases=0, binary=0, truncated=0;
function record(input,bytes,lines) {
  cases++;
  const {kind,content,cut}=textOf(input.subarray(0,bytes),input.length,'plan/file.md',{bytes,lines,images:0},[]);
  assert.equal(kind,'expanded');
  if(cut==='a binary file of '+input.length+' bytes; not shown') {
    assert.deepEqual(content,[]);
    binary++;
    return 'binary\n';
  }
  const shown=content[0]?.text??'';
  assert.deepEqual(content,shown===''?[]:[{type:'text',text:shown}]);
  const count=cut===undefined?shown.split('\n').length:Number(cut.match(/^the file goes on after line (\d+);/)[1]);
  if(cut!==undefined) truncated++;
  return [count,Number(cut!==undefined),Buffer.from(shown).toString('hex')].join(',')+'\n';
}

// A digest per ordered sweep keeps the fixture small even at Pi's limits.
// Hex inputs permit isolated continuation bytes and malformed UTF-8.
const sweeps=[];
function sweep(head,{repeat=1,tail='',vary=false,bytes,lines=[0,1,2,3,120]}={}) {
  const prefix=Buffer.from(head), suffix=Buffer.from(tail);
  const digest=createHash('sha256');
  for(let b=0;b<(vary?256:1);b++) {
    const input=Buffer.concat([...Array(repeat).fill(prefix),Buffer.from(vary?[b]:[]),suffix]);
    bytes??=Array.from({length:input.length+2},(_,i)=>i);
    for(const size of bytes) for(const limit of lines) digest.update(record(input,size,limit));
  }
  sweeps.push({head:prefix.toString('hex'),repeat,tail:suffix.toString('hex'),vary,bytes,lines,digest:digest.digest('hex')});
}

// Include the text and binary examples from Roam's file-expansion tests.
sweep('# Deploy\nstep one\n',{bytes:[51200],lines:[2000]});
sweep(Array.from({length:10},(_,i)=>'line '+(i+1)).join('\n'),{bytes:[51200],lines:[3]});
sweep('abéc',{bytes:[3],lines:[2000]});
sweep([1,2,0,3],{bytes:[51200],lines:[2000]});
for(const text of ['', 'x', '\n', '\n\n\n', 'a\r\nb\r\nc\n', 'A\rB\t\f\u2028C\u2029D',
  '\ufeff', '\ufeff\ufeffA\n\ufeff', 'a\u0301é中😀\n👩‍🔧\r\n', '\ufffd\u{10ffff}',
  'ab\0c', 'one\nbad\0', [0xff,0xfe,65,0], [0x61,10,0x80,0xf1], [0xf0,0x90,0x80]]) sweep(text);

// Every possible byte at significant UTF-8 boundaries, at EOF and with more
// data. Invalid visible prefixes must fail even when their last scalar is cut.
for(const lead of [[],[0xc2],[0xdf],[0xe0],[0xe1],[0xed],[0xef],[0xf0],[0xf1],[0xf4],
  [0xe0,0xa0],[0xf0,0x90],[0xf4,0x8f,0xbf],[0x80,0xf0]]) {
  const prefix=[65,...lead], bytes=[prefix.length+1], lines=[120];
  for(const tail of ['', 'z']) sweep(prefix,{vary:true,tail,bytes,lines});
}
for(const [head,repeat,tail] of [['x',4096,''],['x',4096,'y'],['x',4095,'é'],['x',4094,'中'],
  ['x',4093,'😺'],['\ufeff',1,'a'.repeat(4090)+'😀'],['x\n',119,''],['x\n',120,''],['\r\n',120,'end']]) {
  sweep(head,{repeat,tail,bytes:[4095,4096,4097],lines:[119,120,121]});
}
sweep('🌎',{repeat:12800,tail:'!',bytes:[51200],lines:[2000]});
sweep('x\n',{repeat:2000,bytes:[51200],lines:[2000]});

const output=new URL('../hashish/internal/roomfs/testdata/pi-file-expansion.json',import.meta.url);
const encoded=JSON.stringify({revision,cases,binary,truncated,sweeps})+'\n';
if(mode==='--write') writeFileSync(output,encoded);
else assert.equal(readFileSync(output,'utf8'),encoded);
console.log('Roam file expansion',cases,'cases,',binary,'binary,',truncated,'truncated,',sweeps.length,'sweeps',mode);
