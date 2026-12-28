// Node 24. Evaluate the pinned tool filters, name resolution, call-time
// grant checks and outcomes. No model server, package installs or sessions.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo,mode]=process.argv.slice(2);
assert.ok(repo&&process.argv.length===4&&['--write','--check'].includes(mode));
const {revision}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.equal(revision,'24110871cb139a4a4cfb77fcec32cc6ceb147708');
const source=file=>execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',revision+':'+file+'.ts'],
  {encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}});
const plugin=name=>source('apps/roam/plugins/'+name);
const sub=name=>plugin('subagents/'+name);
function part(text,from,to) {
  const start=text.indexOf(from),end=to===undefined?text.length:text.indexOf(to,start+1);
  assert.ok(start>=0&&end>start,from);
  return text.slice(start,end);
}
function fn(text,name) {
  const start=text.search(new RegExp('^(?:export )?(?:async )?function '+name+'\\(','m'));
  const end=text.indexOf('\n}',start);
  assert.ok(start>=0&&end>start,name);
  return text.slice(start,end+2);
}
function compile(parts,names,deps={}) {
  const code=stripTypeScriptTypes(parts.join('\n').replace(/^export /gm,''));
  assert.doesNotMatch(code,/\bimport\s*[('"]|^\s*import\s/m);
  return Function(...Object.keys(deps),'"use strict";\n'+code+'\nreturn {'+names+'};')(...Object.values(deps));
}
const tools=sub('tool'),outcome=sub('outcome');
const defs=compile([sub('names'),part(tools,'const KEPT = '),part(tools,'const registries = ','/** Subagent `name`'),
  fn(tools,'answerOf'),part(outcome,'const STOPPED = ','/** What `settled`'),fn(outcome,'ended'),
  fn(sub('agents'),'byWork')],'granted,recognized,registryOf,answerOf,ended,byWork,SUBAGENT_ACTIONS,subagentTool',
  {CODEMODE_TOOL_NAME:'codemode'});
const filter=compile([
  fn(source('packages/durable/src/codemode/describe'),'namespacesOf'),
  fn(plugin('harness/installed-tool'),'mainOnlyTool'),
  part(plugin('harness/tool-allowlist'),'const KEPT = ')
],'allowedTools',{CODEMODE_TOOL_NAME:'codemode',REPLY_TOOL:'reply'});
const code={name:'script',tools:[{name:'codemode'}]};
const inventory=[{name:'direct',tools:[{name:'read'},{name:'release',scope:'main'}]},
  {name:'products',namespace:{name:'catalog'},tools:[
    {name:'catalog_check',callers:['tools']},{name:'catalog_update',callers:['tools'],scope:'main'}]},
  code,{name:'subagents',namespace:{name:'pi__subagents__tools'},tools:defs.SUBAGENT_ACTIONS.map(action=>({
    name:defs.subagentTool(action),callers:['tools'],scope:['spawn','update','stop'].includes(action)?'main':undefined}))}];
const installed={installed:()=>inventory,tools:()=>inventory.flatMap(extension=>extension.tools.map(tool=>({extension,tool})))};
const offers={direct:[{name:'read'}],codemode:[{name:'codemode'}],namespaces:[{name:'catalog'}]};
const selectors=['read','catalog','catalog_check','release','codemode','unknown'];
const grants=[];
for(let mask=-1;mask<64;mask++){
  const input=mask<0?null:selectors.filter((_,i)=>mask&(1<<i));
  const choices=input===null?null:defs.recognized(input,offers);
  const installedTools=filter.allowedTools(choices,installed,code);
  assert.ok(installedTools.codemode);
  const allowed=installedTools.tools.map(tool=>tool.name);
  assert.ok(!allowed.includes('release')&&!allowed.includes('catalog_update')&&!allowed.includes(defs.subagentTool('spawn')));
  grants.push({inherit:input===null,input:input??[],allowed,shown:defs.granted(choices,offers,false)});
}
const check=compile([part(sub('tool-gate'),'export function gatedTool(')],'gatedTool',{
  forbidden:message=>Error(message),withTicks:ref=>ref.granted?ref:undefined,
  until:async(state,ok,ctx)=>{state.value.kind=ctx.after;assert.ok(ok(state.value));}});
const actions=[];
for(const status of ['live','ended','loading'])for(const active of [false,true])
for(const use of [false,true])for(const enabled of [false,true]){
  const state={value:{kind:status}};
  const ref={state,enabled:{value:enabled},granted:use};
  let ran=false;
  const tool=check.gatedTool({name:'send',execute:async()=>{ran=true;}},{thing:'own',ref},()=>active);
  try {await tool.execute({},null,{after:'live'});} catch(err){assert.match(err.message,/subagents:/);}
  actions.push({status,active,use,enabled,live:state.value.kind==='live',ran});
}
const aliases=[];
for(let mask=0;mask<8;mask++){
  const rows=[1,2,3].map(id=>[id,{name:'reviewer',archived:!!(mask&(1<<(id-1)))}]);
  aliases.push({archived:rows.map(r=>r[1].archived),id:defs.registryOf({conversations:new Map(rows)}).get('reviewer')});
}
const answers=[{state:'answered',text:'Checked'},defs.ended('aborted'),defs.ended('model_error')].map(defs.answerOf);
const rows=['idle','busy','failed','busy','stopped'].map((kind,i)=>({id:i+1,run:{kind},lastActivityAt:i+1}));
const order=defs.byWork(rows).map(row=>row.id);
const output=new URL('../hashish/internal/durable/testdata/pi-subagents.json',import.meta.url);
const data={revision,grants,actions,aliases,answers,order};
const body='{\n'+Object.entries(data).map(([key,value])=>'  '+JSON.stringify(key)+': '+
  (Array.isArray(value)?'[\n'+value.map(row=>'    '+JSON.stringify(row)).join(',\n')+'\n  ]':JSON.stringify(value))).join(',\n')+'\n}\n';
if(mode==='--write')writeFileSync(output,body);
else assert.equal(readFileSync(output,'utf8'),body);
console.log(grants.length,'allowlists,',actions.length,'live grant checks,',aliases.length,'name lookups,',answers.length,'outcomes and one ordered list');
