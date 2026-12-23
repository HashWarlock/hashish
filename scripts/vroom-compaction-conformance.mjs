// Evaluate only immutable Pi context and compaction decisions from Git blobs.
// No provider, scheduler, hooks, storage or external packages are loaded.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo,mode]=process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length!==4)
  throw Error('Usage: node scripts/vroom-compaction-conformance.mjs <pi-repository> --check|--write');
const {revision}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[0-9a-f]{40}$/);
function source(file) {
  return execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',revision+':packages/'+file],
    {encoding:'utf8'});
}
function excerpt(text,from,until) {
  const start=text.indexOf(from), end=until?text.indexOf(until,start):text.length;
  assert.ok(start>=0 && end>start,'Missing pinned declaration '+from);
  return text.slice(start,end);
}
const harness=file=>source('durable/src/harness/'+file+'.ts');
const compact=harness('compaction'), context=harness('context');
const js=stripTypeScriptTypes([
  // Both source modules have a private contentText helper.
  excerpt(source('ai/src/utils/text.ts'),'export function contentText','/**\n * Render a later')
    .replaceAll('contentText','systemContentText'),
  excerpt(source('ai/src/utils/estimate.ts'),'const CHARS_PER_TOKEN'),
  excerpt(context,'const EXCLUDED_STOP_REASONS','/** Head marker'),
  excerpt(context,'function leadWithSystem','function settle('),
  excerpt(context,'export function orderToolResults'),
  excerpt(harness('agent'),'export const DEFAULT_COMPACTION_POLICY','\n};')+'\n};',
  excerpt(compact,'const TOOL_RESULT_MAX_CHARS','const SUMMARY_PREFIX'),
  excerpt(compact,'export function compactionPolicy','function summaryFailure'),
  excerpt(compact,'export function serializeConversation','/** Place a summary'),
  excerpt(harness('generation'),'function thresholdCompaction','/** Error text for a generation'),
  'function maximum(policy,model) {return '+excerpt(compact,'Math.min(\n\t\t\t\t\tMath.floor(0.8','\n\t\t\t\ttail:').trim().replace(/,$/,'')+';}',
  'export {leadWithSystem,contribute,summaryText,thresholdCompaction,maximum};',
].join('\n'),{mode:'strip'});
assert.doesNotMatch(js,/^import\s/m);
const pi=await import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));

const policies=[];
const model={provider:'local',modelId:'chat'};
const shape=fields=>Object.fromEntries(Object.entries(fields)
  .map(([name,v])=>[name.replace(/[A-Z]/g,c=>'_'+c.toLowerCase()),v]));
const settings=(defaults,exact)=>({
  defaults:shape(defaults),model_overrides:{'local/chat':shape(exact),'local/other':{reserve_tokens:99}},
});
const pick=fields=>({...fields,modelOverrides:{'local/other':{reserveTokens:99}}});
for (const enabled of [undefined,true,false]) for (const general of [undefined,true,false]) {
  for (const exact of [undefined,true,false]) for (const layer of [false,true]) {
    const global=layer?{reserveTokens:33,backgroundTokens:17}:{};
    const own={enabled,keepRecentTokens:layer?4:undefined};
    const both={enabled:general,reserveTokens:layer?0:undefined,keepRecentTokens:10};
    const choice={enabled:exact,keepRecentTokens:layer?undefined:0,backgroundTokens:0};
    const harness=pick({...pi.DEFAULT_COMPACTION_POLICY,...global});
    harness.modelOverrides['local/chat']=both;
    const conversation=pick(own);
    conversation.modelOverrides['local/chat']=choice;
    policies.push({harness:settings(global,both),conversation:settings(own,choice),
      expected:shape(pi.compactionPolicy({compaction:harness},model,conversation))});
  }
}
for (const [base,actual] of [[{},{}],[{enabled:false},{enabled:true,reserveTokens:17}]]) {
  policies.push({harness:{defaults:shape(base)},conversation:{defaults:shape(actual)},
    expected:shape(pi.compactionPolicy({compaction:{...pi.DEFAULT_COMPACTION_POLICY,...base}},model,actual))});
}

