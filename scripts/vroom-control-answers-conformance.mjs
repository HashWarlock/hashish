// Capture the actual inputs and outputs of the original answer callbacks.
// All CLI text and outcome decisions are independently reconstructed in V.
import assert from 'node:assert/strict';
import {evaluate,save} from './lib-pinned-roam.mjs';
import {ids,suite} from './lib-pinned-failures.mjs';
import {file,answers,outcomes} from './lib-pinned-source-control.mjs';

const tests=suite(),cases=[];
let sample;
const functions={};
for(const [name,fn] of Object.entries({...answers,...outcomes})){
  functions[name]=(...args)=>{
    const labels={};
    if(name==='applyAnswer'&&args[2]){
      const named=args[2];
      args[2]=s=>(labels[s]=named(s));
    }
    const result=fn(...args);
    let input=args[0],expected=result,restart='';
    if(name==='applyAnswer'){
      expected={lines:result.lines,failed:outcomes.recordFailed(input)};
      restart=args[1];
    }
    if(name==='sourceAnswer')restart=args[1];
    if(name==='sourceRowLines'){input={rows:input};expected={lines:result,failed:false}}
    if(name==='restartedText'){input={failed:input,log:args[1]};expected={lines:[result],failed:false}}
    if(typeof result==='boolean')expected={failed:result,lines:[]};
    sample.calls.push({name,input,restart,labels,expected});
    return result;
  };
}
evaluate(file('test/answer.test'),{...tests.scope,...functions,ids:{...ids,plugin:x=>x}});
await tests.execute(meta=>{sample={...meta,calls:[]}},()=>cases.push(sample));
assert.equal(cases.length,12);
assert.ok(cases.every(c=>c.calls.length>0));
save('internal/roomplugins/testdata/pi-control-answers.json',{cases});
console.log('Pi control answers',cases.length,'callbacks,',cases.flatMap(c=>c.calls).length,'observations');
