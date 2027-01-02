// Execute pinned docs and switch logic. Fixture rows and callbacks are
// synthetic. A test cannot read files or provide an executable handler.
import assert from 'node:assert/strict';
import {join} from 'node:path';
import {source,evaluate,save} from './lib-pinned-roam.mjs';
const code=file=>source('plugins/docs/'+file+'.ts');
const cut=(s,a,b)=>{
  const start=s.indexOf(a),end=b?s.indexOf(b,start+1):s.length;
  assert.ok(start>=0&&end>start);return s.slice(start,end);
};
const ns='pi__docs__tools',DOCS_LIST=ns+'__list',DOCS_READ=ns+'__read';
const noop=()=>{},id=x=>x,invalid=(_k,m)=>Error(m),described=id;
const config=source('plugins/harness/tool-switches.ts');
const lib=evaluate(cut(config,'export const MANAGE'),{oneOf:(...v)=>v,arr:id,obj:id,method:noop,
  bool:noop,messages:{message:id},AgentTools:{},editor:'editor',admin:'admin',viewer:'viewer'},
  '{toolSwitches,switchOf,MANAGE}');
const {kind}=evaluate(cut(code('contract'),'export const DOCS_SWITCHES'),{
  docsPlugin:{thing:(_key,x)=>x},toolSwitches:lib.toolSwitches},'{kind:DocsToolsKind}');
assert.deepEqual(kind.seed.input.disabled,[]);
const orders=kind.input.disabled;
let give;
const {switchedTools}=evaluate(cut(source('plugins/harness/tool-switches-worker.ts'),'function withTick(','const Applies ='),{
  ...lib,thingHarness:(_s,_k,fn)=>give=fn,managedPart:off=>({manage:!off.includes(lib.MANAGE)}),
  againWhen:noop,forbidden:Error,until:async signal=>{signal.value.kind='live'}
},'{switchedTools}');
switchedTools({},kind,[DOCS_LIST,DOCS_READ].map(name=>({name,execute:()=>name})));
const asset=(thing,disabled)=>({thing,ref:{granted:new Set(['use']),state:{value:{kind:'live'}},disabled:{value:disabled}}});
const seed=asset('seed',[]);
const offers=[];
for(let bits=0;bits<8;bits++){
  const disabled=orders.filter((_,i)=>bits&(1<<i));
  const active=asset('room',disabled);
  const part=give([seed,active]);
  offers.push({disabled,tools:part.tools.map(x=>x.name),manage:part.manage});
}
const guarded=[];
for(const mode of ['live','loading','stale','denied','disabled','gone','overridden']){
  const here=asset('room',[]);
  const tool=give([seed,here]).tools[1];
  if(mode==='overridden')give([seed]);
  else if(mode==='gone')give([]);
  else if(mode==='disabled')here.ref.disabled.value=['read'];
  else if(mode==='denied')here.ref.granted.clear();
  else here.ref.state.value.kind=mode;
  guarded.push({mode,ok:await tool.execute({}, {}, {}).then(()=>true,()=>false)});
}
const ThisDevice={name:'pi.environments.this-device'},CODEMODE_TOOL_NAME='codemode';
const PI_ROAM_CODE={root:'/package',plugins:'/package/plugins',api:'/package/src/api',web:'/package/src/web',
  chord:'/chord',chordDocs:'/chord/docs',durable:'/durable',ai:'/ai'};
const identity=evaluate(code('identity-section'),{ThisDevice,CODEMODE_TOOL_NAME,PI_ROAM_CODE,DOCS_READ,DOCS_TOOLS:ns,
  section:(_key,fn)=>({render:fn}),shownText:(shown,k)=>shown[k]?.split('\n').slice(1,-1).join('\n')
},'{identitySection,codeText,IDENTITY_BASE,IDENTITY_TEXT}');
const cases=[],callbacks=[];
evaluate(cut(code('test/identity-section.test'),'const CODE ='),{...identity,ThisDevice,CODEMODE_TOOL_NAME,PI_ROAM_CODE,
  join,assert,DOCS_READ,context:{},describe:(_name,fn)=>fn(),it:(name,fn)=>callbacks.push([name,fn])});
