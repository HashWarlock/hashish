import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {chromium} from 'playwright';

const adapter=readFileSync(new URL('../../hashish/internal/canvas/indexeddb.js',import.meta.url),'utf8');

// A small runner for the assertion vocabulary used by the pinned source.
// The extra IndexedDB tests expect Vitest and a fake factory. Use the real
// browser factory in a new context and restore the one injected read fault.
function harness() {
  const ok=(condition,message)=>{if (!condition) throw Error(message||'Assertion failed');};
  function equal(actual,expected,partial=false,path='value') {
    if (Object.is(actual,expected)) return;
    if (actual && expected && typeof actual==='object' && typeof expected==='object') {
      const keys=Object.keys(expected);
      ok(Array.isArray(actual)===Array.isArray(expected),path+' container differs');
      if (!partial) ok(Object.keys(actual).length===keys.length,path+' key count differs');
      for (const key of keys) {
        ok(Object.hasOwn(actual,key),path+' missing '+key);
        equal(actual[key],expected[key],partial,path+'.'+key);
      }
      return;
    }
    throw Error(path+' expected '+String(expected)+' found '+String(actual));
  }
  async function rejected(promise,compare) {
    try {await promise;} catch(e){compare(e);return;}
    throw Error('Expected a rejection');
  }
  const assertions={
    ok,strictEqual:(a,b)=>ok(Object.is(a,b),'Expected '+String(b)+' found '+String(a)),
    greaterThan:(a,b)=>ok(a>b),deepEqual:equal,partialDeepEqual:(a,b)=>equal(a,b,true),
    rejects:(promise,message)=>rejected(promise,e=>ok(e instanceof Error&&e.message.includes(message),String(e))),
  };
  const expect=value=>({
    toBe:x=>assertions.strictEqual(value,x),toBeDefined:()=>ok(value!==undefined),
    toBeUndefined:()=>ok(value===undefined),toEqual:x=>equal(value,x),toContain:x=>ok(value.includes(x)),
    rejects:{
      toBe:err=>rejected(value,e=>assertions.strictEqual(e,err)),
      toMatchObject:x=>rejected(value,e=>{for (const key in x) equal(e[key],x[key]);}),
      toThrow:message=>assertions.rejects(value,message),
    },
  });
  const vi={spyOn(obj,key) {
    const previous=obj[key];
    return {mockImplementation(fn){obj[key]=fn;return {mockRestore(){obj[key]=previous;}};}};
  }};
  const additional=[];
  const it=(name,run)=>additional.push({name,run});
  const describe=(name,run)=>run();
  function IDBFactory(){return globalThis.indexedDB;}
  return {assertions,expect,vi,it,describe,IDBFactory,additional,FakeIDBObjectStore:globalThis.IDBObjectStore};
}

async function runPinned() {
  const {pi,IndexedDbStorage,reopeningWith,createStorageConformance,assertions,additional}=window.pinned;
  const passed=[];
  let switches=0;
  for (const mode of ['live','reopen','alternate']) {
    const cases=createStorageConformance({assertions,async withStorage(use){
      const name='case-'+passed.length;
      const db=await IndexedDbStorage.open(name);
      // Supply the unchanged Pi reopen wrapper with a factory that swaps
      // engines on every commit attempt. Reset the starting side per case.
      let current=IndexedDbStorage;
      const alternate={open(name,options) {
        current=current===pi?window.VroomIndexedDb:pi;
        switches++;
        return current.open(name,options);
      }};
      const ReopeningStorage=reopeningWith(mode==='alternate'?alternate:IndexedDbStorage);
      const store=mode==='live'?db:new ReopeningStorage(db,name,indexedDB);
      try {await use(store);}
      finally {await store.close({});await IndexedDbStorage.delete(name);}
    }});
    assertions.strictEqual(cases.length,32);
    for (const test of cases) {
      try {await test.run();}
      catch(e){throw Error(mode+' '+test.name+' — '+e.stack);}
      passed.push(mode+' '+test.name);
    }
  }
  for (const test of additional) {
    try {await test.run();}
    catch(e){throw Error(test.name+' — '+e.stack);}
    passed.push('indexeddb '+test.name);
  }
  return {passed,switches};
}

