// Replay the pinned caller tests and preserve the inputs and answers of
// every original assertion for the V implementation. Identity descriptors
// here are synthetic metadata and never carry sign-ins or bearer tokens.
import assert from 'node:assert/strict';
import {readFileSync,writeFileSync} from 'node:fs';
import {source,part,compile,revision,mode} from './vroom-people-conformance.mjs';

const callers=source('src/things/callers.ts');
const contract=source('src/things/contract.ts');
const tests=source('test/things/callers.test.ts');
const api=compile([
  part(contract,'export function callerKeyOf(','\n}\n')+'\n}',
  part(contract,'export const NEW_AGENTS =',';')+';',
  part(callers,'export const SERVER:'),
].join('\n'),{
  THINGS_PLUGIN:'pi.things',
  invalid:()=>Object.assign(Error('Invalid caller key'),{code:'invalid'}),
},'{callerOfKey,askerOfKey,callerOfPrincipal,callerOf,callerKeyOf,sourceOfPrincipal,actorOfPrincipal,actsAs}');
const cases=[],titles=[];
const record=method=>input=>{
  const row={method,input:JSON.stringify(input),answer:'',refused:false};
  try{
    const result=api[method](input);
    row.answer=JSON.stringify(result);
    assert.ok(row.answer);
    return result;
  }catch(error){
    if(error.code!=='invalid')throw error;
    row.refused=true;
    throw error;
  }finally{cases.push(row);}
};
const identity=x=>x;
compile(part(tests,'describe("callers"'),{
  assert,ids:{person:identity,session:identity,thing:identity,plugin:identity},
  callerOfKey:record('callerOfKey'),callerOfPrincipal:record('callerOfPrincipal'),callerOf:record('callerOf'),
  describe:(_,fn)=>fn(),it:(name,fn)=>{fn();titles.push(name);},
  isChordError:(err,code)=>err.code===code,
},'null');
assert.equal(titles.length,2);
const original=cases.length;
assert.equal(original,11);

for(const principal of [{kind:'person',person:'ann',name:'Ann'},{kind:'worker',session:'s1'},{kind:'server'}]){
  const caller=record('callerOfPrincipal')(principal);
  const key=record('callerKeyOf')(caller);
  assert.deepEqual(record('callerOfKey')(key),caller);
  assert.deepEqual(record('askerOfKey')(key),caller);
  const actor=record('actorOfPrincipal')(principal);
  assert.deepEqual(record('sourceOfPrincipal')(principal),record('actsAs')(actor));
  assert.deepEqual(record('callerOf')(actor),caller);
}
for(const by of [{kind:'manual'},{kind:'invite',invite:'inv'},{kind:'thing',thing:'file'},
  {kind:'plugin',plugin:'pi.sign-in',name:'radius'},{kind:'plugin',plugin:'source'},
  ...['owner','maker','own-agents'].map(as=>({kind:'system',as}))]){
  record('callerOf')(by);record('actsAs')(by);
}
record('askerOfKey')('agents');
for(const key of ['agents','group:staff','agent:s1','person/ann','server:ann',' server','']){
  assert.throws(()=>record('callerOfKey')(key),err=>err.code==='invalid');
}
const file=new URL('../hashish/testing/testdata/pi-thing-callers.json',import.meta.url);
const data=JSON.stringify({revision,titles,original,cases})+'\n';
if(mode==='--write')writeFileSync(file,data);
else assert.equal(readFileSync(file,'utf8'),data,'Pinned Things caller mappings differ');
console.log('Caller identities |',titles.length,'original tests,',original,'original calls,',
  cases.length-original,'additional calls,',cases.filter(c=>c.refused).length,'refusals');
