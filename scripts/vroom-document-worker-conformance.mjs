// Reproduce the scripts and assertions in Pi's worker tests. Only
// checked-in programs from the pinned commit run. The text owner uses
// string offsets. SQLite concurrency and restart are exercised in V.
import assert from 'node:assert/strict';
import {runInNewContext} from 'node:vm';
import {source,evaluate,save} from './lib-pinned-roam.mjs';
import {adapter,constant,declarations} from './lib-pinned-document-text.mjs';

const md=name=>source('plugins/markdown-documents/'+name+'.ts');
const hooks=()=> {
  const cases=[];
  return {cases, it:(title,body)=>cases.push({title,body}),describe:(_,run)=>run()};
};
const contract=md('contract');
const names=evaluate(source('src/api/v1/shared/agent-names.ts'),{},'{agentKind,agentTool}');
const Workspace={name:'pi.things.workspace'};
const DocumentKind={name:'pi.markdown-documents.document',contract:{},info:{for:{}}};
const tick=(ref,kind)=>ref.granted.has(kind)?ref:undefined;
const fix=evaluate(source('plugins/harness/role-fix.ts'),{...names,Workspace},'ROLE_FIX');
const getThingWith=evaluate(source('plugins/harness/get-thing.ts'),{
  ...names,Workspace,ROLE_FIX:fix,withTicks:tick,forbidden:msg=>Error(msg)
},'getThingWith');
const things=source('src/things/thing-text.ts');
const mutation=source('src/things/text-mutations.ts');
const text=evaluate([
  declarations(mutation,['deleteOf','splitsPair','isHigh','isLow']),
  declarations(things,['replacementsAsMutations','stretchAsMutations','appliedAll','preview','textRefused']),
  adapter
].join('\n'),{},'{snapshot,replacementsAsMutations,applyMutation}');
function replace(markdown,edits) {
  const start=text.snapshot(markdown);
  let seq=0;
  const ops=text.replacementsAsMutations({text:start},edits,()=>String(++seq));
  return ops.reduce((state,op)=>text.applyMutation(state,op).state,start).text.toString();
}

const pages=new Map();
const workspace='00000000-0000-0000-0000-000000000010';
const viewed='00000000-0000-0000-0000-000000000011';
const owner={kind:'person',person:'anna'};
let number=100, events=[], expand;
const workerCases=[];
const assigned=new Map();
const context={principal:{kind:'worker',session:workspace},
  get:(_kind,{thing})=>reference(thing)};
function make(place,name,markdown='',role='editor'){
  const document='00000000-0000-0000-0000-'+String(++number).padStart(12,'0');
  pages.set(document,{place,name,markdown,role});
  return document;
}
function reference(id){
  const page=pages.get(id);
  assert.ok(page);
  return {
    granted:new Set(page.role==='viewer'?['read']:['read','write']),
    readText:async()=>({markdown:page.markdown}),
    writeText:async({markdown})=>{page.markdown=markdown;},
    edit:async({edits})=>{page.markdown=replace(page.markdown,edits);}
  };
}
const id=x=>x;
const installed={};
const facet=evaluate(md('worker').replace('export default defineFacet','const install = defineFacet'),{
  ...names,Workspace,DocumentKind,withTicks:tick,getThingWith,
  defineFacet:id,defineTool:id,obj:id,opt:id,str:id,answered:id,WorkspaceId:{},
  DocumentMarkdown:{},DocumentEdits:{},DocumentId:{},WORKSPACE_FROM:'',MAKER_NOTE:'',
  chord:fn=>fn(context),
  makeAsAgents:async(here,target,kind,{name,input})=>{
    assert.equal(kind,DocumentKind);
    return make(target??here,name,input.markdown);
  },
  thingTools:(_self,kind,group)=>{
    for(const tool of group.tools({here:workspace})){
      const key=names.agentTool(kind.name,tool.name);
      installed[key]=async raw=>{
        const args=structuredClone(raw);
        const entry={tool:key,args:JSON.stringify(args),result:'',failure:''};
        events.push(entry);
        try {
          const answer=await tool.execute(args,{},context);
          entry.result=JSON.stringify(answer);
          return answer;
        }catch(e){entry.failure=e.message;throw e}
      };
      assigned.set(key,tool.replay==='safe');
    }
  },
  thingMention:(_self,_kind,options)=>{expand=options.expand}
},'install');
facet({},{});
assert.equal(assigned.size,4);
const replayable=[...assigned].filter(([,safe])=>safe).map(([key])=>key);
assert.deepEqual(replayable,['pi__markdown_documents__document__read']);