const text=value=>({type:'text',text:value});
const thought=value=>({type:'thinking',thinking:value});
const call=(id,args={})=>({type:'toolCall',id,name:'lookup',arguments:args});
const image={type:'image',mimeType:'image/png',data:'AA=='};
const user=content=>({role:'user',content,timestamp:1});
function assistant(content,usage={},stopReason='stop') {
  return {role:'assistant',content,usage:{totalTokens:0,input:0,output:0,cacheRead:0,cacheWrite:0,...usage},
    stopReason,timestamp:2};
}
const result=(id,value)=>({role:'toolResult',toolCallId:id,toolName:'lookup',content:[text(value)],timestamp:3});
const system={role:'system',content:[text('line'),text('next')],sections:{base:'header',gone:null,blank:'',end:'footer'},
  toolsAdded:[{name:'lookup',parameters:{type:'object'}}],toolsRemoved:['previous'],timestamp:4};
const ask=user('How do I open this room?'), next=user('Continue'), done=assistant([text('Done.')]);
const measured=assistant([text('done')],{totalTokens:73,input:1000});
const cached=assistant([text('cached')],{input:4,output:7,cacheRead:10,cacheWrite:20});
const calls=assistant([call('a',{path:'a/b.ts',active:true}),text('Reading'),call('b',{name:'café',k:[1,null,false]})]);
const first=result('a','First'),second=result('b','Second');
const views=[];
function view(name,groups,options={}) {
  const {marker=0, baseline=-1, extra=[]}=options;
  const entries=groups.map((messages,i)=>({
    id:marker&&i===0?marker:i*2+1,messages,baseline:i===baseline,
  }));
  const contributions=entries.map(row=>pi.contribute({model:row.messages},undefined));
  const ordered=pi.orderToolResults(contributions.flat());
  const initial=entries[baseline]?.messages.find(m=>m.role==='system');
  const messages=pi.leadWithSystem(ordered,initial);
  const snapshot={entries,contributions,messages,head:marker?entries[0]:undefined};
  const tokens=pi.estimateContext(snapshot,extra);
  const prefix=Math.max(0,entries.length-1);
  const summarized=pi.summarizedMessages(snapshot,prefix);
  const checks=[];
  for (const keep of [0,1,4,12,40,100,150,250,2000,100000]) {
    const cut=pi.selectCut(snapshot,keep);
    const plan=cut===undefined?{cut:-1}:{cut,first_kept:entries[cut].id,tail:Math.max(...entries.map(e=>e.id))};
    checks.push(plan);
  }
  // Compare both sides and equality at each automatic threshold.
  const triggers=[];
  for (const policy of [
    {enabled:true,reserveTokens:17,backgroundTokens:9,keepRecentTokens:1},
    {enabled:true,reserveTokens:17,backgroundTokens:0,keepRecentTokens:1},
    {enabled:false,reserveTokens:17,backgroundTokens:9,keepRecentTokens:1},
  ]) {
    const windows=[0,tokens+16,tokens+17,tokens+18,tokens+25,tokens+26,tokens+27];
    triggers.push(windows.map(window=>pi.thresholdCompaction(snapshot,{model:extra},window,policy)??''));
  }
  views.push({name,head:!!marker,entries,extra,tokens,prefix,summarized,checks,triggers});
}
view('empty',[]);
view('only head',[[ask]],{marker:15});
view('nothing but the head to summarize',[[ask],[next]],{marker:15});
view('single',[[ask]]);
view('all display', [[],[],[]]);
view('baseline first',[[ask],[system],[measured],[next]],{baseline:1});
view('late baseline',[[ask],[measured],[system],[next]],{baseline:2});
view('late system change',[[ask],[measured],[system],[next]],{extra:[user('planned')]});
view('two measurements',[[ask],[measured],[next],[cached],[done]],{extra:[system]});
view('marker excludes old measurement',[[user('Earlier')],[ask],[measured],[done],[next]],{marker:17});
view('new measurement after marker',[[user('Earlier')],[measured],[next],[cached],[done]],{marker:4});
view('omission',[[ask],[],[done],[],[next]]);
view('reverse results',[[ask],[calls],[next],[second],[first],[done]]);
view('duplicate result',[[ask],[calls],[first],[result('a','Duplicate')],[done]]);
view('missing before new answer',[[ask],[calls],[next],[done],[first]]);
view('invisible orphan',[[result('other','orphan')],[ask],[next]]);
view('huge last result',[[ask],[calls],[result('a','a'.repeat(901))]]);
view('tool boundary',[[ask],[calls],[result('b','x'.repeat(7100))],[measured],[next],[done]]);
view('several messages per entry',[[ask,calls],[next,first],[second,done],[next]]);
view('steering at result',[[ask],[calls],[next,second],[first],[measured],[done]]);
view('steering at new assistant',[[ask],[calls],[next,measured],[first],[done]]);
view('tail skipped',[[ask],[next],[system],[]]);
view('filtered assistant',[[ask],...['error','aborted','deferred'].map(reason=>[assistant([text('omitted')],{},reason)]),[done]]);
view('image',[[ask],[user([text('a'),image,text('b')])],[done]],{extra:[system]});
view('assistant usage rebased',[[ask],[measured,done,cached],[next]],{extra:[measured]});
view('strict threshold',[[ask],[measured],[next],[done]],{extra:[next]});

