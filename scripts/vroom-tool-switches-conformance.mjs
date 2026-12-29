// Run Pi's contracts, server transactions and actual worker closures. Only
// the table, watchable, role and effect adapters are local to this replay.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';
import {compareModelContract} from './vroom-model-contract.mjs';
import {compareModelCalls} from './vroom-model-calls.mjs';

const [repo,mode]=process.argv.slice(2);
assert.ok(repo && process.argv.length===4 && ['--write','--check'].includes(mode));
const {revision}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.equal(revision,'24110871cb139a4a4cfb77fcec32cc6ceb147708');
const source=name=>execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',
  revision+':apps/roam/'+name],{encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}});
const part=(s,a,b)=>{
  const i=s.indexOf(a),j=b?s.indexOf(b,i+1):s.length;
  assert.ok(i>=0 && j>i,a);return s.slice(i,j);
};
function run(text,bindings,answer){
  const js=stripTypeScriptTypes(text.replace(/^export default /gm,'').replace(/^export /gm,''));
  assert.doesNotMatch(js,/\bimport\s*[('"]|^\s*import\s/m);
  return Function(...Object.keys(bindings),'"use strict";\n'+js+'\nreturn '+answer+';')(...Object.values(bindings));
}
const agentTool=run(source('src/api/v1/shared/agent-names.ts').replace(/^import .*$/gm,''),{},'agentTool');
const MANAGE=run(part(source('plugins/harness/tool-switches.ts'),'export const MANAGE =',';')+';',{},'MANAGE');
const managedPart=run(part(source('plugins/harness/managed-tools.ts'),'export function managedPart','/**'),{MANAGE},'managedPart');
const roles=run(part(source('src/things/rungs.ts'),'export const RUNGS',';')+';',{},'RUNGS');
const data={revision,families:[]};
const noop=()=>{}, id=x=>x;
for(const coding of [true,false]){
  const dir='plugins/'+(coding?'tools':'model-tools')+'/';
  const contract=source(dir+'contract.ts'),server=source(dir+'server.ts'),worker=source(dir+'worker.ts');
  const key=coding?'codingTools':'modelTools',kind=coding?'pi.tools.coding':'pi.model-tools.tools';
  const plugin={thing:(name,opts)=>({name:kind,...opts}),id};
  const prefix=coding?'CODING':'MODEL',kindType=coding?'CodingToolsKind':'ModelToolsKind';
  const lib=run(part(contract,'export const '+prefix+'_TOOLS =','/** A '+(coding?'coding':'model')+' tools thing\'s id.'),{
    MANAGE,oneOf:(...xs)=>xs,arr:id,int:id,opt:id,obj:id,bool:noop,method:noop,
    toolsPlugin:plugin,modelToolsPlugin:plugin,AgentTools:{},messages:{message:id},
    admin:'admin',editor:'editor',viewer:'viewer'
  },'{Kind:'+kindType+',order:'+prefix+'_SWITCHES,tools:'+prefix+'_TOOLS'+
    (coding?',DEFAULT_MAX_LINES,DEFAULT_MAX_BYTES,MaxLines,MaxBytes':'')+'}');
  const {Kind,order}=lib;
  const state={kind,order,steps:[],grants:[],guards:[]};
  data.families.push(state);
  function at(role,agent,rule){
    return roles.indexOf(role)>=roles.indexOf(typeof rule==='string'?rule:rule[agent?'agents':'people']);
  }
  for(const agent of [false,true]) for(const role of ['none',...roles]){
    state.grants.push({agent,role,read:at(role,agent,Kind.ticks.read.atLeast),make:at(role,agent,Kind.make.atLeast),
      edit:at(role,agent,Kind.ticks.edit.atLeast),use:(agent || Kind.ticks.use.for!=='agents') && at(role,agent,Kind.ticks.use.atLeast)});
  }
  let row,store,facet,render;
  const table={},self={
    table:()=>table,queries:(_,opts)=>opts.map,
    async tx(body,ctx){
      let draft=row;const checks=[];
      const result=await body({get:async()=>row,put:(_,value)=>{draft=value;},delete:()=>{draft=undefined;},check:fn=>checks.push(fn)});
      for(const check of checks) check();
      if(ctx.cancelled) throw Error('cancelled');
      row=draft;return result;
    },
    registry:()=>({value:{}})
  };
  const host={serve:(_,factory)=>{store=factory({},self);}};
  const base={...lib,MANAGE,toolsPlugin:plugin,modelToolsPlugin:plugin,CODING_TOOLS:lib.tools,MODEL_TOOLS:lib.tools,
    CODING_SWITCHES:order,MODEL_SWITCHES:order,CodingToolsKind:Kind,ModelToolsKind:Kind,CodingToolsStore:{},ModelToolsStore:{},
    Rows:{},Disabled:order,defineFacet:fn=>fn(host,self),thingServer:(_h,_k,options)=>{facet=options;},policySnapshot:noop,
    checkLocks:(_p,_k,_id,[delta],ctx)=>{
      if(ctx.locked && delta.from.join()!==delta.to.join()) throw Error('locked');
    }};
  run(part(server,'const inKindOrder ='),base,'null');
  const invoked=[];
  const tool=name=>({name,execute:async()=>{invoked.push(name);}});
  const verbs=coding?[]:[...source(dir+'model-calls.ts').matchAll(/name: agentTool\(ModelToolsKind.name, "([^"]+)"\)/g)].map(m=>m[1]);
  if(!coding) assert.equal(verbs.length,3);
  const calls=verbs.map(verb=>tool(agentTool(kind,verb)));
  run(part(worker,'export default defineFacet'),{
    ...base,contribute:(_h,_name,fn)=>fn(self),agentTools:noop,thingHarness:(_s,_k,fn)=>{render=fn;},
    WorkerRuntime:{},TypedModels:{},MachineUploads:{},modelCalls:()=>({models:calls[0],classify:calls[1],images:calls[2]}),
    createCodingTools:()=>({tools:lib.tools.map(tool)}),againAll:noop,againWhen:noop,managedPart,
    withTicks:ref=>ref.granted?ref:undefined,forbidden:message=>Error(message),until:async s=>{s.value.kind=s.next;}
  },'null');
  function held(id='here'){
    return {thing:id,ref:{state:{value:{kind:'live'}},granted:true,disabled:{value:store.disabled(row)},
      maxLines:{value:row.maxLines},maxBytes:{value:row.maxBytes}}};
  }
  const ctx={get:async()=>store};
  async function step(action,args={}){
    const {name='',on=false,disabled=[],lines=0,bytes=0,locked=false,cancelled=false}=args;
    const c={...ctx,locked,cancelled},values={...(lines?{maxLines:lines}:{}),...(bytes?{maxBytes:bytes}:{})};
    const input={disabled,...values},target={[key]:'here'};
    let refused=false;
    try{
      switch(action){
        case 'make':await facet.making({thing:'here',input:Kind.seed.input},c);break;
        case 'set':await store.set({...target,...input},c);break;
        case 'switch':await store.switchTool({...target,tool:name,on},c);break;
        case 'configure':await store.configure({...target,change:values},c);break;
        case 'legacy':row={...row,disabled};break;
        case 'remove':await facet.deleted('here',c);break;
        default:assert.fail(action);
      }
    }catch(e){assert.match(e.message,/^(locked|cancelled)$/);refused=true;}
    const result=row?render([held()]):render([]);
    state.steps.push({action,name,on,disabled,lines,bytes,locked,cancelled,refused,present:!!row,
      off:row?store.disabled(row):[],max_lines:row?.maxLines??lib.DEFAULT_MAX_LINES??0,
      max_bytes:row?.maxBytes??lib.DEFAULT_MAX_BYTES??0,tools:(result.tools??[]).map(t=>t.name),
      manage:!!row && result.kindTools!=='withheld'});
  }
  await step('make');
  // Exercise every possible switch subset, deliberately out of order.
  for(let bits=0;bits<2**order.length;bits++){
    const off=order.filter((_,i)=>bits&(1<<i)).reverse();
    await step('set',{disabled:[...off,...off]});
  }
  await step('legacy',{disabled:['obsolete',order.at(-1),order[0],order[0]]});
  await step('switch',{name:order[0],on:true,locked:true});
  await step('switch',{name:order[0],on:false,locked:true});
  await step('switch',{name:MANAGE,on:true,cancelled:true});
  for(const name of order) await step('switch',{name,on:true});
  if(coding){
    await step('configure',{lines:lib.MaxLines.min,locked:true});
    await step('configure',{bytes:lib.MaxBytes.max});
    await step('configure',{lines:lib.MaxLines.max,bytes:lib.MaxBytes.min});
    await step('configure',{lines:1000,cancelled:true});
  }
  const all=render([held()]).tools.map(t=>t.name);
  // Keep the worker's actual tool closure across changes to the same ref.
  for(const name of all) for(const scenario of ['live','failed','ended','denied','grant','nearer','none','reload','lost','switch','manage']){
    const h=held(),old=render([h]).tools.find(t=>t.name===name);
    const ref=h.ref;
    if(['failed','ended','denied'].includes(scenario)) ref.state.value.kind=scenario;
    if(scenario==='grant') ref.granted=false;
    if(scenario==='nearer') render([h,held('other')]);
    if(scenario==='none') render([]);
    if(['reload','lost'].includes(scenario)){ref.state.value.kind='loading';ref.state.next=scenario==='reload'?'live':'failed';}
    if(scenario==='switch') ref.disabled.value=lib.tools;
    if(scenario==='manage') ref.disabled.value=[MANAGE];
    let allowed=true;
    try{await old.execute({}, {}, {});}catch(e){assert.match(e.message,/^(tools|model-tools):/);allowed=false;}
    assert.deepEqual(invoked.splice(0),allowed?[name]:[]);
    state.guards.push({name,scenario,allowed});
  }
  await step('remove');await step('remove');
  if(!coding){
    const make=()=>facet.making({thing:'here',input:Kind.seed.input},ctx);
    await make();
    await compareModelCalls({revision,mode,source,part,run,base,agentTool,worker,managedPart,held,store,make});
    await compareModelContract({revision,mode,source,part,run,Kind,roles,store,facet,self,ctx,row:()=>row});
  }
}
const file=new URL('../hashish/internal/roomplugins/testdata/pi-tool-switches.json',import.meta.url);
const output=JSON.stringify(data,null,2)+'\n';
if(mode==='--write') writeFileSync(file,output);
else assert.equal(readFileSync(file,'utf8'),output,'Tool switch replay differs');
for(const r of data.families) console.log(r.kind,r.steps.length,'transactions',r.grants.length,'roles',r.guards.length,'worker guards');
