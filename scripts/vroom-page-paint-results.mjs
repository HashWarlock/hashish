// Verify Node spec reporter logs against the exact pinned suites. A name
// on a checklist alone gives no execution credit. Never emit raw log text.
import assert from 'node:assert/strict';
import {existsSync,readFileSync} from 'node:fs';
import {join} from 'node:path';
import {stripVTControlCharacters} from 'node:util';

const fixture=new URL('../hashish/internal/roomregistry/testdata/pi-page-paint.json',import.meta.url);
const {revision,suites}=JSON.parse(readFileSync(fixture,'utf8'));
const expected=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url),'utf8'));
assert.equal(revision,expected.revision);
const args=process.argv.slice(2);
const previous=args.filter(s=>s.startsWith('--resume-from=')).map(s=>s.slice('--resume-from='.length));
const directories=args.filter(s=>!s.startsWith('--resume-from='));
assert.ok(directories.length&&previous.length<=1,'Pass the directories written by the Pi runner with --logs');
const results=[],attempts=[];

function linesOf(file){
  return stripVTControlCharacters(readFileSync(file,'utf8')).split(/\r?\n/);
}
// Pi's viewport loop interleaves different cases at each width. Index
// the reporter by title and group, then emit in source order.
function passed(lines,cases,path){
  const expected=new Map(cases.map(c=>[c.title,c.group]));
  assert.equal(expected.size,cases.length,path);
  const rows=new Map();
  let group='';
  for(const line of lines){
    if(line.startsWith('▶ '))group=line.slice(2);
    const match=line.match(/^\s+✔ (.*) \(([0-9.]+)ms\)$/);
    if(!match)continue;
    const title=match[1];
    assert.equal(expected.get(title),group,path);
    assert.ok(!rows.has(title),'Duplicate result in '+path);
    const ms=Number(match[2]);
    assert.ok(Number.isFinite(ms)&&ms>=0);
    rows.set(title,{title,ms});
  }
  return rows;
}
for(const {path,cases} of suites){
  const name=path.replaceAll('/','__')+'.log';
  const files=directories.map(dir=>join(dir,name)).filter(existsSync);
  assert.equal(files.length,1,'Supply exactly one complete final log for '+path);
  const prior=previous.map(dir=>join(dir,name)).find(existsSync);
  let first=new Map();
  if(prior){
    // Only take explicit successes from a previous interrupted/failed
    // attempt. Require a complete, disjoint run for every other case.
    const lines=linesOf(prior);
    first=passed(lines,cases,path);
    assert.ok(first.size>0&&first.size<cases.length,path);
    const failed=cases.filter(c=>lines.some(s=>s.trimStart().startsWith('✖ '+c.title+' (')));
    assert.ok(failed.every(c=>!first.has(c.title)),path);
    attempts.push({path,completed:lines.some(s=>s.startsWith('ℹ tests ')),
      passed:first.size,failed:failed.map(c=>c.title),remaining:cases.length-first.size});
  }
  const lines=linesOf(files[0]);
  const count=cases.length-first.size;
  for(const [key,value] of Object.entries({tests:count,pass:count,fail:0,cancelled:0,skipped:0,todo:0})){
    assert.deepEqual(lines.filter(s=>s.startsWith('ℹ '+key+' ')),['ℹ '+key+' '+value],path);
  }
  const rows=passed(lines,cases,path);
  assert.equal(rows.size,count,path);
  assert.ok(!lines.some(s=>s.trimStart().startsWith('✖ ')),path);
  for(const row of cases){
    const previous=first.get(row.title);
    const final=rows.get(row.title);
    assert.notEqual(Boolean(previous),Boolean(final),path+' line '+row.line);
    results.push({...row,path,ms:(previous??final).ms,run:prior&&final?'recovery':'initial'});
  }
}
assert.equal(results.length,50);
console.log(JSON.stringify({revision,attempts,results},null,2));
