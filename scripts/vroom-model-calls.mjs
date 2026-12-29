// The pinned worker tests supply the programs and assertions. No caller
// program, credential or network provider is used in this comparison.
import assert from 'node:assert/strict';
import {readFileSync,writeFileSync} from 'node:fs';
import {posix} from 'node:path';

export async function compareModelCalls({revision,mode,source,part,run,base,agentTool,worker,managedPart,held,store,make}){
  const file=name=>source('plugins/model-tools/'+name+'.ts');
  const provider=name=>source('plugins/providers/'+name+'.ts');
  const kit=name=>source('src/api/v1/testing/faux-model-provider/'+name+'.ts');
  const id=x=>x,noop=()=>{},answered=value=>({structuredOutput:value});
  const tests=[],steps=[],programs=[],saved=new Map();
  const session='3b385249-9a25-411b-bd4d-2bfa341756bc',folder='/fixture';
  const uploads=posix.join(folder,'uploads');
  const {models,scripted}=run(part(kit('contract'),'export const FAUX_PROVIDER','/** The environment value')+
    part(kit('worker'),'export function scripted()'),{
      fauxProvider:()=>({provider:{}}),Date:{now:()=>1700000000000},
    },'{models:[...FAUX_MODELS,...FAUX_TYPED_MODELS],scripted}');
  const rows=models.map(({id:model,type,name,input,output})=>({model,type:type??'chat',name,input,...(output?{output}:{})}));
  const account={provider:'faux',name:'Test account',providerName:'Faux provider'};
  const filtered=run(part(provider('search'),'export function filtered<'),{},'filtered');
  const typedRows=run(part(provider('session-models'),'async function typedRows(','/**'),{},'typedRows');
  class PluginError extends Error { constructor(code,message){super(message);this.code=code;} }
  const typed=run(part(provider('typed-models'),'export function typedModelAccess'),{
    PluginError,NOT_OFFERED:'unavailable',providersPlugin:{id},
    isModelType:(row,type)=>row.type===type,
  },'typedModelAccess')({
    sessionModels:()=>({typed:async({type,query},ctx)=>filtered(await typedRows(
      {rows:[account],kinds:{faux:'faux'}},type,()=>({typed:async()=>rows}),ctx),query)}),
    typed:async(p,m)=>{assert.equal(p,account.provider);return models.find(row=>row.id===m);},
  });
  const env={
    joinPath:async parts=>({ok:true,value:posix.join(...parts)}),
    createDir:async()=>({ok:true}),
    writeFile:async(path,bytes)=>{assert.ok(!saved.has(path));saved.set(path,bytes);return {ok:true};},
  };
  let prefix=0;
  const deps={...base,agentTool,PluginError,answered,defineTool:id,described:id,map:id,unknown:noop,
    obj:id,str:noop,arr:id,opt:id,oneOf:id,union:id,lit:id,num:noop,TypedModelType:{},TypedProviderRows:{},ModelId:{},ProviderId:{},
    randomBytes:n=>Buffer.alloc(n,++prefix)};
  const modelCalls=run(part(file('image-files'),'export async function savedImages')+
    part(file('model-calls'),'export function modelCalls'),deps,'modelCalls');
  let render,loaded=true;
  const WorkerRuntime={},TypedModels={},MachineUploads={};
  const self={registry:key=>key===WorkerRuntime?{value:{session}}:key===MachineUploads?
    {value:{folder:async()=>uploads}}:{get value(){return loaded?typed:undefined;}}};
  run(part(worker,'export default defineFacet'),{
    ...base,modelCalls,WorkerRuntime,TypedModels,MachineUploads,managedPart,
    contribute:(_h,_n,fn)=>fn(self),thingHarness:(_s,_k,fn)=>{render=fn;},agentTools:noop,
    againAll:noop,againWhen:noop,withTicks:ref=>ref.granted?ref:undefined,forbidden:msg=>Error(msg),
  },'null');
  const name=verb=>agentTool(base.ModelToolsKind.name,verb);
  const available=()=>{
    const part=render([held()]);
    return [...part.tools.map(t=>t.name),...(part.kindTools==='withheld'?[]:['make','config','switch'].map(name))].sort();
  };
  const offered=async()=>{const tools=available();steps.push({op:'offer',tools});return tools;};
  const api={models:scripted(),env};
  const execute=async(tool,args)=>{
    const item=render([held()]).tools.find(t=>t.name===tool);
    let reply;
    try {
      if(!item) throw new PluginError('disabled','Disabled');
      reply=await item.execute(args,api,{});
    } catch(error) {
      assert.ok(error instanceof PluginError,error.stack);
      steps.push({op:'refuse',tool,args,reason:error.code,
        ...(error.code==='unavailable'?{message:error.message}:{})});
      throw error;
    }
    const {structuredOutput:value,output}=reply;
    const shown=output?JSON.parse(output[0].text):value;
    steps.push({op:'call',tool,args,value,shown,replay:item.replay==='safe',
      subject:item.subject?.(args,reply)??{}});
    return value;
  };
  // Only programs embedded in the five tests at the fixed revision run.
  const script=async code=>{
    const off=held().ref.disabled.value.slice();
    const tools=Object.fromEntries(available().map(t=>[t,args=>execute(t,args)]));
    let text='';
    const image=block=>{assert.equal(block.type,'image');text+='[Image saved to test upload]\n';};
    try{
      const result=await Function('tools','image','"use strict";return (async()=>{'+code+'\n})()')(tools,image);
      programs.push({code,off,ok:true,result,displayed:text.length>0});
      return {text:text+'Output:\n'+JSON.stringify(result),isError:false};
    }catch(e){
      programs.push({code,off,ok:false});
      if(e instanceof PluginError)return {text:e.message,isError:true};
      const missing=/tools\.(pi__model_tools__tools__\w+) is not a function/.exec(e.message);
      if(!missing)throw e;
      steps.push({op:'hidden',tool:missing[1]});
      return {text:'Disabled',isError:true};
    }
  };
  const host={root:fn=>fn({get:async()=>({})}),get:async()=>({
    switchTool:async({tool,on})=>{
      const off=await store.switchTool({modelTools:'here',tool,on},{});
      steps.push({op:'switch',tool,on,off:held().ref.disabled.value});return off;
    },
  })};
  const t={host,errors:[]},h={session,workspace:session,held:async()=>{},errors:[]};
  const suite=part(file('test/worker.test'),'function scriptValue(',"/** The model tools' tools")+
    part(file('test/worker.test'),'async function provider(');
  run('let modelTools;\n'+suite,{
    h,t,context:{},assert,offered,script,ModelToolsStore:{},ModelToolsKind:base.ModelToolsKind,Things:{},folder,
    machineOwner:async()=>({person:'owner'}),makeThing:async()=>{await make();steps.push({op:'make'});return {thing:'here'};},
    envPathsOn:()=>({uploads}),join:posix.join,within:noop,readFile:async path=>saved.get(path),
    describe:(_,body)=>body(),it:(title,body)=>tests.push({title,body}),
    eventually:async(fn,predicate)=>{const v=await fn();assert.ok(predicate(v));return v;},
  },'null');
  assert.equal(tests.length,5);
  for(const test of tests)await test.body();
  await execute(name('models'),{type:'classifier',query:'test class'});
  await execute(name('models'),{type:'image',query:'missing'});
  await execute(name('classify'),{provider:'faux',model:'faux-classifier',state:{},questions:{
    priority:{type:'score',instructions:'Rank',criteria:['low','high']}}});
  loaded=false;
  await assert.rejects(execute(name('models'),{type:'classifier'}),/not loaded/);
  loaded=true;
  await host.get().then(s=>s.switchTool({tool:'images',on:true}));
  const request={provider:'faux',model:'faux-image',input:[{type:'text',text:'two'}],aspectRatio:'1:1',size:'1K'};
  const pixel=(await api.models.generateImages(models[2])).output[0];
  for(const stopReason of ['aborted','error','stop']){
    api.models={generateImages:async(_model,{input},options)=>{
      assert.deepEqual(input,request.input);assert.equal(options.aspectRatio,'1:1');assert.equal(options.size,'1K');
      return {stopReason,output:[{type:'text',text:'Review',private:'omit'},pixel,pixel],
        ...(stopReason==='error'?{errorMessage:'Unavailable'}:{})};
    }};
    await execute(name('generate-images'),request);
  }
  delete api.env;
  await assert.rejects(execute(name('generate-images'),request),/works on none/);
  const messages=run(part(file('messages'),'export const messages ='),{
    modelToolsPlugin:{messages:({en})=>({message:(key,arg)=>typeof en[key]==='function'?en[key](arg):en[key]})}
  },'messages');
  const registry=run(part(file('model-cards'),'export const MODEL_CARDS'),{
    agentTool,ModelToolsKind:base.ModelToolsKind,messages,GeneratedImages:noop
  },'MODEL_CARDS');
  const paths=run(part(source('plugins/model-tools/images-card.tsx'),'function imagesOf('),{},'imagesOf');
  const cards=[];
  for(const {tool,card} of registry){
    const inputs=tool===name('models')?[null,{type:'image'},{type:'classifier'},{type:'chat'}]:
      [null,{model:42},{model:tool===name('classify')?'faux-classifier':'faux-image'}];
    for(const args of inputs){
      const call={args:args===null?{kind:'cut'}:{kind:'object',value:args}};
      for(const running of [true,false]){
        const line=(running?card.running:card.describe)(call);
        cards.push({tool,args,running,title:line.verb,model:line.object??'',standalone:!!card.standalone});
      }
    }
  }
  const images=[...saved.keys()].map(path=>({path}));
  const line=JSON.stringify({images});
  const items=[{}, {output:'{'}, {output:'null'}, {output:line},
    {subject:{images:[]},output:line},{subject:{images:'bad'},output:line},
    {subject:{images:[null,[],{path:1},images[2],images[1]]},output:line}].map(call=>({
      ...call,paths:paths(call),caption:messages.message('itemGenerated')}));
  assert.equal(programs.length,10);
  const fixture={revision,session,account,rows,programs,cards,items,tests:tests.map(t=>t.title),steps,
    files:[...saved].map(([path,bytes])=>({path,data:bytes.toString('base64')}))};
  const target=new URL('../hashish/internal/roommodels/testdata/pi-worker.json',import.meta.url);
  const content=JSON.stringify(fixture,null,2)+'\n';
  if(mode==='--write')writeFileSync(target,content);
  else assert.equal(readFileSync(target,'utf8'),content,'Pi model tool outcomes changed');
  console.log('Pi model tools',tests.length,'original tests,',steps.length,'observations and',saved.size,'uploads,',cards.length,'card labels and',items.length,'path lists');
}
