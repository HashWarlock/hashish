// Execute the pinned counter, watch and cleanup suites without starting a
// Roam server. Context cancellation and the telemetry sink are test inputs.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';
import {mock} from 'node:test';

const [repo,mode]=process.argv.slice(2);
assert.ok(repo && ['--check','--write'].includes(mode) && process.argv.length===4);
const {revision}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.equal(revision,'24110871cb139a4a4cfb77fcec32cc6ceb147708');
const source=name=>execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',
  revision+':apps/roam/'+name],{encoding:'utf8'});
const calls=source('src/things/calls.ts');
const cases=source('test/things/calls.test.ts');
const between=(body,head,tail)=>{
  const first=body.indexOf(head),last=tail?body.indexOf(tail,first):body.length;
  assert.ok(first>=0&&last>first);
  return body.slice(first,last);
};
const js=stripTypeScriptTypes([
  between(calls,'type Watched =').replace(/^export /gm,''),
  between(cases,'function pending()', 'let w: World;'),
  between(cases,'function withCtx', 'describe("the process'),
].join('\n'));
const tests=[],counts=new Map();
const context={telemetry:{metrics:{counter:key=>({add:n=>counts.set(key,(counts.get(key)??0)+n)})}}};
const w={host:{root:(fn,ctx)=>fn(ctx)},count:key=>counts.get(key)??0};
const wait=()=>new Promise(resolve=>setImmediate(resolve));
const helpers={
  assert,w,context,describe:(_,fn)=>fn(),it:(name,fn)=>tests.push({name,fn}),
  thingsPlugin:{registry:name=>name,id:name=>'pi.things.'+name},
  async eventually(read,accept){
    for(let i=0;i<32;i++){const value=read();if(accept(value))return value;await wait()}
    throw new Error('pending fixture');
  },
  withCancel(ctx){
    const ac=new AbortController();
    return {context:{...ctx,abortSignal:ac.signal},cancel:()=>ac.abort()};
  },
  awaitWithContext(pending,{abortSignal:signal}){
    signal?.throwIfAborted();
    return new Promise((resolve,reject)=>{
      const stop=()=>reject(signal.reason);
      signal?.addEventListener('abort',stop,{once:true});
      pending.then(resolve,reject).finally(()=>signal?.removeEventListener('abort',stop));
    });
  },
};
const api=Function(...Object.keys(helpers),'"use strict";\n'+js+
  '\nreturn {RunningCalls,untilQuiet,started,CLEANUP_RERUNS};')(...Object.values(helpers));
assert.equal(tests.length,17);
for(const test of tests){
  try{await test.fn({mock})}finally{mock.restoreAll()}
}

const data={revision,suites:tests.map(t=>t.name),marks:[],quiet:[],sizes:[],rounds:[],reruns:0};
const book=new api.RunningCalls();
const thing=book.watch('card'),workspace=book.watch('board');
const mark=thing.mark();
const sample=()=>{
  data.marks.push(thing.mark(),workspace.mark());
  data.quiet.push(thing.quietSince(mark));
  data.sizes.push(book.size);
};
sample();
const one=api.started(book,'card','board');
sample();
const two=api.started(book,'board','board');
sample();
one.resolve('ok');await one.answer;
sample();
two.resolve('ok');await two.answer;
sample();
thing.release();workspace.release();
data.sizes.push(book.size);
const before=w.count(api.CLEANUP_RERUNS);
const held=api.started(book,'card','board');
const done=api.untilQuiet(book,'card',async()=>{
  data.rounds.push(book.size);
  if(data.rounds.length===2){
    await book.run('card','board',async()=>true);
  }
},context);
await wait();
assert.deepEqual(data.rounds,[2]);
held.resolve('done');await held.answer;
await done;
data.reruns=w.count(api.CLEANUP_RERUNS)-before;
assert.equal(book.size,0);
const fixture=new URL('../hashish/testing/testdata/pi-thing-calls.json',import.meta.url);
const text=JSON.stringify(data,null,2)+'\n';
if(mode==='--write')writeFileSync(fixture,text);
else assert.equal(readFileSync(fixture,'utf8'),text);
console.log('Pi Things ran '+tests.length+' call tests and '+data.rounds.length+' cleanup rounds.');
