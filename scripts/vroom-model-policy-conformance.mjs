// Exercise the actual picker, default conversion and prompt cache readers
// from the reviewed Git objects. The only simulated edges are the host's
// authorized provider keys, model definitions and observable callbacks.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';
const [repo,mode]=process.argv.slice(2);
assert.ok(repo && process.argv.length===4 && ['--write','--check'].includes(mode));
const {revision}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.equal(revision,'24110871cb139a4a4cfb77fcec32cc6ceb147708');
const source=file=>execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',revision+':'+file+'.ts'],{encoding:'utf8'});
const plugin=name=>source('apps/roam/plugins/'+name);
const provider=name=>plugin('providers/'+name);
function declaration(text,name) {
  const start=text.search(new RegExp('^(?:export )?(?:async )?function '+name+'\\(','m'));
  const end=text.indexOf('\n}',start);
  assert.ok(start>=0 && end>start,name);
  return text.slice(start,end+2);
}
function constant(text,name) {
  const match=text.match(new RegExp('^(?:export )?const '+name+'\\b.+;','m'));
  assert.ok(match,name);
  return match[0];
}
function load(parts,names,deps={}) {
  const code=stripTypeScriptTypes(parts.join('\n').replace(/^export /gm,''));
  return Function(...Object.keys(deps),'"use strict";\n'+code+'\nreturn {'+names+'};')(...Object.values(deps));
}
function emit(domain,rows) {
  const url=new URL('../hashish/internal/'+domain+'/testdata/pi-model-policy.json',import.meta.url);
  const data='[\n'+rows.map(r=>'  '+JSON.stringify(r)).join(',\n')+'\n]\n';
  if(mode==='--write')writeFileSync(url,data);
  else assert.equal(readFileSync(url,'utf8'),data);
}
const defaults=plugin('sessions/defaults-policy');
const modelOffer=provider('model-offer');
const thinking=provider('thinking-levels');
const picker=load([
  constant(plugin('harness/contract'),'THINKING_LEVELS'),
  declaration(provider('first-offered'),'firstOffered'),
  ...['convertDefaults','modelOf','idOf'].map(n=>declaration(defaults,n)),
  ...['modelOffer','offeredModel'].map(n=>declaration(modelOffer,n)),
  ...['offeredLevels','levelRunAt'].map(n=>declaration(thinking,n))
],'firstOffered,convertDefaults,modelOffer,offeredModel,levelRunAt,THINKING_LEVELS',{
  thingNamed:({thing},keys)=>Object.hasOwn(keys,thing) ? {kind:'converted',value:keys[thing]} : {kind:'leftOut'}
});
const rows=[
  {provider:'alpha',models:[{model:'fast',thinkingLevels:['off']},{model:'large',thinkingLevels:['low','high']}]},
  {provider:'review',models:[{model:'a/b:1',thinkingLevels:['minimal','high']},{model:'large',thinkingLevels:['medium']}]},
  {provider:'wait',models:[]}
];
const cases=[];
for(const offered of [rows,rows.slice(0,1),rows.slice(1),[],[rows[2]]]) {
  for(const choice of [undefined,null,
    {provider:'absent',model:'large',thinking:'medium'},
    {provider:'review',model:'missing',thinking:'low'},
    {provider:{thing:'absent:key'},model:'fast',thinking:'low'},
    {provider:'alpha',model:'a/b:1',thinking:'high'},
    ...picker.THINKING_LEVELS.flatMap(level=>[
      {provider:{thing:'pi.providers.local:alpha'},model:'large',thinking:level},
      {provider:'review',model:'a/b:1',thinking:level},
      {provider:'alpha',model:'fast',thinking:level}
    ])]) {
    const keys={'pi.providers.local:alpha':'alpha'};
    const input=choice===undefined?{}:{model:{kind:'given',value:choice,recorded:false}};
    const {model}=await picker.convertDefaults(input,keys);
    const pick=choice==null?picker.firstOffered(offered):model.value;
    const available=pick && picker.modelOffer(offered,pick)==='offered';
    const expected=available ? {provider:pick.provider,modelId:pick.model,thinkingLevel:pick.thinking,
      runThinkingLevel:picker.levelRunAt(pick.thinking,picker.offeredModel(offered,pick))} : null;
    cases.push({rows:offered,defaults:{model:choice,providerKeys:keys},expected,unavailable:choice!=null&&!available});
  }
}
emit('engine',cases);

