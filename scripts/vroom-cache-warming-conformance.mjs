// Run the pinned worker suite, including the real held provider's dispatch check.
// No account, network provider or model runtime is loaded. Only normalized events
// and counters cross into the V fixture. Prompts and auth never enter the trace.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {mock} from 'node:test';
import {isDeepStrictEqual} from 'node:util';
import {setFlagsFromString} from 'node:v8';
import {runInNewContext} from 'node:vm';
import {evaluate,revision,source} from './lib-pinned-roam.mjs';

const [repo,mode]=process.argv.slice(2);
const plugin=name=>source('plugins/providers/'+name+'.ts');
function pkg(path){
  return execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',revision+':packages/'+path+'.ts'],
    {encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}});
}
function definition(code,start){
  const at=code.indexOf(start),end=code.indexOf('\n}',at);
  assert.ok(at>=0 && end>at,start);
  return code.slice(at,end+2);
}
const calculateCost=evaluate(definition(pkg('ai/src/models'),'export function calculateCost('),{},'calculateCost');
const policy=evaluate(pkg('ai/src/cache-warming'),{calculateCost,getProviderEnvValue:()=>undefined},
  '({CACHE_WARMING_MAX_IDLE_AGE_MS,CACHE_WARMING_MAX_AGE_MS,evaluateCacheWarming,getCacheWarmingDelayMs,'+
  'getCacheWarmingRequestOptions,getPromptCacheTtlMs,isCacheWarmingReplayable})');
const topLevel=evaluate(definition(source('plugins/harness/contract.worker.ts'),'export async function topLevel('),{},'topLevel');
const usage=pkg('durable/src/harness/usage');
const recordUsage=evaluate(definition(usage,'export async function recordUsage(')+'\n'+definition(usage,'export function addUsage('),
  {UsageDoc:{},copyJson:x=>structuredClone(x)},'recordUsage');
const collected=evaluate(definition(source('test/until.ts'),'export async function collected('),
  {setFlagsFromString,runInNewContext},'collected');
const modelsSource=evaluate(plugin('test/provider-source'),{},'modelsSource');

// A synthetic transport supplies only an outcome. The pinned held provider
// selects its definition, authorizes, binds the destination and checks the gate.
const done=()=>({provider:'recording',model:'m',stopReason:'stop',usage:{input:0,output:1,
  cacheRead:0,cacheWrite:0,totalTokens:1,cost:{input:0,output:0,cacheRead:0,cacheWrite:0,total:0}}});
function fauxProvider(){
  return {provider:{id:'recording',async *streamSimple(){yield {type:'done',message:done()};}},setResponses(){}};
}
function lazyStream(_model,load){
  const answer=(async()=>{
    for await(const event of await load()) if(event.type==='done')return event.message;
    throw Error('no response');
  })().catch(()=>({...done(),stopReason:'error'}));
  return {result:()=>answer};
}
const heldProvider=evaluate(plugin('held-provider'),{
  providersPlugin:{id:x=>x},BACKGROUND_CONTEXT:{},REQUEST_BUDGET_MS:10000,NOT_OFFERED:'not offered',
  accountTypeOf:k=>k.startsWith('pi.providers.')?'bound':undefined,
  apisOf:p=>new Set(p.chatApis),mergeHeaders:(l,r)=>({...l,...r}),withAbortSignal:s=>({signal:s}),
  PluginError:Error,isModelType:()=>true,clampThinkingLevel:(_,v)=>v,lazyStream,
},'heldProvider');
function createModels(){
  let held;
  return {setProvider:p=>{held=p;},async completeSimple(model,ctx,options){
    const fresh=await held.auth.apiKey.resolve();
    return held.streamSimple(model,ctx,{...options,...fresh?.auth}).result();
  }};
}

