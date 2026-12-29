// Replay Pi's own return suite and record each public operation, including
// isolated receivers, repeated close, malformed queries and cancellation.
import {addAbortListener,getEventListeners} from 'node:events';
import assert from 'node:assert/strict';
import {source,evaluate,save} from './lib-pinned-roam.mjs';

const Original=evaluate(source('plugins/auth/oauth-returns.ts'),{addAbortListener},'OAuthReturns');
const tests=[],cases=[];
let prepare,actions,receivers,handles;
class Measured {
  #index=receivers++;
  #original=new Original();
  #signals=new Map();
  expect({state,redirectUrl},signal){
    const op={op:'expect',site:this.#index,state,url:redirectUrl,aborted:signal.aborted};
    actions.push(op);
    let pending;
    try{pending=this.#original.expect({state,redirectUrl},signal);}
    catch(e){op.refused=true;throw e;}
    const handle=handles++;
    this.#signals.set(state,signal);
    op.handle=handle;
    pending.response.then(result=>{
      op.result=result??{};
    });
    return {response:pending.response,close:()=>{
      actions.push({op:'close',site:this.#index,handle});
      pending.close();
    }};
  }
  receive(request){
    const {origin,path,query}=request;
    const state=query.get('state')??'';
    const aborted=this.#signals.get(state)?.aborted??false;
    const outcome=this.#original.receive(request);
    actions.push({op:'receive',site:this.#index,state,origin,path,query:query.toString(),aborted,outcome});
    return outcome;
  }
}

evaluate(source('plugins/auth/test/oauth-returns.test.ts'),{
  getEventListeners,assert,OAuthReturns:Measured,describe:(_,fn)=>fn(),
  beforeEach:fn=>{prepare=fn;},it:(name,fn)=>tests.push({name,fn})
});
for(const {name,fn} of tests){
  actions=[];receivers=0;handles=0;
  prepare();
  await fn();
  await Promise.resolve();
  for(const a of actions)if(a.op==='expect' && !a.refused)assert.ok(a.result);
  cases.push({name,receivers,actions});
}
assert.equal(cases.length,10);
save('internal/auth/testdata/pi-returns.json',{cases});
console.log(cases.length,'pinned tests,',cases.flatMap(c=>c.actions).length,'receiver operations');
