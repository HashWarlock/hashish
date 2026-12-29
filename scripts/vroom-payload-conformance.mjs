// Execute the pinned Chord values tests and record the payloads at the
// owner boundary. The wrapper supplies test assertions and error tagging.
import assert from 'node:assert/strict';
import {chord,part,load,fixture} from './vroom-provider-fixtures.mjs';

const invalid=(reason,message)=>Object.assign(new Error(message),{kind:'invalid',reason});
const values=chord('src/link/values');
const impl=load(part(values,'const STRICT_UTF8 ='),
  '{payloadPart,jsonPart,parsePart,parsePayload,resolveSegments}',{invalid});
const parts=[],bad=[],cases=[];
function payloadPart(value,marked){
  const result=impl.payloadPart(value,marked);
  parts.push({text:result.json,marked,segments:(result.segments??[]).map(v=>Buffer.from(v).toString('hex'))});
  return result;
}
function resolveSegments(value,segments){
  try{return impl.resolveSegments(value,segments);}
  catch(e){
    bad.push(JSON.stringify(value));
    throw e;
  }
}
function it(name,run){
  run();
  cases.push(name);
}
it.each=rows=>(name,fn)=>{for(const row of rows)it(name.replace('%s',row[0]),()=>fn(...row));};
const expect=value=>({
  toBe:other=>assert.equal(value,other),
  toEqual:other=>assert.deepEqual(value,other),
  toThrow:message=>assert.throws(value,e=>!message||e.message.includes(message))
});
const suite=part(chord('test/link/values.test'),'describe("parts"');
load(suite,'true',{...impl,payloadPart,resolveSegments,it,describe:(_,run)=>run(),expect,
  isChordError:(err,kind)=>err?.kind===kind});
assert.equal(cases.length,10);
assert.equal(bad.length,3);
for(const value of [JSON.parse('{"__proto__":7}'),{a:[]},[],null,42,false,{'$': '🌻'}])payloadPart(value,true);
payloadPart({data:Uint8Array.of(0,255,10,0),empty:new Uint8Array(),meta:[{},null]},true);
payloadPart(JSON.parse('{"$bytes":"plain","raw":{"$bytes":42}}'),false);
payloadPart({['__proto__']:Uint8Array.of(8,0,1)},true);
const shared=Uint8Array.of(0,255);
const resolved=impl.parsePayload('[{"$bytes":0},{"$bytes":0}]',[shared]);
assert.equal(resolved[0],resolved[1]);
for(const index of [-1,1.5,4294967296,false,null,{},[]]){
  assert.throws(()=>resolveSegments({data:{$bytes:index}},[shared]));
}
for(const row of parts){
  const segments=row.marked?row.segments.map(v=>new Uint8Array(Buffer.from(v,'hex'))):undefined;
  const copy=impl.parsePayload(new TextEncoder().encode(row.text),segments);
  const after=impl.payloadPart(copy,row.marked);
  assert.equal(after.json,row.text);
  assert.deepEqual(after.segments,segments);
}
fixture('internal/chord/testdata/pi-payload.json',{cases,parts,bad});
console.log(cases.length,'original Chord tests,',parts.length,'round trips and',bad.length,'malformed references');
