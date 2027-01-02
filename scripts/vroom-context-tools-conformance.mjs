// Differential fixtures from the pinned tree. Only synthetic data enters
// Durable or the disposable FTS index. No network, accounts or model API.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {mkdtempSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {stripTypeScriptTypes} from 'node:module';
import {source,evaluate,save,revision} from './lib-pinned-roam.mjs';
import {checkContextReplays,checkSearchDeadline} from './lib-pinned-context-coverage.mjs';
import {sessionReference} from './vroom-session-reference.mjs';
import {pinnedDatabase} from './vroom-search-database.mjs';

const git=(...args)=>execFileSync('git',['--no-replace-objects','-C',process.argv[2],...args],
  {encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}});
const {SessionImpl,MemoryStorage,range,context,creation:schema}=
  await sessionReference(git,revision,'export * from "../../../chord/src/contracts/schema.ts"; export {compile} from "@earendil-works/pi-schema";');
const SearchDatabase=await pinnedDatabase(p=>stripTypeScriptTypes(source(p.slice('apps/roam/'.length))),
  js=>'data:text/javascript;base64,'+Buffer.from(js).toString('base64'));
const plugin=p=>source('plugins/context/'+p);
const harness=source('plugins/harness/contract.ts');
const senderText=evaluate(source('plugins/harness/own.ts').split('export function senderText').map(
  (piece,i)=>i?'function senderText'+piece:'').join(''),{},'senderText');
const input=evaluate(harness.slice(harness.indexOf('export function inputDraft('),
  harness.indexOf('[];',harness.indexOf('const NO_MENTIONS:'))+3),
  {senderText,INPUT_ENTRY:'pi.harness.input'},'{inputDraft,inputAuthor,saidParts}');
function extract(s,name){
  const i=s.indexOf('function '+name+'(');
  assert.ok(i>=0,name);
  return s.slice(i,s.indexOf('\n}',i)+2);
}
const searchable=evaluate(extract(source('plugins/search/worker.ts'),'searchable'),
  {...input,INPUT_ENTRY:'pi.harness.input',epochOf:n=>n},'searchable');
const checkValue=evaluate(source('src/api/v1/shared/check-value.ts'),{compile:schema.compile},'checkValue');
const names=evaluate(plugin('own.ts'),{ContextToolsKind:{name:'pi.context.tools'},
  agentTool:(kind,op)=>kind.replaceAll('.','__')+'__'+op},'{READ_TOOL,SEARCH_TOOL,HANDOFF_TOOL}');
const {READ_TOOL,SEARCH_TOOL,HANDOFF_TOOL}=names;
const deps={...schema,...input,...names,checkValue,described:(s,description)=>({...s,description}),
  HistoryEntryId:schema.int({min:1,max:Number.MAX_SAFE_INTEGER}),invalid:(_,msg)=>Error(msg),defineTool:t=>t};
const quotes=evaluate(plugin('history-excerpts.ts'),deps,
  '{excerptPage,excerptAuthor,HistoryExcerpt,linePrefix,READ_BUDGET}');
const reads=evaluate(plugin('history-read.ts'),deps,'{ReadParameters,rangeCursor,readEntries}');
const mode='codemode',SearchHistory={name:'pi.search.history'};
const tools=evaluate(plugin('history-tools.ts'),{...deps,...quotes,...reads,CODEMODE_TOOL_NAME:mode,
  section:(_,build)=>build,conversationKey:String,SearchHistory,chord:(fn,ctx)=>fn(ctx),
  withCancel:context=>({context,cancel(){}})},'{historyRead,historySearch,historySection,unavailable}');
const handoff=evaluate(plugin('handoff.ts'),deps,'handoffTool()');
const messages=evaluate(plugin('messages.ts'),{formatNumber:String,contextPlugin:{
  messages:({en})=>({message:(id,...args)=>typeof en[id]==='function'?en[id](...args):en[id]})}},'messages');
const HANDOFF_CARD=evaluate(plugin('handoff-card.ts'),{messages},'HANDOFF_CARD');
const registry=new Map();
evaluate(plugin('web.tsx'),{...names,messages,HANDOFF_CARD,defineFacet:fn=>fn(null,{contribute(){}}),
  thingPage(){},ContextToolsKind:{},HistoryIcon:null,ContextToolsMake:null,ContextToolsSettings:null,
  Translations:{},toolCard:(_,name,card)=>registry.set(name,{value:{card}})});
const cards=[...registry].flatMap(([name,{value:{card}}])=>[false,true].map(running=>({
  name,running,expected:running?card.running():card.describe()})));
