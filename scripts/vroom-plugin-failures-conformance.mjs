// Execute the original callbacks and record each transition. Preserve
// identity changes as stamps, without exposing JS objects to the V port.
import assert from 'node:assert/strict';
import {source,evaluate,save} from './lib-pinned-roam.mjs';
import {suite,PluginFailures,failedPlugins,failureLines,isChordError,chord} from './lib-pinned-failures.mjs';

const runsAll=evaluate(chord('src/node/workers/runs.ts'),{},'runsAll');
const records=[],runs=[],lines=[],controls=[];
let active;
function capture(b,op,args,news=[]){
  const current=b.followed.value;
  if(current!==b.previous){b.version++;b.previous=current}
  const hosts=current.map(row=>{
    if(!b.stamps.has(row))b.stamps.set(row,b.version);
    return {host:{session:'',...row.host},failed:row.failed,stamp:b.stamps.get(row)};
  });
  active.steps.push({op,...args,news,
    after:{revision:b.version,hosts,failing:b.failingNow(),loads:b.webLoads()}});
}
class Observed extends PluginFailures{
  previous=this.followed.value;
  stamps=new WeakMap();
  version=0;
  serverReported(items){super.serverReported(items);capture(this,'server',{items})}
  webStarted(served,items){super.webStarted(served,items);capture(this,'start',{items,served})}
  webReported(items,published){super.webReported(items,published);capture(this,'apply',{items,published})}
  pageFailed(items){const news=super.pageFailed(items);capture(this,'page',{items},news);return news}
  worker(session,r){
    super.worker(session,r);
    capture(this,r.kind,{session,generation:r.incarnation,items:failedPlugins(r.report?.failed??[])});
  }
}
function runCase(running,scripts){
  const result=runsAll(running,scripts);
  runs.push({running:Object.fromEntries(running),scripts:scripts.map(({plugin,built})=>({
    name:plugin.name,dir:plugin.dir,digest:built.digest??'',failed_id:built.kind==='script'?0:1})),result});
  return result;
}
const core=suite();
evaluate(source('test/plugin-failures.test.ts'),{...core.scope,failedPlugins,PluginFailures:Observed,runsAll:runCase});
await core.execute(test=>{active={...test,steps:[]};records.push(active)});
assert.equal(records.length,18);
assert.equal(runs.length,4);

const format=suite();
function formatted(value){
  const result=failureLines(value);
  let message='',code='',unprintable='';
  try{
    if(isChordError(value))code=value.code;
    message=String(value instanceof Error?value.message:value);
  }catch{unprintable=typeof value}
  lines.push({message,code,unprintable,result});return result;
}
evaluate(source('test/failure-lines.test.ts'),{...format.scope,failureLines:formatted,failedPlugins:list=>{
  for(const item of list)formatted(item.error);
  return failedPlugins(list);
}});
const printed=await format.execute();
assert.equal(printed.length,4);

const names=evaluate(source('src/api/v1/shared/agent-names.ts'),{},'{agentKind,agentTool}');
const controlsSource=source('plugins/control/tool-names.ts');
const keys=Array.from(controlsSource.matchAll(/^export const (\w+)/gm),m=>m[1]);
const tools=evaluate(controlsSource,{...names,ControlPlugins:{name:'pi.control.plugins'}},'{'+keys.join(',')+'}');
const toolSuite=suite();
evaluate(source('plugins/control/test/tool-names.test.ts'),{...toolSuite.scope,...tools});
const catalog=await toolSuite.execute();
const fmt=evaluate(source('plugins/control/page-error-lines.ts'),tools,'{appliedPageErrorsLine,pageErrorLines}');
const toolCases=suite();
evaluate(source('plugins/control/test/page-error-lines.test.ts'),{...toolCases.scope,
  pageErrorLines:value=>{
    const result=fmt.pageErrorLines(value);
    const errors=value.errors.map(e=>({...e,plugin:e.plugin??'',component:e.component??'',where:e.where??'',actor:e.by.kind}));
    controls.push({op:'errors',dropped:value.dropped,errors,result});return result;
  },
  appliedPageErrorsLine:applied=>{
    const result=fmt.appliedPageErrorsLine(applied);
    controls.push({op:'apply',applied,result:result===undefined?[]:[result]});return result;
  }});
const controlCases=await toolCases.execute();
assert.equal(controlCases.length,2);
assert.equal(catalog.length,1);
const inventory=Object.entries(tools).filter(([k])=>k!=='CONTROL_TOOLS').map(([,v])=>v);
assert.equal(inventory.length,13);
save('internal/roomplugins/testdata/pi-plugin-failures.json',{records,runs,lines,printed,inventory,catalog,controlCases,controls});
console.log('Pi failure reports',records.length+printed.length+controlCases.length+catalog.length,'callbacks,',
  records.reduce((n,t)=>n+t.steps.length,0),'host states,',lines.length,'exceptions,',runs.length,'worker decisions,',
  inventory.length,'tool names,',controls.length,'error displays');