// Use two independently constructed databases, including both creation
// directions. Cross-read each durable prefix before appending the next one.
async function exchange() {
  const {assertions:a,pi}=window.pinned;
  const v=window.VroomIndexedDb;
  const doc={id:5,kind:'review',scope:{kind:'conversation',conversationId:1},history:'rewindable',fork:'asOf'};
  for (const [name,first,second] of [['pi-first',pi,v],['v-first',v,pi]]) {
    const receipts=[];
    const receive=(i,seq)=>receipts.push([i,seq]);
    const db=await first.open(name);
    a.strictEqual(await db.mintId(),2);
    await db.commit([[{type:'conversation',value:{id:1}},{type:'entry',value:{id:2,conversationId:1,kind:'note',head:2}},
      {type:'task',value:{id:3,conversationId:1,kind:'work',state:{status:'pending'},abortRequested:false,background:false}},
      {type:'submission',value:{id:4,conversationId:1,requestId:'first',status:'queued'}},
      {type:'document.create',record:doc,content:{kind:'base',version:1,value:{title:'Ship?',n:[1,2]}}}]],receive,{});
    await db.close({});
    const peer=await second.open(name);
    a.strictEqual(await peer.mintId(),6);
    a.strictEqual((await peer.submissionByRequest(1,'first',{})).id,4);
    a.strictEqual((await peer.findLatestHeadMarker(1,undefined,{})).id,2);
    a.strictEqual((await peer.scanTasks({status:'pending'},4,undefined,{})).items[0].id,3);
    await peer.commit([[{type:'document.change',id:5,content:{kind:'delta',version:1,
      ops:[['t',['title'],1],['a',['title'],'!'],['p',['n'],1,1,[9]],['m',['n'],[1,0]],['s',['ok'],true],['d',['ok']]]}},
      {type:'conversation',value:{id:7,parent:{conversationId:1,at:2}}}],
      [{type:'document.copy',record:{...doc,id:8,scope:{kind:'conversation',conversationId:7}},source:{id:5,at:2}}]],receive,{});
    await peer.close({});
    const restored=await first.open(name);
    a.strictEqual((await restored.entry(7,2,{})).commitSeq,1);
    a.deepEqual((await restored.document(5,1,{})).value,{title:'Ship?',n:[1,2]});
    a.deepEqual((await restored.document(8,'current',{})).value,{title:'hip?!',n:[9,1]});
    a.strictEqual(await restored.mintId(),9);
    a.deepEqual(receipts,[[0,1],[0,2],[1,3]]);
    await restored.close({});
    await first.delete(name);
  }
}

export async function compareStorage({shared,storage,cases,extras,reopen}) {
  const browser=await chromium.launch({executablePath:process.env.CHROMIUM_PATH});
  try {
    let expected;
    for (const implementation of ['Pi','Vroom']) {
      const context=await browser.newContext({serviceWorkers:'block'});
      try {
        const page=await context.newPage();
        const errors=[];
        page.on('pageerror',e=>errors.push(e.message));
        await page.route('**/*',route=>route.request().url()==='http://127.0.0.1:31337/'?
          route.fulfill({contentType:'text/html',body:'<!doctype html><title>Private storage test</title>'}):route.abort());
        await page.goto('http://127.0.0.1:31337/');
        await page.addScriptTag({content:adapter});
        // Source comes only from fixed blobs in the validated checkout.
        await page.addScriptTag({content:`(()=>{
          ${shared}
          const pi=(()=>{${storage}
            return IndexedDbStorage;})();
          const IndexedDbStorage=${implementation==='Pi'?'pi':'globalThis.VroomIndexedDb'};
          const {assertions,additional,it,describe,vi,expect,IDBFactory,FakeIDBObjectStore}=(${harness})();
          const createStorageConformance=(()=>{${cases}
            return createStorageConformance;})();
          const context=BACKGROUND_CONTEXT;
          const reopeningWith=IndexedDbStorage=>{${reopen}
            return ReopeningStorage;};
          ${extras}
          globalThis.pinned={pi,IndexedDbStorage,reopeningWith,createStorageConformance,assertions,additional};
        })();`});
        assert.deepEqual(errors,[]);
        const {passed,switches}=await page.evaluate(runPinned);
        assert.equal(passed.length,105);
        assert.ok(switches>32);
        if (expected) assert.deepEqual(passed,expected);
        else expected=passed;
        console.log(implementation,'32 live, 32 reopened, 9 IndexedDB cases and 32 alternating cases passed with',switches,'engine switches');
        if (implementation==='Vroom') {
          await page.evaluate(exchange);
          console.log('Pi → Vroom → Pi and Vroom → Pi → Vroom passed');
        }
        assert.deepEqual(errors,[]);
      } finally {await context.close();}
    }
    for (const name of expected) console.log('Passed on both:',name);
  } finally {await browser.close();}
}
