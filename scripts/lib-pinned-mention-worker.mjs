// Replay the pinned worker cases through Sessions' submit, Mentions'
// actual worker and the Harness draft. Stand-ins below provide the registry,
// principals, clock-bound submit, reload and a model sink. No live account.
import assert from 'node:assert/strict';
import {mock} from 'node:test';
import {evaluate,save,revision} from './lib-pinned-roam.mjs';
import {sessionReference} from './vroom-session-reference.mjs';

function part(s,start,until) {
  const i=s.indexOf(start),j=s.indexOf(until,i);
  assert.ok(i>=0 && j>i,start);
  return s.slice(i,j);
}
const identity=x=>x;
const plugin=id=>({id:k=>id+'.'+k});
const failure=(code,message)=>Object.assign(new Error(message),{code});

export async function checkMentionWorker({git,roam,context}) {
  const {creation:schema}=await sessionReference(git,revision,
    'export * from "../../../chord/src/contracts/schema.ts"; export {compile} from "@earendil-works/pi-schema";');
  const m=key=>roam('plugins/mentions/'+key);
  const contract=m('contract');
  const c=m('contract.worker');
  const checkValue=evaluate(roam('src/api/v1/shared/check-value'),{compile:schema.compile},'checkValue');
  const agentKind=evaluate(roam('src/api/v1/shared/agent-names').split('const PART =')[0],{},'agentKind');
  const MENTIONS_TEXT=evaluate(m('section').split("/** The plugin's extension")[0],{},'MENTIONS_TEXT');
  const mentionsPlugin=plugin('pi.mentions');
  const defineMentionType=evaluate(part(contract,'export function defineMentionType','\n}')+'\n}',
    {TYPE_NAME_MAX:200},'defineMentionType');
  const PartyMention=evaluate(part(contract,'export const PartySubject =','export const PartyMention =')+
    'export const PartyMention = defineMentionType(mentionsPlugin.id("party"), PartySubject);',
    {...schema,PersonId:schema.str(),SessionId:schema.str(),mentionsPlugin,defineMentionType},'PartyMention');
  const MentionExpanders='types',SlashRewrites='rewrite',Expansion='expand',Mentions='check';
  const mentionExpander=evaluate(part(c,'export function mentionExpander','\n}')+'\n}',
    {MentionExpanders,collect:(self,key,items)=>self.contribute(key,items)},'mentionExpander');
  const partyExpander=evaluate(m('party'),{mentionExpander,PartyMention,sessionOf:identity},'partyExpander');
  const core={...context,WorkerRuntime:'runtime',SessionHarness:'harness',mentionsPlugin,Expansion,Mentions,
    SlashRewrites,MentionExpanders,agentKind,checkValue,forbidden:msg=>failure('forbidden',msg),
    invalid:(_,msg)=>failure('invalid',msg),isChordError:(e,code)=>e.code===code,
    reportError:(msg,err)=>console.error(msg+' '+err.message)};
  const expansion=evaluate(m('expansion'),core,'{serveExpansion,cutText,expandAt,INPUT_BUDGET,MENTION_BUDGET}');
  const serveMentions=evaluate(m('mentions-object'),{...core,...expansion,
    until:async reg=>reg.value,admitBySessionAccess:()=>true},'serveMentions');
  const INPUT_ENTRY='pi.harness.input',session='robot',AgentConversation='conversation',ROOT_CONVERSATION=1;
  const harness=roam('plugins/harness/contract');
  const own=roam('plugins/harness/own');
  const senderText=evaluate(own.slice(own.indexOf('export function senderText')),{},'senderText');
  const {inputDraft,inputMentions}=evaluate(harness.slice(harness.indexOf('export function inputDraft('),
    harness.indexOf('[];',harness.indexOf('const NO_MENTIONS:'))+3),
    {senderText,INPUT_ENTRY},'{inputDraft,inputMentions}');
  const conv=roam('plugins/sessions/agent-conversation');
  const submitSource=part(conv,'submit: async ({ parts,','\n\t\t\t\t},')+'\n}';
  const cases=[],rows=[],registries={types:new Map()},services={};
  let row,viewer,running,entries,seen,serial;
  const background=context.BACKGROUND_CONTEXT;
  const host={serve:(key,fn)=>{services[key]=fn;},
    root:(fn,bound=background,opts={})=>fn(Object.assign(context.withTelemetry({
      metrics:{counter:name=>({add:n=>{const key=name.split('.').at(-1);row[key]+=n;}})}
    },bound),{principal:opts.principal,get}))};
  const self={registry:key=>({get value(){return registries[key];}}),contribute:(key,value)=>{
    if (key===MentionExpanders) for (const v of value) registries.types.set(v.type.name,{value:v});
    else registries[key]=value;
  }};
  registries.runtime={host};
  registries.harness={objects:{here:{info:{value:{workspace:session}}}},ready:async()=>{}};
  partyExpander(self);
  expansion.serveExpansion(host);
  serveMentions(host);
  const worker=services[Expansion]({},self);
  const composer=services[Mentions]({conversation:ROOT_CONVERSATION},null,null,self);
  const sink={submit:async(_,input,ctx)=>{
    if(seen.has(input.requestId)) return;
    const call=context.withCancel(ctx);
    running=call;
    try {
      const result=await input.mentions?.(Date.now()+10000,call.context);
      const draft=inputDraft(input.author,result?.text??input.text,result?.mentions??[]);
      const entry={...draft.entry,model:[{role:'user',content:draft.content}]};
      if(!entries.length) entries.push({kind:'pi.system',model:[{sections:{mentions:MENTIONS_TEXT}}]});
      entries.push(entry);
      seen.add(input.requestId);
    } catch(e) {
      if(call.context.abortSignal.aborted) throw failure('released','reload');
      throw e;
    } finally {running=undefined;}
  }};
  const feed=evaluate(part(conv,'function said(','/** A page of ')+
    '\nconst api={'+submitSource+'};',{...core,SAID_MAX:1000000,MENTIONS_MAX:100,
      messages:{message:()=>''},open:async()=>({harness:sink,conversation:1}),
      conversation:1,session,authorOf:identity,chatDigest:async()=>undefined},'api');
  function get(key) {
    if(key===Expansion) return {expand:async (given,ctx)=>{
      const result=await worker.expand(given,ctx);
      if(given.deadline<=Date.now() && !running) row.direct=result;
      return result;
    }};
    if(key===Mentions) return {granted:viewer?[]:['check'],check:async (query,ctx)=>{
      try {
        const answers=await composer.check(query,ctx);
        row.checks.push({...query,answers});
        return answers;
      } catch(e) {row.denied.push(ctx.principal.kind);throw e;}
    }};
    assert.equal(key,AgentConversation);
    return {submit:async (arg,ctx)=>{
      const trial={parts:arg.parts,request:arg.requestId,readable:[...suite.readable]};
      row.sends.push(trial);
      try { return await feed.submit(arg,ctx); } catch(e) {trial.error=e.code;throw e;}
    }};
  }
  const s={n:{person:async name=>({kind:'person',person:'ann',name}),role:async()=>{viewer=true;}},
    agentOf:async()=>session};
  const pause=ms=>new Promise(resolve=>setTimeout(resolve,ms));
  const w={host,errors:[],harness:async()=>({durable:{waitForIdle:async()=>{},
    root:async()=>({entries:async()=>({items:entries})})}}),reload:async()=>{
      const call=running;
      row.reloaded=true;
      if(!call) return;
      await pause(50);
      if(running===call) call.cancel(failure('released','reload'));
    }};
  const test=m('test/worker.test');
  const suite=evaluate(part(test,'const testNames =','const MENTIONS =')+
    test.slice(test.indexOf('function as<T>')),{...core,...expansion,...schema,
    describe:(_,fn)=>fn(),it:(name,a,b)=>cases.push({name,run:b??a}),mock,assert,s,w,session,context:background,
    plugin,PartyMention,defineMentionType,MENTIONS_MAX:100,defineFacet:identity,mentionExpander,
    MENTIONS:{name:'pi.mentions'},MENTIONS_TEXT,AgentConversation,ROOT_CONVERSATION,INPUT_ENTRY,inputMentions,
    withTicks:identity,epochNow:Date.now,uuidv7:()=>String(++serial),faux:{setResponses:()=>{}},
    fauxAssistantMessage:identity,telemetry:{getMetrics:()=>['expansions','cut'].map(k=>
      ({name:mentionsPlugin.id(k),value:row[k]}))},ids:{thing:identity,folder:identity},
    eventually:async(fn,ok)=>{for(let i=0;i<200;i++){if(ok(fn())) return;await pause(5);}assert.fail('gate');},
    cutText:(text,lines,bytes)=>{
      const result=expansion.cutText(text,lines,bytes);
      row.cuts.push({text:text.length>1000?'':text,size:text.length,lines,bytes,result});
      return result;
    }},`({TYPES,readable,asked,gated,reset(){
      readable.clear();texts.clear();errors.clear();gated.length=0;rewrite=undefined;asked.length=0;
    }})`);
  suite.TYPES.facet(host,self);
  assert.equal(cases.length,28);
  for(const {name,run} of cases) {
    suite.reset();
    entries=[];seen=new Set();serial=0;viewer=false;
    row={name,sends:[],checks:[],denied:[],cuts:[],expansions:0,cut:0};
    await run();
    row.inputs=entries.filter(e=>e.kind===INPUT_ENTRY);
    row.asked=[...suite.asked];
    row.cancelled=suite.gated.some(g=>g.cancelled);
    // Repetition in the five-way byte-budget case. Expand it again in V.
    for(const e of row.inputs) for(const block of e.model[0].content) if(/^x{1000,}$/.test(block.text)){
      block.repeatX=block.text.length;delete block.text;
    }
    rows.push(row);
  }
  save('internal/roommentions/pi-worker.json',{section:MENTIONS_TEXT,rows});
  console.log('Roam mentions worker',rows.length,'cases,',rows.flatMap(r=>r.inputs).length,'model inputs');
}
