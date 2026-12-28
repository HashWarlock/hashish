const names=Object.keys(schema.stores);
const max=Number.MAX_SAFE_INTEGER;
const integer=Number.isSafeInteger;
const natural=n=>integer(n) && n>=0;
const positive=n=>integer(n) && n>0;
const validPoint=n=>n==='current'||natural(n);
const range=(prefix,low=0,high=max,loOpen=false,hiOpen=false)=>
  IDBKeyRange.bound([...prefix,low],[...prefix,high],loOpen,hiOpen);
const get=(tx,name,key)=>request(tx.objectStore(name).get(key));
// Only this adapter can signal a pre-write logical refusal. DOM errors,
// failed reads and unexpected exceptions must always abort the transaction.
class Refusal extends Error {}
function check(condition,message) { if (!condition) throw new Refusal(message); }
function invalid(message) {
  const e=new Error(message);
  e.name='StorageRequestError';
  throw e;
}
async function rows(source,keys,descending,count,accept=()=>true) {
  const found=[];
  await walk(source,keys,descending,row=>{
    if (accept(row)) found.push(row);
    return found.length<count;
  });
  return found;
}
async function metadata(tx) {
  const state=await get(tx,'meta','state');
  const valid=n=>integer(n)||n===max+1;
  if (!state || !valid(state.nextId) || !valid(state.nextSeq) ||
      !v.idb_metadata(BigInt(state.nextId),BigInt(state.nextSeq))) {
    throw Error('Missing or invalid Durable metadata');
  }
  return state;
}
