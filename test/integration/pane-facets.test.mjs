import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {readFileSync} from 'node:fs';
import test from 'node:test';

const asset=new URL('../../hashish/internal/canvas/facets.js',import.meta.url);
const script=readFileSync(asset,'utf8');
const bytes=Buffer.from(script.match(/atob\('([^']+)'\)/)[1],'base64');
const compiled=new WebAssembly.Module(bytes);

test('registered facet decisions run in bounded V WebAssembly without imports',()=>{
  assert.ok(bytes.length<=2560);
  assert.equal(createHash('sha256').update(bytes).digest('hex'),script.match(/SHA-256 (\w+)/)[1]);
  assert.deepEqual(WebAssembly.Module.imports(compiled),[]);
  assert.doesNotMatch(script,/\beval\s*\(|\bFunction\s*\(|\.innerHTML\b|\.textContent\b/);
});

test('all 72 browser decision combinations require complete registration, access and validity',()=>{
  const {exports:v}=new WebAssembly.Instance(compiled);
  const gates={facet_register:4,facet_loaded:3,facet_require:2,facet_export:2,facet_contribution:3,facet_mount:5};
  let total=0;
  for (const [name,count] of Object.entries(gates)) {
    assert.equal(v[name].length,count,name);
    for (let n=0;n<2**count;n++) {
      const flags=Array.from({length:count},(_,i)=>Boolean(n & (1<<i)));
      assert.equal(v[name](...flags),Number(flags.every(Boolean)),name+' '+JSON.stringify(flags));
      total++;
    }
  }
  assert.equal(total,72);
});
