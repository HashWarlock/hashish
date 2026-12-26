import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {readFileSync} from 'node:fs';
import test from 'node:test';

const asset=new URL('../../hashish/internal/canvas/session.js',import.meta.url);
await import(asset);
const {choice,command}=globalThis.VroomSession;

test('Vroom session choices load a bounded V module without imports',()=>{
  const script=readFileSync(asset,'utf8');
  const bytes=Buffer.from(script.match(/atob\('([^']+)'\)/)[1],'base64');
  assert.ok(bytes.length<=10240);
  assert.equal(createHash('sha256').update(bytes).digest('hex'),script.match(/SHA-256 (\w+)/)[1]);
  assert.deepEqual(WebAssembly.Module.imports(new WebAssembly.Module(bytes)),[]);
  assert.ok(Object.isFrozen(globalThis.VroomSession));
});

test('V probes only a visible, authorized, unblocked room without another probe in flight',()=>{
  const {follow_probe}=globalThis.VroomSession;
  const ready=[true,true,false,true,false];
  for (let mask=0;mask<32;mask++) {
    const flags=ready.map((_,i)=>Boolean(mask & (1<<i)));
    assert.equal(follow_probe(...flags),Number(flags.every((flag,i)=>flag===ready[i])));
  }
  for (let i=0;i<ready.length;i++) {
    for (const bad of [undefined,null,0,1,'1',{},[],NaN]) {
      const flags=[...ready];
      flags[i]=bad;
      assert.equal(follow_probe(...flags),0);
    }
  }
});

test('V accepts only an empty follow reply or the exact next revision without wraparound',()=>{
  const {follow_reply}=globalThis.VroomSession;
  const min=-2147483648,max=2147483647;
  for (const valid of [true,false]) for (const since of [min,-1,0,1,42,max-1,max]) {
    for (const count of [min,-1,0,1,2,max]) {
      for (const revision of [min,-1,0,1,2,41,42,43,44,max-1,max]) {
        let expected=-1;
        if (valid && since>=1) {
          if (count===0 && revision===0) expected=0;
          if (count===1 && revision===since+1) expected=1;
        }
        assert.equal(follow_reply(valid,since,count,revision),expected);
      }
    }
  }
});

test('the follow bridge rejects coercion, fractional values and i32 aliases before calling V',()=>{
  const {follow_reply}=globalThis.VroomSession;
  for (const reply of [[true,1,0,0],[true,1,1,2]]) {
    for (const bad of [null,undefined,1,'1',{},[]]) assert.equal(follow_reply(bad,...reply.slice(1)),-1);
    for (const i of [1,2,3]) {
      const n=reply[i];
      for (const bad of [undefined,null,Boolean(n),String(n),[n],BigInt(n),NaN,Infinity,-Infinity,
                         n+0.5,n+2**32,n-2**32,Number.MAX_SAFE_INTEGER,2**53]) {
        const args=[...reply];
        args[i]=bad;
        assert.equal(follow_reply(...args),-1);
      }
    }
  }
});

test('V confirms tool edits only for pending searches and clears without extra words',()=>{
  const {tools}=globalThis.VroomSession;
  for (let pending=-1;pending<=6;pending++) for (let verb=-1;verb<=6;verb++) {
    for (const bytes of [-1,0,1,499,500,501,2147483647]) {
      const permitted=verb===2 ? bytes>0 && bytes<=500 :
        bytes===0 && ([1,3,5].includes(verb) || verb===4 && [2,3].includes(pending));
      assert.equal(tools(verb,bytes,pending),permitted?verb:0);
    }
  }
});

test('V chooses parent, draft, room setting and sole provider in order without redirecting a revoked selection',()=>{
  for(let count=0;count<=8;count++) {
    for(let saved=-2;saved<=count+1;saved++) for(let draft=-2;draft<=count+1;draft++) {
      for(let parent=-1;parent<=count+1;parent++) {
        const invalid=[saved,draft,parent].some(n=>n>count) || saved < -1 || draft < -1 || parent < 0;
        const expected=invalid ? -1 : parent || Math.max(0,draft || saved || Number(count===1));
        assert.equal(choice(count,saved,draft,parent),expected);
      }
    }
  }
  assert.equal(choice(-1,0,0,0),-1);
});

test('V requires an open provider list to propose and a pending choice to confirm',()=>{
  for(let count=0;count<=8;count++) for(let pending=-3;pending<=count+1;pending++) {
    for(let verb=0;verb<7;verb++) for(let number=-1;number<=count+1;number++) {
      const listed=count>0 && pending>=-1 && pending<=count;
      const request=verb===1 || verb===5 || (listed && (verb===3 || (verb===4 && pending>=0)));
      const numbered=listed && verb===2 && number>0 && number<=count;
      const result=command(verb,number,count,pending);
      assert.equal(result,numbered || (request && !number) ? verb : 0);
    }
  }
});

test('the V session resolves every nonempty level offer and rejects invalid ranks and masks',()=>{
  const {thinking,levels}=globalThis.VroomSession;
  assert.deepEqual(levels,['off','minimal','low','medium','high','xhigh','max']);
  assert.ok(Object.isFrozen(levels));
  for(let mask=1;mask<128;mask++){
    const offered=levels.map((_,i)=>i+1).filter(rank=>mask&(1<<(rank-1)));
    for(let rank=1;rank<=7;rank++) {
      const expected=offered.find(n=>n>=rank)??offered.at(-1);
      assert.equal(thinking(rank,mask),expected);
    }
    for(const rank of [-2147483648,-1,0,8,2147483647]) assert.equal(thinking(rank,mask),0);
  }
  for(const mask of [-2147483648,-1,0,128,255,2147483647]) assert.equal(thinking(4,mask),0);
});

test('private summary timers apply the native V checkpoint rule',()=>{
  const {retryWait}=globalThis.VroomSession;
  const data=JSON.parse(readFileSync(new URL('../../sdk/extension/testdata/pi-provider-delay.json',import.meta.url)));
  let checked=0;
  for(const {local,cap,waits} of data.schedule) {
    data.cases.forEach(({hint},i)=>{
      const saved=hint>local || hint>60000;
      const actual=retryWait(local,cap,saved?hint:0,saved,true);
      assert.equal(actual,waits[i]);
      checked++;
    });
  }
  assert.equal(checked,112);
  for(const bad of [-1,0,1,2000,3001,1.5,2**32+2500,Infinity,NaN,null,{},'2500']) {
    assert.equal(retryWait(2000,3000,bad,true,true),0);
  }
  assert.equal(retryWait(2000,3000,2500,true,false),0);
  assert.equal(retryWait(2000,3000,2500,false,true),0);
  assert.equal(retryWait(2000,3000,0,false,false),2000);
});