assert.equal(cards.length,6);
const sections=[];
for(const code of [false,true])for(const search of [false,true])for(const read of [false,true]){
  const names=[...search?[SEARCH_TOOL]:[],...read?[READ_TOOL]:[]];
  const agent={tools:code?[{name:mode}]:[],callable:names.map(name=>({name}))};
  sections.push({code,names,expected:tools.historySection()({agent})??''});
}
const tests=[],excerpts=[],cases=[],controls=[],changes=[],traces=[];
const observed={excerpts,cases,controls,changes};
// The three history-read callbacks record their selectors first. The
// bridge invokes them in order after constructing the durable conversation.
const argumentsRead=[];
function position(){
  const counts=Object.fromEntries(Object.entries(observed).map(([key,rows])=>[key,rows.length]));
  counts.cases+=argumentsRead.length;
  return counts;
}
const ids=new Proxy({},{get:()=>s=>s}),fauxText=text=>({type:'text',text});
let serial=0;
const fauxToolCall=(name,args,options={})=>({type:'toolCall',name,arguments:args,id:'call-'+(++serial),...options});
const fauxAssistantMessage=(content,options={})=>({role:'assistant',timestamp:1,
  content:typeof content==='string'?[fauxText(content)]:content,...options});
const common={assert,context,...names,...input,ids,MemoryStorage,fauxToolCall,fauxAssistantMessage,fauxText,
  fauxThinking:thinking=>({type:'thinking',thinking}),ROOT_CONVERSATION_ID:1,WorkspaceMention:{name:'workspace'},
  messages,HANDOFF_CARD,ToolCards:Symbol(),pageStandIns:async()=>({host:{registry:()=>({value:registry})},close(){}})};
