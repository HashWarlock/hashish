import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {readFileSync} from 'node:fs';
import test from 'node:test';
import {runInNewContext} from 'node:vm';

const asset = new URL('../../hashish/internal/canvas/mentions.js', import.meta.url);
const source = readFileSync(asset, 'utf8');
await import(asset);
const {token, rank, complete} = globalThis.VroomMentions;
const stages = ['plan','design','build','verify','release','operate','respond','retire'];
const atEnd = text => token(text, text.length, text.length);

test('the bounded V file matcher exposes only the file picker operations over a numeric bridge', () => {
  const bytes = Buffer.from(source.match(/atob\('([^']+)'\)/)[1], 'base64');
  assert.ok(bytes.length <= 20480);
  assert.equal(createHash('sha256').update(bytes).digest('hex'), source.match(/SHA-256 (\w+)/)[1]);
  const imports = WebAssembly.Module.imports(new WebAssembly.Module(bytes));
  assert.deepEqual(imports.map(x => x.module+'.'+x.name).sort(), ['mentions.offer','mentions.unit']);
  assert.ok(imports.every(x => x.kind === 'function'));
  assert.ok(Object.isFrozen(globalThis.VroomMentions));
  assert.deepEqual(Object.keys(globalThis.VroomMentions).sort(), ['complete','move','rank','token']);
});

test('V wraps keyboard focus within every allowed result count and rejects invalid positions', () => {
  const {move} = globalThis.VroomMentions;
  for (let count=0; count<=21; count++) {
    for (let current=-1; current<=count; current++) {
      for (let step=-2; step<=2; step++) {
        const valid=count<=20 && current>=0 && current<count && Math.abs(step)===1;
        assert.equal(move(current,count,step),valid?(current+step+count)%count:-1);
      }
    }
  }
  for (const n of [NaN,1.25,2**32+1,'1',null,undefined]) {
    assert.equal(move(0,n,1), -1);
    assert.equal(move(n,3,1), -1);
    assert.equal(move(0,3,n), -1);
  }
});

test('the trigger returns only the current fragment at a UTF-16 caret, including bare @ and an exact stage', () => {
  const lead = '🔎 Check @verify/a.md\n🚦 ';
  for (const query of ['', 'de', 'dEsIgN/', 'BuILd/API-v1_2.j', '.md']) {
    const caret = lead.length + 1 + query.length;
    const text = lead + '@' + query + 'tail after caret';
    assert.deepEqual(token(text, caret, caret), {start:lead.length, end:caret, query});
  }
  const prior = '🔍'.repeat(100_000)+'\t';
  const query = 'plan/'+'x'.repeat(56)+'.md';
  const text = prior+'@'+query;
  assert.deepEqual(atEnd(text), {start:prior.length, end:text.length, query});
  assert.equal(atEnd(text+'x'), null);
  assert.equal(atEnd(prior+'x@'+query), null);
  for (const separator of [' ', '\t', '\n', '\r', '\u00a0', '\u2028', '\u3000']) {
    assert.deepEqual(atEnd(separator+'@'), {start:1,end:2,query:''});
  }
});

test('spaces dismiss @ and ambiguous, selected and unsafe fragments stay literal', () => {
  for (const text of ['', 'plain text', 'a@b.example','é@plan','@@plan','@a@b','@ @ ','@ ', '@plan ',
    '@build/wri te','@\n',' @\t','\\@file','.@file','@🔥','@file\0', '@.\\note','@/etc',
    '@C:/notes','@../log','@plan/.','@plan/../secret','@plan//ref','@plan/f.md/x','@plan\\x',
    '@plan/%2f','@plan/~','@build/etc..md','@unknown/file','@pla/','@plan/name?']) {
    assert.equal(atEnd(text), null, JSON.stringify(text));
  }
  for (const args of [['@a',1,2],['@a',2,1],['@a',-1,-1],['@a',3,3],['@a',1.2,1.2],
    ['@a','2','2'],['@a',2],['@a',NaN,NaN],[null,0,0]]) {
    assert.equal(token(...args), null);
  }
});

test('only portable lowercase files in the eight lifecycle stages may be offered', () => {
  const good = stages.map((stage,i) => stage + '/a1_b-2.' + ['md','txt','json'][i%3]);
  good.push('plan/'+'x'.repeat(56)+'.md','build/coma.md','plan/0.md','verify/lpt10.json');
  const bad = [null, {}, 1, 'other/any.md','build/','PLAN/x.md','plan/.md','plan/-x.md','plan/_x.txt',
    'plan/α.md','plan/Upper.md','plan/x.MD','build/x.md\n','build/ok.md\0','plan/too.many.md',
    'build/x/y.json','build/../x.json','build\\x.md','/plan/x.md','plan/x.exe','plan/a%2fb.md',
    'plan/'+'x'.repeat(57)+'.md', ...['con','prn','nul','aux','lpt0','com1','lpt9'].map(s => 'build/'+s+'.txt')];
  assert.deepEqual(complete('', [...bad,...good,...good.slice(0,2)]), good.toSorted());
  for (const stage of stages) {
    assert.deepEqual(complete(stage.toUpperCase()+'/',good), good.filter(p => p.startsWith(stage+'/')).sort());
  }
});

test('ASCII scoring keeps path, word, substring, punctuation and in-order matches distinct', () => {
  for (const [query,label,score] of [
    ['  ','anything',1], [' ReLeAsE ','release',100], ['rel','release notes',80],
    ['chec rel','release checklist',60], ['ease','release',50], ['rck','release checklist',5],
    ['ab','a'+'x'.repeat(62)+'b',1], ['a/b','a-b',0], ['..','plan/a.md',0], ['...','Wait...',50],
    ['bad','release',0], ['a'.repeat(65),'a'.repeat(65),0], [null,'valid',0],
  ]) assert.equal(rank(query,label), score, JSON.stringify({query,label}));
});

test('full-path search and exact stage completion rank only the intended labels', () => {
  const paths = Object.freeze(['design/api.md','build/rapid.txt','plan/api-gate.md','build/pipeline.json',
    'build/fast_api.txt','operate/action-policy-id.md','plan/design.md','respond/api.md']);
  assert.deepEqual(complete('API',paths), ['build/fast_api.txt','design/api.md','plan/api-gate.md',
    'respond/api.md','build/rapid.txt','operate/action-policy-id.md']);
  assert.deepEqual(complete('BuIlD/Api',paths), ['build/fast_api.txt','build/rapid.txt']);
  assert.deepEqual(complete('design/',paths), ['design/api.md']);
  assert.deepEqual(complete('design/plan',paths), []);
  for (const q of ['a a', ' build', 'BUILD/ ', '@', 'buil/', 'other/api', '/api','design//api',
    'design/../x','build/./api','a'.repeat(65),null,{}]) assert.deepEqual(complete(q,paths), []);
});

test('selection is distinct and order independent, stops at 20 and rejects an oversized manifest', () => {
  const paths = Array.from({length:63},(_,i) => 'build/a'+String(i).padStart(2,'0')+'.md');
  const best = 'build/a.md';
  const expected = [best, ...paths.slice(0,19)];
  assert.deepEqual(complete('build/a.md',[...paths,best]), expected);
  assert.deepEqual(complete('',[...paths,best].toReversed()), expected);
  assert.deepEqual(complete('',[best,best,...paths.slice(0,40)]), expected);
  assert.deepEqual(complete('',[best,best,...paths]), []);
  assert.deepEqual(complete('',null), []);
  assert.deepEqual(complete('',[]), []);
});

test('file mention benchmark checks every transition against a 64-path manifest without growing WebAssembly memory', () => {
  // Observe this instance without exposing linear memory on the public API.
  let memory;
  class Instance extends WebAssembly.Instance {
    constructor(...args) {
      super(...args);
      memory = this.exports.memory;
    }
  }
  const context = {atob, WebAssembly:{Module:WebAssembly.Module, Instance}};
  runInNewContext(source, context);
  const engine = context.VroomMentions;
  const before = memory.buffer.byteLength;
  const leaves = ['api-check.md','blueprint.json','quality-gate.md','roadmap.md','release-notes.md',
    'task_1.txt','timeout.md','weekly-review.md'];
  const paths = Object.freeze(stages.flatMap(s => leaves.map(n => s+'/'+n)));
  const sorted = paths.toSorted();
  const quality = sorted.filter(p => p.endsWith('/quality-gate.md'));
  const cases = [
    ['bare','',sorted.slice(0,20)],
    ['prefix','build',sorted.filter(p => p.startsWith('build/'))],
    ['word','quality',quality],
    ['subsequence','qlg',quality],
    ['stage','design/re',['design/release-notes.md','design/weekly-review.md']],
    ['miss','zzz',[]],
  ].map(([name,query,expected]) => ({name,query,expected,text:'Review 🔎 @'+query,times:[]}));
  const warmup = 20, samples = 100;
  // Rotate the starting input each round. Time one synchronous token +
  // completion. Assertions and the nearest-rank summary run outside it.
  for (let round=0; round<warmup+samples; round++) {
    for (let n=0; n<cases.length; n++) {
      const item = cases[(round+n)%cases.length];
      const caret = item.text.length;
      const start = process.hrtime.bigint();
      const match = engine.token(item.text,caret,caret);
      const result = engine.complete(match.query,paths);
      const elapsed = process.hrtime.bigint()-start;
      assert.equal(match.query,item.query);
      assert.deepEqual(Array.from(result),item.expected);
      if (round >= warmup) item.times.push(Number(elapsed)/1e6);
    }
  }
  assert.equal(memory.buffer.byteLength,before);
  const workloads = {};
  for (const {name,times} of cases) {
    times.sort((a,b) => a-b);
    assert.equal(times.length,samples);
    const at = percent => times[Math.ceil(percent*samples/100)-1];
    workloads[name] = {p50Ms:at(50),p95Ms:at(95),maxMs:at(100)};
  }
  console.log('Vroom file mention benchmark '+JSON.stringify({
    platform:process.platform,arch:process.arch,samples,warmup,paths:paths.length,units:'ms',memoryBytes:before,workloads,
  }));
});