const worker=md('test/worker.test');
const tests=hooks();
const start=worker.indexOf('describe("the document kind');
const cut=worker.indexOf('/** What the mention');
const resume=worker.indexOf('describe("a document\'s mention"');
assert.ok(start>0&&cut>start&&resume>cut);
const role=new Map();
const host={
  root:async(fn,_ctx,opts)=>{
    if(opts?.principal)assert.equal(opts.principal,owner);
    return fn({get:async(kind,args)=>{
      if(kind!==DocumentKind.contract)return {};
      return {edit:async({edits})=>{
        events.push({tool:'person',args:JSON.stringify({document:args.thing,edits}),result:'',failure:''});
        await reference(args.thing).edit({edits});
      }};
    }});
  }
};
evaluate(worker.slice(start,cut)+worker.slice(resume),{
  ...tests,assert,owner,by:owner,DocumentKind,Place:{},Things:{},t:{host},h:{workspace},context,pi:'pi',
  agents:()=>({kind:'agent',session:workspace}),
  store:{
    rolesAt:async id=>{assert.ok(pages.has(id));return []},
    setRole:async args=>{role.set(args.workspace,args.role)}
  },
  makeWorkspace:async()=>({workspace:viewed}),
  makeThing:async(_ref,_kind,{workspace,name,input})=>{
    assert.equal(role.get(workspace),'viewer');
    const thing=make(workspace,name,input.markdown,'viewer');
    events.push({tool:'seed',args:JSON.stringify({name,markdown:input.markdown,workspace}),
      result:JSON.stringify({document:thing}),failure:''});
    return {thing};
  },
  script:async code=>{
    // Only the worker test file constructs these strings. No model
    // output, network data or application input enters this evaluator.
    try {
      const value=await runInNewContext('(async()=>{'+code+'})()', {tools:installed},{timeout:2000});
      return structuredClone(value);
    }catch(e){
      assert.ok(events.at(-1)?.failure);
      return {error:'Error: '+e.message};
    }
  },
  expanded:async document=>{
    const budget={bytes:51200,lines:2000};
    const result=await expand(reference(document),budget,context);
    assert.equal(result.kind,'expanded');
    const part={text:result.content[0].text,cut:result.cut??''};
    events.push({tool:'mention',args:JSON.stringify({document,...budget}),
      result:JSON.stringify(part),failure:''});
    return {texts:['',part.text],cut:part.cut};
  }
});
assert.equal(tests.cases.length,8);
for(const [index,test] of tests.cases.entries()){
  events=[];
  await test.body();
  assert.ok(events.length>0);
  workerCases.push({index,events});
}
save('internal/roomreviews/pi-worker.json',{workspace,viewed,replayable,cases:workerCases});
console.log(tests.cases.length,'worker callbacks,',workerCases.flatMap(row=>row.events).length,'operations');

