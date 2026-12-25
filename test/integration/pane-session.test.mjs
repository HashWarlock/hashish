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
  assert.ok(bytes.length<=8192);
  assert.equal(createHash('sha256').update(bytes).digest('hex'),script.match(/SHA-256 (\w+)/)[1]);
  assert.deepEqual(WebAssembly.Module.imports(new WebAssembly.Module(bytes)),[]);
  assert.ok(Object.isFrozen(globalThis.VroomSession));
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
