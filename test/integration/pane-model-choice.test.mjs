import assert from 'node:assert/strict';
import test from 'node:test';
import '../../hashish/internal/canvas/session.js';
import '../../hashish/internal/canvas/reader.js';

const {ModelChoice,shownPick,levelPicked}=globalThis.VroomReader;
const A={provider:'models',model:'p',thinking:'medium'};
const B={...A,thinking:'high'};
const C={...A,model:'q'};
const flush=()=>new Promise(resolve=>setImmediate(resolve));

function picker(saved=A){
  const calls=[],changes=[];
  const row={scope:{},saved,read:true,configure:true,
    refusal:(choice,level)=>level?'Level '+choice.thinking:'Model '+choice.model,
    set:choice=>new Promise((accept,reject)=>calls.push({choice,accept,reject}))};
  const view=new ModelChoice(()=>row,()=>changes.push(view.state));
  return {calls,row,changes,view};
}

test('only the latest refusal rolls back the displayed model',async()=>{
  const {calls,view,row}=picker();
  assert.equal(view.choose(B),true);
  assert.equal(view.choose(C),true);
  assert.deepEqual(calls.map(entry=>entry.choice),[B,C]);
  calls[0].reject(Error('sensitive server message'));
  await flush();
  assert.deepEqual(view.state.chosen,C);
  const previous=view.state.notice;
  assert.equal(previous.text,'Level high');
  row.refusal=choice=>'No longer available '+choice.model;
  calls[1].accept(false);
  await flush();
  previous.onClose();
  assert.equal(view.state.notice.text,'Level high; No longer available q');
  assert.deepEqual(view.state.chosen,A);
  view.state.notice.onClose();
  assert.equal(view.state.notice,undefined);
});

test('acceptance removes a repeated predecessor before a later external edit',async()=>{
  const {calls,view,row}=picker();
  view.choose(B);
  view.choose(A);
  calls[1].accept();
  await flush();
  row.saved=B;
  assert.deepEqual(view.state.chosen,B);
  calls[0].accept();
  await flush();
  assert.deepEqual(view.state.chosen,B);
  assert.equal(view.state.notice,undefined);
});

test('saved choices can catch up in order and a third-party edit ends the override',async()=>{
  const {calls,view,row}=picker(null);
  view.choose(A);
  view.choose(B);
  row.saved={...A};
  assert.deepEqual(view.state.chosen,B);
  row.saved=C;
  assert.deepEqual(view.state.chosen,C);
  row.saved=null;
  calls[0].accept();
  calls[1].accept();
  await flush();
  assert.equal(view.state.chosen,null);
  assert.equal(shownPick({choice:A,over:[undefined]},null),undefined);
  assert.equal(levelPicked(null,A),false);
});

test('detachment, logout, revoked read and loss of Configure suppress late replies',async()=>{
  for(const lose of ['close','scope','read','configure','setter']){
    const {calls,view,row,changes}=picker();
    const stale=view.state.choose;
    stale(B);
    if(lose==='close')view.close();
    else if(lose==='scope')row.scope={};
    else if(lose==='setter')row.set=undefined;
    else row[lose]=false;
    assert.equal(stale(C),false);
    const current=view.state.chosen;
    assert.deepEqual(current,['configure','setter'].includes(lose)?A:undefined);
    row.read=row.configure=true;
    calls[0].reject(Error('private'));
    await flush();
    assert.equal(changes.length,1);
    assert.equal(view.state.notice,undefined);
    if(!['configure','setter'].includes(lose))assert.equal(stale(C),false);
  }
});

test('an exception during a pick restores the saved model without exposing error details',async()=>{
  const {row,view}=picker();
  row.set=()=>{throw Error('sensitive transport message');};
  assert.ok(view.choose(C));
  await flush();
  assert.equal(view.state.notice.text,'Model q');
  assert.deepEqual(view.state.chosen,A);
});

test('choice snapshots exclude unknown fields, reject invalid IDs and preserve exact limits',()=>{
  const {calls,view}=picker();
  for(const invalid of [undefined,null,{}, {...A,provider:''},{...A,model:2},
    {...A,provider:'a'.repeat(201)},{...A,model:'b'.repeat(201)},{...A,thinking:'debug'}]){
    assert.equal(view.choose(invalid),false);
  }
  const value={...C,private:'hidden',provider:'a'.repeat(200)};
  assert.ok(view.choose(value));
  value.model='mutated';
  assert.ok(Object.isFrozen(calls[0].choice));
  assert.deepEqual(calls[0].choice,{...C,provider:'a'.repeat(200)});
  assert.equal(calls.length,1);
  view.close();
});

test('the command receives label text alone and still requires a valid send focus',()=>{
  const {compactAsked,compactFocus}=globalThis.VroomSession;
  const part={kind:'mention',label:'Design',subject:{secret:'private'}};
  assert.deepEqual(compactAsked(['/comp','act ',part]),{instructions:'@Design'});
  assert.equal(compactAsked(['/compact ',{label:'hidden'}]),undefined);
  assert.equal(compactAsked(['/compact ',{kind:'mention',label:1}]),undefined);
  assert.equal(compactAsked([part,' /compact']),undefined);
  const long=compactAsked(['/compact ','a'.repeat(257)]);
  assert.equal(compactFocus(long.instructions),false);
});
