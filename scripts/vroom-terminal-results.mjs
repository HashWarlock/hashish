// Validate spec reporter output from the original Pi terminal suites.
// Require one complete run, or an explicit disjoint rerun of every
// failed case in a complete report. Never sum overlapping reports.
import assert from 'node:assert/strict';
import {existsSync,readFileSync} from 'node:fs';
import {join} from 'node:path';
import {stripVTControlCharacters} from 'node:util';

const read=path=>JSON.parse(readFileSync(new URL(path,import.meta.url),'utf8'));
const {revision,suites}=read('../hashish/internal/roomterminal/testdata/pi-tool-calls.json');
assert.equal(revision,read('../docs/vroom/upstream.json').revision);
const args=process.argv.slice(2);
const previous=args.filter(s=>s.startsWith('--previous=')).map(s=>s.slice('--previous='.length));
const supplements=args.filter(s=>s.startsWith('--supplement=')).map(s=>s.slice('--supplement='.length));
const dirs=args.filter(s=>!s.startsWith('--'));
assert.equal(args.length,dirs.length+previous.length+supplements.length);
assert.ok(dirs.length,'Supply directories from the original Pi test runner with --logs');
const attempts=[],results=[];

const identify=(group,title)=>JSON.stringify([group,title]);
function inspect(path,suite,final){
  const lines=stripVTControlCharacters(readFileSync(path,'utf8')).split(/\r?\n/);
  const matched=new Map();
  const expected=new Set(suite.cases.map(t=>identify(t.group,t.title)));
  assert.equal(expected.size,suite.cases.length);
  const groups=new Set(suite.cases.map(c=>c.group));
  const failed=[];
  const seen=new Set();
  let group='';
  let fileFailure=false;
  for(const line of lines){
    // The spec reporter repeats each failing title after the summary,
    // without its group. Only count errors at their original position.
    if(!final&&line.startsWith('ℹ tests '))break;
    if(line.trimStart().startsWith('▶ ')){
      group=line.trimStart().slice(2);
      groups.add(group);
      continue;
    }
    const m=line.match(/^(\s*)(✔|✖) (.*) \(([0-9.]+)ms\)$/);
    if(!m||groups.has(m[3]))continue;
    if(!final&&m[2]==='✖'&&m[3].replaceAll('\\','/').endsWith('/plugins/terminals/'+suite.file)){
      fileFailure=true;
      continue;
    }
    const key=identify(m[1]?group:'',m[3]);
    assert.ok(expected.has(key),suite.file+' unknown '+key);
    assert.ok(!seen.has(key),suite.file+' duplicate '+key);
    seen.add(key);
    if(m[2]==='✖'){
      failed.push(m[3]);
      continue;
    }
    const ms=Number(m[4]);
    assert.ok(Number.isFinite(ms)&&ms>=0);
    matched.set(key,ms);
  }
  if(!final){
    const total=field=>{
      const values=lines.filter(l=>l.startsWith('ℹ '+field+' '));
      assert.equal(values.length,1,suite.file);
      const n=Number(values[0].split(' ').at(-1));
      assert.ok(Number.isInteger(n)&&n>=0);
      return n;
    };
    assert.equal(total('pass'),matched.size,suite.file);
    assert.equal(total('tests'),suite.cases.length,suite.file);
    assert.equal(total('fail')+total('cancelled'),failed.length,suite.file);
    assert.equal(total('skipped')+total('todo'),0,suite.file);
    assert.equal(seen.size,suite.cases.length,suite.file);
    assert.ok(failed.length||fileFailure,suite.file);
    attempts.push({file:suite.file,passes:matched.size,failed,fileFailure});
    return {matched,fileFailure};
  }
  const n=suite.cases.length;
  assert.ok(!lines.some(line=>line.trimStart().startsWith('✖ ')),suite.file);
  assert.equal(failed.length,0,suite.file);
  assert.equal(matched.size,n,suite.file);
  for(const [key,value] of Object.entries({tests:n,pass:n,fail:0,cancelled:0,skipped:0,todo:0})){
    assert.deepEqual(lines.filter(line=>line.startsWith('ℹ '+key+' ')),['ℹ '+key+' '+value],suite.file);
  }
  return {matched};
}
for(const suite of suites){
  const name='plugins__terminals__'+suite.file.replaceAll('/','__')+'.log';
  const files=dirs=>dirs.map(d=>join(d,name)).filter(existsSync);
  const paths=files(dirs),prior=files(previous),retry=files(supplements);
  assert.equal(paths.length+retry.length,1,'Expected one final log for '+suite.file);
  assert.ok(prior.length<=1,suite.file);
  const first=prior.length?inspect(prior[0],suite,false):undefined;
  const kept=new Map();
  if(retry.length){
    // A failed file-level hook invalidates the run, even when cases passed.
    assert.ok(first&&!first.fileFailure&&first.matched.size,suite.file);
    for(const [key,ms] of first.matched)kept.set(key,ms);
  }
  const cases=suite.cases.filter(t=>!kept.has(identify(t.group,t.title)));
  assert.ok(cases.length,suite.file);
  const {matched}=inspect(paths[0]??retry[0],{...suite,cases},true);
  for(const t of suite.cases){
    const key=identify(t.group,t.title);
    assert.notEqual(kept.has(key),matched.has(key),suite.file+' '+key);
    results.push({file:suite.file,...t,ms:matched.get(key)??kept.get(key),
      retry:!!first&&matched.has(key)});
  }
}
assert.equal(suites.length,41);
assert.equal(results.length,239);
console.log(JSON.stringify({revision,attempts,results},null,2));