const tiers=provider('prompt-cache-tiers');
const timing=source('packages/ai/src/cache-warming');
let setup,definition,errors=0;
const handlers=new Map();
const {DEFAULT_PROMPT_CACHE,changedPromptCache,servePromptCacheTiers,tiersIn,getPromptCacheTtlMs,getCacheWarmingDelayMs}=load([
  constant(provider('contract'),'DEFAULT_PROMPT_CACHE'),
  declaration(provider('prompt-cache'),'changedPromptCache'),
  ...['NO_TIERS','RETENTIONS'].map(n=>constant(tiers,n)),
  ...['servePromptCacheTiers','changes','tiersOf','tiersIn'].map(n=>declaration(tiers,n)),
  ...['getPromptCacheTtlMs','getCacheWarmingDelayMs'].map(n=>declaration(timing,n)),
],'DEFAULT_PROMPT_CACHE,changedPromptCache,servePromptCacheTiers,tiersIn,getPromptCacheTtlMs,getCacheWarmingDelayMs',{
  ProviderModelRows:'rows',ModelDefinitions:'definitions',ModelProviderPromptCache:'tiers',Things:'things',
  admitSignedIn:()=>true,reportError:()=>{errors++}
});
const definitions={value:new Map([['local',{value:{definition:(_provider,id)=>definition(id)}}]])};
servePromptCacheTiers({serve:(_,fn)=>{setup=fn}});
const self={
  get:name=>name==='things'?{kindOf:()=> 'local'}:{rows:'rows',refreshedAt:'refreshed',defined:'defined'},
  list:()=>({value:'rows'}),registry:()=>definitions,
  writable:value=>({value,set(next){this.value=next}}),
  derive:([value])=>value,on:(signal,handler)=>handlers.set(signal,handler)
};
const live=setup({provider:'alpha'},null,true,self).tiers;
for(const signal of [definitions,'refreshed','defined'])await handlers.get(signal)({},{});
const ids=['fast','large','unknown'];
const list=()=>handlers.get('rows')({value:{rows:ids.map(model=>({model}))}},{});
const cache=[];
function snapshot(input) {
  const {definitions:defs={},...settings}=input;
  const requested=changedPromptCache(DEFAULT_PROMPT_CACHE,settings);
  const models={};
  for(const id of ids) {
    const ttlMs=getPromptCacheTtlMs({promptCache:defs[id]},{cacheRetention:requested.retention});
    if(ttlMs)models[id]={ttlMs,refreshAfterMs:requested.warm?getCacheWarmingDelayMs(ttlMs):undefined};
  }
  assert.deepEqual(live.value,tiersIn(ids.map(id=>({promptCache:defs[id]}))));
  cache.push({ids,policy:input,expected:{...requested,tiers:live.value,models}});
}
definition=()=>undefined;
await list();
snapshot({});
for(const defs of [
  {fast:{short:300,long:3600},large:{short:120}},
  {fast:{short:120},large:{short:120,long:3600}},
  {fast:{long:10},large:{short:11,long:99}},
  {fast:{short:100},large:{short:101,long:2147483647}},
  {fast:{},large:{long:120}}
]) {
  definition=id=>({promptCache:defs[id]});
  await handlers.get('refreshed')({},{});
  for(const options of [{},{warm:false},{retention:'long'},{retention:'long',warm:false}])
    snapshot({...options,definitions:defs});
}
definition=()=>{throw Error('unavailable')};
await handlers.get(definitions)({},{});
assert.equal(errors,1);
snapshot({});
let resume;
const held=new Promise(resolve=>{resume=resolve});
definition=async()=>{await held;return {promptCache:{short:900}}};
const old=list();
await new Promise(resolve=>setImmediate(resolve));
snapshot({});
definition=()=>({promptCache:{long:3600}});
await handlers.get('defined')({},{});
resume();
await old;
snapshot({retention:'long',definitions:Object.fromEntries(ids.map(id=>[id,{long:3600}]))});
emit('extensions',cache);
console.log('Compared Pi model choices',cases.length,'cache snapshots',cache.length,'including failed, held and overtaken reads');