const samples=[];
for (const messages of [
  [],[ask,done],[system],[user('')],[assistant([text('')])],
  [system,user([text('hello'),image,text('there')]),assistant([thought('omit'),text('Hi'),text('✅')]),calls,first,second],
  [assistant([call('id',{nest:{string:'line\n"\\',amount:1.25,yes:true},a:[false,null,'🐝']})])],
  [user([image])],[{...first,content:[image,text('x'),text('y')]}],[assistant([thought('only')])],
  ...[1999,2000,2001,2500].map(n=>[result('b','x'.repeat(n))]),
  [result('a','🐝'.repeat(1002))],[result('a','界'.repeat(2100))],
]) samples.push({messages,tokens:messages.map(pi.estimateMessageTokens),expected:pi.serializeConversation(messages)});

const summaries=[
  assistant([text('  first'),text('next \t')]),assistant([text('\u00a0你好\ufeff')]),assistant([text('  ')]),
  assistant([thought('skip')]),assistant([text('ignore'),call('x')]),
  ...['error','aborted','length','toolUse','deferred'].map(reason=>assistant([text('unfinished')],{},reason)),
].map(message=>({message,expected:pi.summaryText(message)??''}));
const limits=[];
for (const reserve of [0,1,4,5,19,300,16384,9007199254740991]) {
  for (const model_limit of [-1,0,3,128,8192]) {
    limits.push({reserve,model_limit,expected:pi.maximum({reserveTokens:reserve},{maxTokens:model_limit})});
  }
}

const path=new URL('../hashish/internal/durable/testdata/pi-compaction.json',import.meta.url);
const data={revision,policies,views,samples,summaries,limits};
const fields=Object.entries(data).map(([name,value])=>'  '+JSON.stringify(name)+': '+
  (Array.isArray(value)?'[\n    '+value.map(row=>JSON.stringify(row)).join(',\n    ')+'\n  ]':JSON.stringify(value)));
const content='{\n'+fields.join(',\n')+'\n}\n';
if (mode==='--write') writeFileSync(path,content);
else assert.equal(readFileSync(path,'utf8'),content,'Durable compaction fixture changed');
console.log('Durable compaction:',policies.length,'policies,',views.length,'views,',
  views.length*10,'cuts,',views.length*21,'thresholds,',samples.length,'serializations,',
  summaries.length,'summary outcomes,',limits.length,'request limits',mode);