// Pi's test calls use UTF-16 units and include overlapping words.
const ranges=hooks(), calls=[];
const QUOTE_MAX=evaluate(constant(contract,'QUOTE_MAX'),{},'QUOTE_MAX');
const api=evaluate(md('source-range'),{QUOTE_MAX},'{wordsIn,matchAt,countStarting,cut,spaced}');
function run(kind,body,source,words,n){
  const result=body(source,words,n);
  const repeat=source.startsWith('*'.repeat(18000))?18000:0;
  if(repeat>0)source=source.slice(repeat);
  calls.push({kind,source,repeat,words,n,found:result!==undefined,
    start:result?.start??-1,end:result?.end??-1,occurrence:result?.occurrence??-1,
    count:typeof result==='number'?result:-1,kept:typeof result==='string'?result:''});
  return result;
}
evaluate(md('test/source-range.test'),{assert,...ranges,
  wordsIn:(source,words,n=0)=>run('words',api.wordsIn,source,words,n),
  matchAt:(source,words,n)=>run('match',api.matchAt,source,words,n),
  countStarting:(source,words,n)=>run('count',api.countStarting,source,words,n),
  cut:(source,n)=>run('cut',(source,_,n)=>api.cut(source,n),source,'',n)
});
assert.equal(ranges.cases.length,12);
for(const test of ranges.cases)await test.body();
const projections=[];
const rendered=evaluate(md('rendered-text'),{},'renderedText');
for(const source of ['plain','\r\nhead\r\n😀 and bold\rnext\n','a\r\n\r\nb\r\n','😀\r\nx\r\n😀']){
  const out=rendered(source);
  projections.push({source,markdown:out.markdown,
    live:Array.from({length:out.markdown.length+1},(_,i)=>out.source(i)),
    rendered:Array.from({length:source.length+1},(_,i)=>out.rendered(i))});
}
// Use the original range resolver. A single marked block and two text
// nodes stand in for the DOM. The integration test uses real DOM ranges.
const rangeOf=evaluate(declarations(md('highlights'),['rangeOf','nth','original','pointAt']),
  {BLOCK:'from',BLOCK_END:'to',NodeFilter:{SHOW_TEXT:4},Node:{DOCUMENT_POSITION_FOLLOWING:4},
    QUOTE_MAX, matchAt:api.matchAt, spaced:api.spaced},'rangeOf');
const input=md('test/documents.test');
const {PLAN,SECOND}=evaluate(constant(input,'PLAN')+'\n'+constant(input,'SECOND'),{},'{PLAN,SECOND}');
const at=PLAN.indexOf(SECOND)+SECOND.indexOf('first');
assert.equal(at,PLAN.lastIndexOf('first'));
function highlight(source,visible,selected,start,end) {
  const view=rendered(source);
  const cut=Math.floor(visible.length/2);
  const nodes=[{nodeValue:visible.slice(0,cut),at:0},{nodeValue:visible.slice(cut),at:cut}];
  const ownerDocument={
    createTreeWalker:()=>({nextNode:()=>nodes.shift()??null}),
    createRange:()=>({setStart(node,n){this.lo=node.at+n},setEnd(node,n){this.hi=node.at+n}})
  };
  const marker={getAttribute:key=>String(key==='from'?0:view.markdown.length)};
  const range=rangeOf({ownerDocument},[marker],view.markdown,
    {selected,start:view.rendered(start),end:view.rendered(end)});
  return {source,visible,selected,start,end,lo:range?.lo??-1,hi:range?.hi??-1};
}
const long='X'.repeat(QUOTE_MAX-1)+'😀';
const marks=[
  highlight(PLAN,PLAN,'first',at,at+5),
  highlight('first '+PLAN,'first '+PLAN,'first',at+6,at+11),
  highlight('A\r\n**Ship**','A\nShip','Ship',5,9),
  highlight('go   now','go \n now','go now',0,8),
  highlight('aaaa','aaaa','aa',1,3),
  highlight('same same','same','same',5,9),
  highlight('first','first','first',0,3),
  highlight('first rest','first rest','first',0,10),
  highlight(long,long,api.cut(long,QUOTE_MAX),0,long.length)
];
assert.equal(marks.filter(m=>m.lo>=0).length,6);
save('internal/roomreviews/pi-ranges.json',{cases:ranges.cases.length,calls,projections,marks});
console.log(marks.length,'highlight comparisons');
console.log(ranges.cases.length,'range callbacks,',calls.length,'operations,',projections.length,'line ending maps');