const failures=[];
const heldCalls=new WeakSet();
const Warming=evaluate(plugin('cache-warming'),{...policy,topLevel,recordUsage,isDeepStrictEqual,
  BACKGROUND_CONTEXT:{},GenerationTask:{},CompactionTask:{},LiveDoc:{},hook:(type,handlers)=>({type,handlers}),
  reportError:(label,error)=>failures.push([label,error]),
},'CacheWarming');
const tests=[],rows=[];
let setup,teardown,world,initial,events,progress,pending,receipts,seq,lastWake;
const clock=()=>Date.now()-1_000_000;
const stamp=(op,values={})=>{const e={op,at:clock(),...values};events.push(e);return e;};
function view(){
  const w=world();
  return {
    ...(!w.warm?{off:true}:{}),...(w.harness!==initial?{replaced:true}:{}),
    ...(w.owner!==undefined?{child:true}:{}),...(w.live.run?{running:true}:{}),
    ...(w.live.generation?{generating:true}:{}),...(w.live.compactions?{compacting:true}:{}),
    ...(!w.context.length?{reset:true}:w.context[0].content!=='hi'?{edited:true}:{})
  };
}
function expected(){
  const w=world();
  stamp('observe',{busy:w.busy,...progress,read:w.usage.models['anthropic/m']?.cacheRead??0});
}
function currentBinding(bound){
  if(!bound)return {};
  assert.equal(bound.revision,'r1');
  assert.ok(['https://one.invalid','https://two.invalid'].includes(bound.destination));
  return {bound:bound.destination.includes('one.')?1:2};
}
function gate(id,current,bound){
  stamp('authorize',{id,...view(),ttl:current.promptCache?.short??0,...currentBinding(bound)});
}
class Trace extends Warming {
  constructor(host){
    const original=host.models;
    super({...host,models:()=>({
      completeSimple:async(m,ctx,o)=>{
        assert.equal(o.maxTokens,1);
        assert.equal(o.maxRetries,0);
        assert.equal(o.disableContinuation,true);
        for (const key of ['apiKey','headers','env','telemetry','onPayload'])assert.equal(o[key],undefined);
        const id=++progress.prepared;
        const impl=original();
        const abort=()=>progress.aborted++;
        o.signal.addEventListener('abort',abort,{once:true});
        pending.set(o.signal,id);
        if(!heldCalls.has(impl.completeSimple)){
          gate(id,m,undefined);
          progress.allowed++;
        }
        try{
          const result=await impl.completeSimple(m,ctx,o);
          stamp('reply',{id,...view(),status:result.stopReason,tokens:result.usage.cacheRead});
          return result;
        }finally{o.signal.removeEventListener('abort',abort);pending.delete(o.signal);}
      }
    })});
    const hooks=this.hooks;
    for(const group of hooks)for(const [name,handler] of Object.entries(group.handlers)){
      group.handlers[name]=(value,api,ctx)=>{
        if(name==='afterResponse'){
          const ref=receipts.get(value);
          stamp('answer',{id:ref??0,...view(),tokens:value.usage.cacheRead,status:value.stopReason});
        }else stamp(name,view());
        return handler(value,api,ctx);
      };
    }
  }
  sent(stream,req){
    if(!pending.has(req.options?.signal)){
      const id=++seq;
      stamp('sent',{id,...view(),long:req.options?.cacheRetention==='long',...currentBinding(req.binding?.at)});
      stream.result().then(answer=>receipts.set(answer,id));
    }
    super.sent(stream,req);
  }
  dispatchable(signal,m,bound){
    const id=pending.get(signal);
    assert.ok(id);
    gate(id,m,bound);
    const ok=super.dispatchable(signal,m,bound);
    if(ok)progress.allowed++;
    return ok;
  }
  reconcile(){stamp('reconcile',view());super.reconcile();}
  close(){stamp('close');super.close();}
}
const test=plugin('test/cache-warming.test');
const traced=test
  .replaceAll('w.models.completeSimple = models.completeSimple.bind(models);',
    '$& markHeld(w.models.completeSimple);')
  .replace('state.duringReads();','state.duringReads(); readSnapshot();')
  .replace('mock.timers.tick(ms);','beforeTick(ms); mock.timers.tick(ms);')
  .replace('i < 10; i++) await new Promise<void>((resolve) => setImmediate(resolve));',
    'i < 10; i++) await new Promise<void>((resolve) => setImmediate(resolve)); observe();');
world=evaluate(traced,{
  context:{},ROOT_CONVERSATION_ID:'main',...policy,CacheWarming:Trace,createModels,heldProvider,
  fauxProvider,fauxAssistantMessage:done,modelsSource,collected,assert,mock,
  beforeEach:f=>setup=f,afterEach:f=>teardown=f,describe:(_,fn)=>fn(),it:(name,fn)=>tests.push({name,fn}),
  markHeld:f=>heldCalls.add(f),
  beforeTick:ms=>{lastWake=stamp('tick',{at:clock()+ms,...view()});},
  readSnapshot:()=>{if(lastWake)Object.assign(lastWake,view());},observe:expected
},'()=>w');
for(const {name,fn} of tests){
  events=[];progress={prepared:0,allowed:0,aborted:0};pending=new WeakMap();receipts=new WeakMap();seq=0;lastWake=undefined;
  await setup();
  initial=world().harness;
  try{
    await fn();
    // Drain responses that resolve on the last synchronous cancellation.
    for(let i=0;i<10;i++)await new Promise(r=>setImmediate(r));
    expected();
    assert.equal(failures.length,0,name);
    rows.push({name,events:events.slice()});
  }catch(e){console.error('Reference failure',name);throw e;}
  finally{await teardown();}
}
assert.equal(rows.length,56);
const count=op=>rows.reduce((n,r)=>n+r.events.filter(e=>e.op===op).length,0);
assert.equal(count('observe'),262);
assert.equal(count('tick'),117);
assert.equal(count('authorize'),81);
console.log('Pi provider warming',rows.length,'tests,',count('observe'),'samples,',count('tick'),'timer advances,',count('authorize'),'dispatch checks');
const file=new URL('../hashish/internal/roomwarming/testdata/pi-warming.json',import.meta.url);
const data=JSON.stringify({revision,rows});
assert.doesNotMatch(data,/secret|apiKey|Bearer|https?:\/\//);
const output=data.replaceAll('},{"name":','},\n{"name":')+'\n';
if(mode==='--write')writeFileSync(file,output);else assert.equal(readFileSync(file,'utf8'),output);
