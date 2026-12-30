import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {execFileSync} from 'node:child_process';
import {itemCoverage} from '../../scripts/vroom-item-coverage.mjs';

// Mutate in-memory copies only, and use the same pinned Git objects as
// the inventory. A missing file or a failed git command is a test failure.
const repo=process.argv[2];
if(!repo)throw new Error('Usage: node test/integration/vroom-item-coverage.mjs <pi-repository>');
const load=name=>readFileSync(new URL('../../hashish/testing/'+name,import.meta.url),'utf8');
const {revision}=JSON.parse(readFileSync(new URL('../../docs/vroom/upstream.json',import.meta.url),'utf8'));
const cache=new Map();
const git=(...args)=>{
  if(!cache.has(args.at(-1)))cache.set(args.at(-1),execFileSync('git',['--no-replace-objects','-C',repo,...args],{encoding:'utf8'}));
  return cache.get(args.at(-1));
};
const opts={revision,git};
assert.deepEqual(itemCoverage(opts).map(x=>[x.total,x.open.length]),[[68,0],[11,0],[16,0],[4,0]]);
console.log('PASS 99 upstream cases counted independently');
for(const [title,fn] of Object.entries({
  duplicate:t=>t.cases.push(t.cases[0]),
  title:t=>t.cases[0].title='other',
  line:t=>t.cases[0].line++,
  steps:t=>t.cases[0].steps=[],
  file:t=>t.cases[0].file='test/things/unknown.ts',
  revision:t=>t.revision='stale',
  label:t=>t.labels[1].text='Wrong',
  marker:t=>t.labels[0].marker='above',
})){
  assert.throws(()=>itemCoverage(opts,f=>{
    if(f!=='testdata/item_lists.json')return load(f);
    const value=JSON.parse(load(f));fn(value);return JSON.stringify(value);
  }),{code:'ERR_ASSERTION'});
  console.log('PASS rejects changed '+title);
}
for(const [title,fn] of Object.entries({
  overlap:t=>t.cases.push(JSON.parse(load('testdata/item_lists.json')).cases[0]),
  unbacked:t=>t.cases[0].steps=[],
  mismatch:t=>t.cases[0].title+='?',
})){
  assert.throws(()=>itemCoverage(opts,f=>{
    if(f!=='testdata/sharing.json')return load(f);
    const value=JSON.parse(load(f));fn(value);return JSON.stringify(value);
  }),{code:'ERR_ASSERTION'});
  console.log('PASS rejects sharing '+title);
}
const missing=itemCoverage(opts,f=>{
  if(f!=='testdata/sharing.json')return load(f);
  const value=JSON.parse(load(f));
  value.cases.pop();
  return JSON.stringify(value);
});
assert.equal(missing[0].open.length,1);
console.log('PASS removing a sharing trace reopens its callback');
const added=(...args)=>git(...args)+(args.at(-1).endsWith('/list-objects.test.ts')?'\nit("new callback",async()=>{});':'');
assert.equal(itemCoverage({revision,git:added})[0].open.length,1);
console.log('PASS newly discovered callback increases the open count');
