// Run Pi's original merge walk cases and model recovery callback. We supply
// schemas, identities, a watch source and a disposable host. No remote API.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo,mode]=process.argv.slice(2);
assert.ok(repo&&process.argv.length===4&&['--write','--check'].includes(mode));
const {revision}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.equal(revision,'24110871cb139a4a4cfb77fcec32cc6ceb147708');
const source=path=>execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',
  revision+':'+path+'.ts'],{encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}});
const chord=name=>source('packages/chord/'+name);
const provider=name=>source('apps/roam/plugins/providers/'+name);
function part(text,from,to){
  const lo=text.indexOf(from),hi=to?text.indexOf(to,lo+1):text.length;
  assert.ok(lo>=0&&hi>lo,from);
  return text.slice(lo,hi);
}
function load(text,result,env={}){
  const code=stripTypeScriptTypes(text.replace(/^export /gm,''));
  assert.doesNotMatch(code,/\bimport\s*[('"]|^\s*import\s/m);
  return Function(...Object.keys(env),'"use strict";\n'+code+'\nreturn '+result+';')(...Object.values(env));
}
function fixture(name,data){
  const file=new URL('../hashish/'+name,import.meta.url);
  const actual=JSON.stringify({revision,...data})+'\n';
  if(mode==='--write')writeFileSync(file,actual);
  else assert.equal(readFileSync(file,'utf8'),actual,'Mismatch in '+name);
}

const {ordered,sameKey}=load(part(chord('src/contracts/ordered'),'export type OrderedOptions'),
  '{ordered,sameKey}',{snapshotSchema:row=>row});
const schema=properties=>({normal:{type:'object',properties,required:Object.keys(properties)}});
const sameJson=load(chord('src/data/plain-json'),'sameJson');
const sortedSplices=load(part(chord('src/host/sorted-splices'),'export function sortedSplices'),
  'sortedSplices',{sameKey,sameJson});
const applyImmutable=load(part(chord('src/delta/apply-immutable-trusted'),'type JsonContainer ='),
  'applyImmutableTrusted');
const kit=chord('test/host/fixtures/ordered');
const {Rows,row,rowsOf,sorted}=load(part(kit,'export const Row =','/** The provider:')+
  part(kit,'export function sorted(','/** The ids of a list'),'{Rows,row,rowsOf,sorted}',{
    ordered,obj:schema,str:()=>({type:'string'}),bool:()=>({type:'boolean'}),
  });
assert.deepEqual(Rows.data.order,['hidden','name','id']);

// Compress repeated rows by value. The tuples are always root splices.
// Store (position, removal count, ...inserted row indices) losslessly.
const pool=[],indices=new Map(),steps=[],tests=[];
function index(value){
  const k=JSON.stringify(value);
  if(!indices.has(k))indices.set(k,pool.push(value)-1);
  return indices.get(k);
}
function capture(before,after,member){
  const ops=sortedSplices(before,after,member);
  steps.push({before:before.map(index),after:after.map(index),ops:ops.map(([verb,path,at,count,rows])=>{
    assert.equal(verb,'p');assert.deepEqual(path,[]);
    return [at,count,...rows.map(index)];
  })});
  return ops;
}
const describe=(_,f)=>f();
load(part(chord('test/host/sorted-splices.test'),'function splicesOf('),'true',{
  Rows,row,rowsOf,sorted,sortedSplices:capture,applyImmutable,describe,
  it:(name,f)=>{f();tests.push(name);},
  expect:value=>({
    toBe:other=>assert.equal(value,other),toEqual:other=>assert.deepEqual(value,other),
    toBeGreaterThanOrEqual:other=>assert.ok(value>=other),
  }),
});
assert.equal(tests.length,7);assert.equal(steps.length,212);
fixture('internal/chord/testdata/pi-ordered.json',{tests,pool,steps});

const {ModelRows,modelRows}=load(part(provider('model-rows'),'export const ModelRows ='),
  '{ModelRows,modelRows}',{ordered,sortedSplices,ModelInfo:schema({model:{type:'string'},name:{type:'string'}})});
const context={};
const framesOf=load(part(provider('test/driven-provider'),'export function framesOf('),'framesOf',
  {within:()=>{},BACKGROUND_CONTEXT:context});
const model=(model,name)=>({model,name,thinking_levels:[]});
const a=model('fast','Alpha'),b=model('standard','Alpha'),c=model('vision','Vision');
const initial=[c,b,a];
const self={ordered:attach=>attach};
const trace=[];
let attaches=0,detaches=0;
function stream(){
  let send,receive,input,busy=false;
  const source={watch:async()=>{
    assert.ok(!busy);busy=true;attaches++;
    return {value:initial,start:f=>send=f,stop:()=>{assert.ok(busy);busy=false;detaches++;}};
  }};
  const attach=modelRows(self,source);
  const watch=async()=>{
    const connection=await attach({advance(call){
      const current=trace.at(-1);
      current.kind=call.kind;
      current.ops=call.ops??[];
      current.value=call.value??[];
      return receive(call);
    }},context);
    trace.push({input:initial,kind:'initial',value:connection.value,ops:[]});
    return {start:f=>receive=f,stop:connection.detach};
  };
  function emit(next){
    assert.ok(busy);
    input=next??[];
    trace.push({input,kind:'quiet',value:[],ops:[]});
    return send(next?{kind:'value',value:next,retired:false}:{kind:'failed',error:Error('test')},context);
  }
  return {watch,emit};
}

const callbacks=[],cleanups=[];
let active;
load(part(provider('test/model-rows.test'),'let s: ProvidersServer'),'true',{
  context,assert,framesOf,describe,it:(_,__,fn)=>callbacks.push(fn),afterEach:f=>cleanups.push(f),
  FauxModelProvider:{contract:'provider'},testModelProvider:async()=>1,
  drivenProvider:()=>{
    active=stream();
    return {facet:{},fail:()=>active.emit(),heal:()=>active.emit(initial)};
  },
  providersServer:async()=>({person:async()=>1,pi:'workspace',close:async()=>{},
    host:{root:async f=>f({get:async()=>({models:active})})}}),
});
assert.equal(callbacks.length,1);
const limit=setTimeout(()=>{throw Error('Model recovery timed out');},5000);
try{await callbacks[0]();}finally{clearTimeout(limit);for(const f of cleanups)await f();}
assert.deepEqual(trace.map(f=>f.kind),['initial','failed','value']);
assert.deepEqual(trace[2].ops,[['r',trace[0].value]]);
const feed=stream(),watch=await feed.watch();
watch.start(async()=>{});
for(const next of [[a,b,c],[c,b],[b,c,a],[c,b,model('fast','Zulu')],undefined,undefined,[b,c,a],
    [model('non-bmp','𐀀'),model('bmp','\uE000'),b],[],[]])await feed.emit(next);
watch.stop();
assert.equal(attaches,2);assert.equal(detaches,2);
fixture('testing/testdata/pi-model-rows.json',{trace});
console.log(tests.length,'Pi cases,',steps.length,'ordered transitions,',callbacks.length,
  'provider test and',trace.length,'model observations across',attaches,'watches');