async function run(file,imports={}){
  const pending=[],before=[],after=[],start=[],end=[];
  const body=plugin('test/'+file).replace(/const PLUGINS = \[[^;]+;/,'const PLUGINS=[];');
  evaluate(body,{...common,...imports,describe:(_,fn)=>fn(),it:(name,fn)=>pending.push({name,fn}),
    before:fn=>start.push(fn),after:fn=>end.push(fn),beforeEach:fn=>before.push(fn),afterEach:fn=>after.push(fn)});
  const initial=position();
  for(const setup of start)await setup();
  for(const [index,{name,fn}] of pending.entries()){
    const begin=position();
    const first=index===0?initial:begin;
    try{
      for(const setup of before)await setup();
      await fn({mock:{method:(obj,key,value)=>{obj[key]=value}}});
      tests.push({file,name});
    }catch(err){console.error(name,err.message.slice(0,180));throw err}
    finally{for(const finish of after)await finish()}
    traces.push(Object.fromEntries(Object.entries(position()).map(([k,end])=>[k,[first[k],begin[k],end]])));
  }
  for(const close of end)await close();
}
await run('handoff-card.test.ts');
await run('web.test.tsx');
await run('history-excerpts.test.ts',{...quotes,excerptPage:rows=>{
  const expected=quotes.excerptPage(rows);excerpts.push({rows,expected});return expected;
}});
console.log('Pi context assertions',tests.length);

const ownerless={ownership:{kind:'ownerless'}};
async function open(store){
  const session=new SessionImpl(store,()=>1);
  const commit=fn=>session.commit(fn,context);
  const {id}=await commit(tx=>tx.createRootConversation());
  assert.equal(id,1);
  // Reserve Vroom's six initial configuration document ids.
  for(let i=0;i<6;i++)await commit(tx=>tx.createConversation(ownerless));
  const room=id=>({id,commit,context:()=>range.readContext(session,store,id,context),
    entries:async(_,n)=>({items:(await rows(id)).toReversed().slice(0,n)})});
  const rows=async(conversationId=1)=>(await commit(tx=>tx.scanEntries({conversationId,order:'ascending'},500))).items;
  const root=room(id),api={conversationId:id,commit};
  return {root:()=>root,api,rows,commit,createConversation:async o=>room((await commit(tx=>tx.createConversation(o))).id),
    close:()=>session.close(context)};
}
let current;
await run('history-read.test.ts',{createModels(){},createRegistry(){},Harness:{open:async store=>current=await open(store)},
  rangeCursor:reads.rangeCursor,readEntries:async(tx,id,args)=>{
    const out=await reads.readEntries(tx,id,args);
    argumentsRead.push(structuredClone(args));
    return out;
  }});
current=await open(new MemoryStorage());
const root=current.root();
await current.commit(async tx=>{
  const first=argumentsRead[0].entries[0]-2;
  for(let n=1;n<=8;n++){
    const row=await tx.appendEntry(root.id,{kind:n===8?'pi.compaction':'pi.user',
      model:[{role:'user',content:'message '+n,timestamp:0}],...n===8?{head:first+5}:{}});
    assert.equal(row.id,first+n-1);
  }
});
async function invoke(d,tool,args,ctx,limit=10,held=false){
  const expected=await tool.execute(args,d.api,ctx);
  cases.push(structuredClone({name:tool.name,args,limit,held,rows:await d.rows(),expected}));
  return expected.structuredOutput;
}
assert.equal(cases.length,0);
for(const args of argumentsRead)await invoke(current,tools.historyRead(),args,context);
assert.equal(cases.length,argumentsRead.length);
argumentsRead.length=0;
await current.close();
console.log('Pi Durable reads',cases.length);

const ContextToolsKind={name:'pi.context.tools',contract:Symbol('context')};
const CONTEXT_SWITCHES=['search','read','handoff','manage'],DEFAULT_SEARCH_LIMIT=10;
let serverConfig,worker;
function options(){
  let state,impl;
  // Record the transaction's own write. Both parallel flips can have
  // committed by the time the earlier caller's promise resolves.
  const waiting=[];
  function write(value){
    state=value;
    changes.push({...waiting.shift(),expected:structuredClone(value)});
  }
  const settings={
    get value(){return state},
    async update(f){write(f(structuredClone(state)))}
  };
  const wrap=(op,fn)=>async values=>{
    waiting.push({op,values});
    return fn(values);
  };
  evaluate(plugin('server.ts'),{...deps,ContextToolsKind,CONTEXT_SWITCHES,DEFAULT_SEARCH_LIMIT,SearchLimit:schema.int(),
    ContextSwitch:schema.str(),defineFacet:f=>f({}),thingServer:(_,kind,config)=>serverConfig=config,
    contextPlugin:{thingValue:()=>({at:()=>settings,start:async(_,value)=>write(value)})}});
  const make=wrap('make',input=>serverConfig.making({thing:'here',input},context));
  impl=serverConfig.implement({thing:'here',self:{derive:(a,f)=>({value:f(a)})}});
  const ref={state:{value:{kind:'live'}},get disabled(){return impl.disabled()},get searchLimit(){return impl.searchLimit()},
    switchTool:wrap('switch',impl.switchTool),configure:wrap('configure',impl.configure)};
  return {make,ref};
}
const withTicks=r=>r,manage=['config','configure','make','switch'].map(k=>({name:'pi__context__tools__'+k}));
function workerPart(){
  evaluate(plugin('worker.ts'),{...names,...tools,CONTEXT_SWITCHES,ContextToolsKind,withTicks,
    defineFacet:fn=>fn({},{}),thingHarness:(_,kind,fn)=>worker=fn,thingTools(){},
    CONTEXT_TOOLS_DECLARATION:{},handoffTool:()=>handoff,forbidden:msg=>Error(msg),
    managedPart:off=>({management:off.includes('manage')?[]:manage}),againAll(){},againWhen(){}});
  return worker;
}
const owner=async()=>({person:'test'}),Things=Symbol('things');
async function testServer(){
  const settings=options();
  await settings.make({});
  const root=fn=>fn({get:key=>key===Things?settings:settings.ref});
  return {settings,host:{root,async get(){throw Error('worker only')},accept(link){link.onMessage(()=>{this.fed=true})}},
    client:()=>({root}),close(){}};
}
const AsyncFunction=Object.getPrototypeOf(async()=>{}).constructor;
const session='aaaaaaaa-abcd-4abc-8abc-0123456789ab';
async function testHarness(server){
  const d=await open(new MemoryStorage()),root=d.root(),{ref}=server.settings;
  const dir=mkdtempSync(join(tmpdir(),'context-pi-'));
  const db=new SearchDatabase(join(dir,'search.sqlite'),'startup');
  const key={session,conversation:'1'};
  server.host.accept({onMessage:f=>f({kind:'hold',type:'pi.search.feed'})});
  const held=!server.host.fed;
  const history={async search(request){
    const rows=await d.rows();
    const {generation,through=0}=db.bookmark(session,'1');
    const last=rows.at(-1)?.id??0;
    if(!held&&last>through)db.index({...key,generation,after:through,through:last,
      messages:rows.filter(r=>r.id>through).map(searchable).filter(Boolean)});
    return db.history({session,...request});
  }};
  const host={get:async name=>{assert.equal(name,SearchHistory);return history}};
  const queue=[],results=[],part=workerPart();
  let config={};
  root.configure=opts=>{config=opts};
  root.agent=()=>{
    const p=part([{thing:'here',ref}]);
    return {tools:config.modelTools??[{name:mode},...p.tools.filter(t=>t.direct)],
      callable:[...p.tools.filter(t=>!t.direct),...p.management].filter(t=>!config.tools?.remove?.some(x=>x.name===t.name))};
  };
  const append=draft=>d.commit(tx=>tx.appendEntry(1,draft));
  const user=content=>[{role:'user',content,timestamp:1}];
  root.reset=text=>append({kind:'pi.reset',head:'self',model:user(text)});
  root.compact=async()=>append({kind:'pi.compaction',head:(await d.rows()).at(-1).id,model:user(queue.shift().content)});
  d.waitForTask=async task=>{assert.equal(task.kind,'pi.compaction');return {state:{outcome:{status:'completed'}}}};
  async function execute(call){
    const {tools:direct,callable}=root.agent();
    if(call.name===mode){
      const bound={};
      for(const t of callable){
        if(t.execute)bound[t.name]=args=>invoke(d,t,args,host,ref.searchLimit.value,held);
        else if(t.name.endsWith('__config'))bound[t.name]=()=>({disabled:ref.disabled.value,searchLimit:ref.searchLimit.value});
      }
      // The code strings are exclusively the pinned tests' literal scripts.
      const script=new AsyncFunction('tools','api','searchTools',call.arguments.code);
      const value=await script(bound,()=>callable.map(t=>t.description).join('\n'),async()=>callable);
      return {output:[fauxText(JSON.stringify(value))]};
    }
    const tool=direct.find(t=>t.name===call.name);
    assert.equal(tool.name,HANDOFF_TOOL);
    try{
      const answer=await tool.execute(tool.prepareArguments(call.arguments),d.api,host);
      controls.push({args:call.arguments,expected:answer});
      return answer;
    }catch(err){controls.push({args:call.arguments,error:err.message});throw err}
  }
  async function ask(text){
    const draft=input.inputDraft({kind:'person',person:'user',name:'Alex'},text,[]);
    await append({...draft.entry,model:user(draft.content)});
    for(;;){
      const f=queue.shift();
      const message=typeof f==='function'?f(await root.context()):f;
      await append({kind:'pi.assistant',model:[message]});
      if(message.stopReason!=='toolUse')break;
      for(const call of message.content.filter(c=>c.type==='toolCall')){
        let result;
        try{result=await execute(call)}catch(e){result={isError:true,output:[fauxText(e.message)]}}
        const isError=!!result.isError;
        results.push({isError,tool:call.name,text:result.output[0].text});
        await append({kind:'pi.tool-result',model:[{role:'toolResult',content:result.output,isError,
          toolCallId:call.id,toolName:call.name,timestamp:1}]});
        if(result.control?.handoff)await root.reset(result.control.handoff);
      }
    }
    return {status:'done'};
  }
  return {host,harness:()=>({durable:d}),held:(_,f)=>assert.ok(f({granted:new Set(['use'])})),ask,
    sections:()=>{const line=tools.historySection()({agent:root.agent()});return new Map(line?[['history',line]]:[])},
    respond:xs=>queue.push(...xs),results:()=>results,
    async close(){await d.close();db.close();rmSync(dir,{recursive:true,force:true})}};
}
const adapters={testServer,testHarness,TEST_MODEL_PROVIDER:{},INPUT_ENTRY:'pi.harness.input',conversationKey:String,
  SearchHistory,binaryCodec:{decode:v=>v},async eventually(fn,ok){const value=await fn();assert.ok(ok(value),JSON.stringify(value).slice(0,200));return value},
  machineOwner:owner,withTicks,Things,ContextToolsKind,within(){},
  async makeThing(settings,kind,{input}){await settings.make(input);return {thing:'here'}}};
await run('history-tools.test.ts',adapters);
await run('switches.test.ts',adapters);
const bundle={tests,cases,excerpts,controls,sections,cards,changes,unavailable:tools.unavailable()};
const packed=JSON.stringify(bundle).replace(/([xab])\1{999,}/g,s=>'~repeat('+s[0]+','+s.length+')~');
save('internal/roomcontext/testdata/pi-context-tools.json',JSON.parse(packed));
checkContextReplays(traces);
await checkSearchDeadline();
console.log('Pi assertions',tests.length,'reads/searches',cases.length,'handoffs',controls.length,'settings',changes.length);