for(const [name,fn] of callbacks){await fn();cases.push(name)}
assert.equal(cases.length,4);
const sections=[];
for(const codeMode of [false,true])for(const read of [false,true])for(const work of [false,true]){
  const value={things:new Map([['machines',[{kind:ThisDevice.name,granted:new Set(work?['work']:['read'])}]]])};
  const agent={tools:codeMode?[{name:CODEMODE_TOOL_NAME}]:[],callable:read?[{name:DOCS_READ}]:[]};
  const rendered=identity.identitySection({value}).render({agent,shown:{}});
  sections.push({codeMode,read,work,docs:rendered.includes(ns),paths:rendered.includes(PI_ROAM_CODE.root)});
}
const pages=[];
const textApi=evaluate(code('doc-text'),{invalid,DOCS_READ},'{outlineOf,headOf,partOf,partsOf,sectionOf}');
const worker=code('test/worker.test');
const {chunks}=evaluate(cut(worker,'const headings = Array.from','await writeFile'),{HEADINGS:5000},'{chunks:headings}');
const tree={text:'# Headings\n\n',headings:[{key:'h1',level:1,title:'Headings',at:0}]};
for(const [i,chunk] of chunks.entries()){
  tree.headings.push({key:'h'+(i+2),level:2,title:'Heading number '+(i+1),at:tree.text.length});
  tree.text+=chunk+(i===chunks.length-1?'':'\n');
}
let last=1;
for(let p=1;p<=last;p++){
  const page=textApi.outlineOf('test.docs-outline:headings','Headings',tree,true,p);
  last=page.pages;
  pages.push(page.headings.length);
}
assert.equal(pages.reduce((n,k)=>n+k,0),5001);
const sample='# Guide\n\nPlay.\n## Start\n🪴\n## Stop\nDone.\n';
const headings=[{key:'h1',title:'Guide',level:1,at:0},{key:'h2',title:'Start',level:2,at:sample.indexOf('## Start')},
  {key:'h3',title:'Stop',level:2,at:sample.indexOf('## Stop')}];
const loaded=evaluate(code('docs-found'),{...textApi,invalid,DOCS_LIST,DOCS_READ,PI_ROAM_CODE,
  SHIPPED_DOCS:[{topic:'guide',whole:false}],treeOf:text=>({text,headings}),
  readShippedDocAt:async()=>({text:{kind:'text',text:sample},path:'/work/guide.md'}),
  readShippedDoc:async()=>({kind:'text',text:sample}),
  statShippedDoc:async()=>({kind:'file',path:'/work/guide.md',size:Buffer.byteLength(sample)})
},'{listDocs,readDoc,outlineDoc}');
const rows={all:[],byName:noop};
const reads=[];
for(const work of [false,true]){
  for(const args of [{},{section:'h1'},{section:'Start'},{section:'h2',part:1},{section:'h3',part:2},
    {section:'missing'},{outline:true},{outline:true,page:2},{page:1},{outline:true,section:'h1'}]){
    const doc='pi:guide';
    const tools=evaluate(cut(code('docs-tools'),'export function docsTools('),{
      obj:id,opt:id,str:id,int:id,bool:id,defineTool:id,described,invalid,DOCS_LIST,DOCS_READ,
      DOC_ID_MAX:384,SECTION_ARG_MAX:1000,DocsList:{},DocText:{},DocOutline:{},Docs:{},union:id,
      answered:id,chord:fn=>fn({get:async()=>({read:args=>loaded.readDoc(rows,args,work,{}),
        outline:args=>loaded.outlineDoc(rows,args,{})})})
    },'docsTools()');
    const answer=await tools[1].execute({doc,...args},{},{}).catch(()=>null);
    reads.push({work,args,answer});
  }
}
assert.equal(reads.filter(r=>r.answer).length,8);
const listing=await loaded.listDocs({rows},undefined,false,{});
const search=code('test/search.test');
const queries=JSON.parse(cut(search,'["how to build a plugin','])')+']');
const server=code('test/server.test');
const misspellings=JSON.parse(cut(server,'[\n\t\t\t["pi.recipes"','] as const)').replace(/,\s*$/,'')
  .replace(/' \(did you mean "([^"]+)"\?\)'/g,'"$1"')+']');
const {nearIds}=evaluate(cut(code('docs-found'),'function nearIds(','/**\n * A doc\'s whole text'),{},'{nearIds}');
const close=misspellings.map(([doc,expected])=>{
  const found=nearIds(doc).find(name=>misspellings.some(([,id])=>id===name))??'';
  assert.equal(found,expected);
  return {doc,expected};
});
save('internal/roomplugins/testdata/pi-docs-tools.json',{cases,sections,orders,offers,guarded,pages,sample,headings,reads,listing,queries,close});
console.log(queries.length,'search queries and',close.length,'nearby ID results');
console.log(offers.length,'switch combinations,',guarded.length,'live guards,',cases.length,'identity callbacks,',
  sections.length,'identity projections,',reads.length,'read outcomes and 5,001 headings in',pages.length,'pages');
