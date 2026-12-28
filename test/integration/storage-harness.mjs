// A small runner for the assertion vocabulary used by the pinned source.
// The extra IndexedDB tests expect Vitest and a fake factory. Use the real
// browser factory in a new context and restore the one injected read fault.
export function harness() {
  const ok=(condition,message)=>{if (!condition) throw Error(message||'Assertion failed');};
  function equal(actual,expected,partial=false,path='value') {
    if (Object.is(actual,expected)) return;
    if (actual && expected && typeof actual==='object' && typeof expected==='object') {
      if (expected instanceof Uint8Array) ok(actual instanceof Uint8Array,path+' expected Uint8Array');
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
    rejects:(promise,message)=>rejected(promise,e=>{
      if (typeof message==='function') ok(e instanceof message,String(e));
      else ok(e instanceof Error&&e.message.includes(message??''),String(e));
    }),
  };
  const expect=value=>({
    toBe:x=>assertions.strictEqual(value,x),toBeDefined:()=>ok(value!==undefined),
    toBeTruthy:()=>ok(!!value),toBeGreaterThan:x=>assertions.greaterThan(value,x),
    toMatchObject:x=>equal(value,x,true),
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
