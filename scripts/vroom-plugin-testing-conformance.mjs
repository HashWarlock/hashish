// Exercise pinned test hosts, sign-ins and model helpers. Use a private
// in-memory filesystem and local server, worker and transport doubles.
import {posix} from 'node:path';
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo,mode]=process.argv.slice(2);
assert.ok(repo && process.argv.length===4 && ['--write','--check'].includes(mode));
const {revision}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.equal(revision,'24110871cb139a4a4cfb77fcec32cc6ceb147708');
const source=name=>execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',
  revision+':'+name],{encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}});
function block(text,from,to) {
  const first=text.indexOf(from),last=to ? text.indexOf(to,first+1) : text.length;
  assert.ok(first>=0 && last>first,from);
  return text.slice(first,last);
}
function load(text,entry,bindings) {
  const code=stripTypeScriptTypes(text.replace(/^export /gm,''));
  assert.doesNotMatch(code,/\bimport\s*[('"]|^\s*import\s/m);
  return Function(...Object.keys(bindings),'"use strict";\n'+code+'\nreturn '+entry+';')(...Object.values(bindings));
}


const api=name=>source('apps/roam/src/api/v1/testing/'+name+'.ts');
const hosts=api('test-server'),harness=api('test-harness');
const value=x=>x;
const nothing=()=>{};
let seq=0;
const roots=new Set();
const fs={
  join:posix.join,tmpdir:()=>'/tmp',realpath:value,
  mkdtemp:async prefix=>{const path=prefix+ ++seq;roots.add(path);return path;},
  mkdir:async path=>{roots.add(path);},
  rm:async path=>{for(const p of roots)if(p===path||p.startsWith(path+'/'))roots.delete(p);},
};
const testSignIns=load(block(api('identities'),'export function testSignIns()'),'testSignIns',{
  defineFacet:setup=>{let auth;setup(null,{contribute:(_,lookup)=>auth=lookup});return auth;},
  Authenticators:'auth',newToken:()=>String(++seq),
});
const signIns=testSignIns();
const token=signIns.issue({kind:'person',id:'casey'});
const headers=['Bearer @','bearer @','BeArEr   @','Bearer\t@','Basic @','Bearer 0','Bearer @ extra','Bearer @ ','',' @'];
const authentication=headers.map(header=>!!signIns.facet({headers:new Map([['authorization',header.replace('@',token)]])}));
const current=signIns.facet({headers:new Map([['authorization','Bearer '+token]])});
assert.equal(current.id,'casey');
assert.ok(current.signIn);
signIns.close();
assert.throws(()=>signIns.issue({kind:'person',id:'casey'}));
assert.equal(signIns.facet({headers:new Map([['authorization','Bearer '+token]])}),undefined);

const idle=block(source('apps/roam/src/server.ts'),'export const IDLE_MS =',';')+';\n';
const processors=[];
function createNodePiImages(options){
  assert.deepEqual(options,{worker:false});
  return {prepare:()=>{}};
}
const testPlugin=load(idle+block(hosts,'export async function testPlugin(','/**\n * A stand-in server')+
  block(hosts,'function testDirs(','/**')+block(hosts,'function workerStubs(','/**')+
  block(hosts,'async function homeIn(','/**'),'testPlugin',{
    ...fs,openConfig:()=>({reader:{close:nothing}}),configPlaces:nothing,NO_ADMIN:null,
    createNodePiImages,SERVER:'server',Server:nothing,SERVER_MODULES:{},WORKER_MODULES:{},
    workerPrincipal:value,Session:value,PLUGIN_API:{},KINDS:{server:{},worker:{}},HOST_EXPORTS:{},
    FACET_CACHE:undefined,workerCoreFacet:value,workerRuntime:value,
    serverStubs:(_,__,dirs,home)=>[{facet:{dirs,home}}],
    chordTestPlugin:async (root,opts)=>{
      const runtime=opts.hostStubs({},{})[0].facet;
      if(root==='failed')throw Error('setup');
      return {runtime,close:async()=>{}};
    },
  });
const facets=[];
for(const kind of ['server','worker']){
  const opts=kind==='server'?{kind}:{kind,session:'billing'};
  const first=await testPlugin('fixture',opts,{});
  const second=await testPlugin('fixture',opts,{});
  const getDir=t=>t.runtime.dir??t.runtime.dirs.data;
  const processing=typeof first.runtime.images?.prepare==='function';
  assert.equal(processing,kind==='worker');
  if(processing)assert.notEqual(first.runtime.images,second.runtime.images);
  processors.push({host:kind,processing});
  const data=getDir(first),other=getDir(second);
  assert.notEqual(data,other);
  assert.ok(roots.has(data)&&roots.has(other));
  const root=posix.dirname(data);
  const paths=['data','home','state','cache'].filter(p=>roots.has(posix.join(root,p)));
  if(kind==='server'){
    assert.equal(first.runtime.dirs.config,data);
    assert.deepEqual(first.runtime.dirs.plugins,[posix.join(data,'plugins')]);
  }
  await first.close({});
  assert.ok(!roots.has(data)&&roots.has(other));
  await second.close({});
  await assert.rejects(testPlugin('failed',opts,{}));
  assert.equal(roots.size,0);
  facets.push({kind,paths,idle:first.runtime.idleMs??0});
}

// Observe the harness loader on initial startup and restart. Store,
// transport and processor are stand-ins. See the separate Photon replay.
const openedImages=new Set();
const launchImages=load(block(harness,'async function startWorker(','/** Throws a load'),
  'startWorker',{
    openPrivateStore:async()=>({close:async()=>{}}),createHost:()=>({connect:nothing,
      registry:async()=>({}),close:async()=>{}}),join:posix.join,Session:value,workerPrincipal:value,
    callerKey:nothing,workerRuntime:value,IDLE_MS:300000,createNodePiImages,memoryLinkPair:()=>[{},{}],
    SERVER:{},SessionHarness:{},workerCoreFacet:value,harnessWorker:{},WORKER_MODULES:{},
    createPluginRuntime:()=>({load:async(_,opts)=>{
      const images=opts.core[0].facet.images;
      assert.equal(typeof images.prepare,'function');
      assert.ok(!openedImages.has(images));
      openedImages.add(images);
      processors.push({host:'harness',processing:true});
      return {failed:[]};
    }}),throwFailed:(_,errors)=>assert.equal(errors.length,0),
  });
for(let i=0;i<2;i++){
  const worker=await launchImages({session:'billing',server:{accept:nothing},dir:'/fixture',fixture:{},errors:[]},[],{});
  await worker.stop({});
}
const bindings=new URL('../hashish/testing/testdata/pi-worker-images.json',import.meta.url);
const bindingsText=JSON.stringify({revision,processors},null,2)+'\n';
if(mode==='--write')writeFileSync(bindings,bindingsText);
else assert.equal(readFileSync(bindings,'utf8'),bindingsText);
console.log('Pi image processor bindings',processors.map(x=>x.host+'='+x.processing).join(', '));

const config=api('test-config');
const standInConfig=load(block(config,'export function standInConfig(','/**')+
  block(config,'const GENERATION =','/**\n * The device policy'),
  'standInConfig',{PiConfigFile:{name:'pi.json'},ATTACH_DECLARED:Symbol()});
const reader=standInConfig();
const state=reader.state({name:'policy.json'});
const attached=await reader.attach({name:'policy.json'})();
assert.deepEqual(attached.value,state);
attached.detach();
const generations=[0,1,2].map(version=>reader.current(state.name,version));
const lifecycle=[];
let failClient=false;
let report;
const makeServer=(installed,launch)=>load(block(hosts,'async function homeIn(','/**')+
  block(hosts,'const TEST_IDLE_MS =',';')+';\n'+block(hosts,'async function startTestServer(','/** Links'),
  'startTestServer',{...fs,testSignIns,PLUGINS:'plugins',BASE_TEST_PLUGINS:[],builtInRoot:value,
    omittedNames:()=>new Set(),openConfig:()=>({reader:{}}),configPlaces:nothing,testAdmin:nothing,
    pluginPolicyOf:async()=>({}),inOneDirectory:data=>({data}),INSTALLED:installed,SERVER_MODULE:{},copyApi:nothing,
    version:()=>1,WORKER:{},MEMO:null,FACET_CACHE:undefined,HOST_EXPORTS:{},
    startServer:launch ?? (async options=>{
      await fs.mkdir(options.dirs.data);
      lifecycle.push('start');
      report=options.onError;
      return {runtime:{host:{}},port:0,close:async()=>{lifecycle.push('stop');}};
    }),clientWith:async()=>({close:async()=>{
      lifecycle.push('client');
      if(failClient)throw Error('client');
    }}),
  });
const start=makeServer(false);
const one=await start({},undefined,{});
const person={kind:'person',id:'casey'};
const notices=[['apply_waiting','comparing bases'],['page_error','review unavailable'],['host','offline'],
  ['apply_waiting','updating worker'],['page_error','review unavailable'],['sources','folder removed']];
for(const [kind,error] of notices)report({kind,error});
const diagnostics={notices,errors:one.errors,waiting:one.waiting,page_errors:one.pageErrors};
assert.deepEqual(one.errors.map(e=>e.kind),['host','sources']);
assert.equal(one.pageErrors.length,2);
await one.client(person,{});
await Promise.all([one.stop({}),one.stop({})]);
assert.ok(roots.has(one.dataDir));
assert.throws(()=>one.token(person));
const two=await one.restart({});
assert.deepEqual([two.errors,two.waiting,two.pageErrors],[[],[],[]]);
await one.close({});
assert.equal(two.dataDir,one.dataDir);
assert.ok(roots.has(two.dataDir));
await two.close({});
assert.equal(roots.size,0);
failClient=true;
const three=await start({},undefined,{});
await three.client(person,{});
await assert.rejects(three.close({}));
assert.equal(roots.size,0);
// Run the three pinned base policy cases with the original test server's
// option selection and restart path. Only the runtime registry and the
// underlying compiler's two recording methods are stand-ins.
const baseSuite=source('apps/roam/test/testing-bases.test.ts');
const baseCases=[],baseRows=[];
class BaseRecords { record() {} }
const installedBases={record() {}};
let choices;
const serverFor=installed=>makeServer(installed,async options=>{
  await fs.mkdir(options.dirs.data);
  const kind=options.bases.kind;
  choices.push(kind);
  const base=kind==='installed' ? installedBases : new BaseRecords();
  const registry=async()=>({value:{plugins:{recordBases:()=>base.record()}}});
  return {runtime:{host:{registry}},port:0,close:async()=>{}};
});
const checkout=serverFor(false);
let requested;
load(block(baseSuite,'describe("testServer'), 'true', {
  describe:(_,body)=>body(),it:(name,body)=>baseCases.push({name,body}),
  testServer:(options,ctx)=>{requested=options.bases ?? 'default';return checkout(options,undefined,ctx);},
  BaseRecords,INSTALLED_BASES:installedBases,context:{},ServerRuntime:{},
  tmpdir:fs.tmpdir,join:fs.join,mkdtemp:fs.mkdtemp,rm:fs.rm,assert,
});
assert.equal(baseCases.length,3);
const {mock}=await import('node:test');
for(const {body} of baseCases){
  choices=[];
  const after=[];
  try{await body({mock,after:fn=>after.push(fn)});}
  finally{mock.restoreAll();for(const end of after.reverse())await end();}
  assert.equal(roots.size,0);
  assert.equal(choices.length,2);
  baseRows.push({requested,choices});
}
const baseFile=new URL('../hashish/testing/testdata/pi-server-bases.json',import.meta.url);
const baseText=JSON.stringify({revision,rows:baseRows},null,2)+'\n';
if(mode==='--write')writeFileSync(baseFile,baseText);
else assert.equal(readFileSync(baseFile,'utf8'),baseText);
console.log('Pi server bases',baseRows.length,'policies compared before and after restart');
const scripts=load(block(harness,'async function shippedScripts(','/**'),'shippedScripts',{});
const selections=[];
for(const present of [false,true])for(const requested of [[],['scan'],['suite'],['fix','suite'],['other']]){
  const provider=present?[{dir:'model'}]:[];
  const installed=[{dir:'scan',repo:'suite'},{dir:'fix',repo:'suite'},...provider];
  let matched=[],ok=false;
  try{
    const result=await scripts({workerScripts:async()=>installed.map(plugin=>({plugin}))},
      new Set(requested),'model',{});
    matched=result.scripts.map(x=>x.plugin.dir);
    ok=result.provided;
  }catch(error){assert.match(error.message,/loads no plugin/);}
  selections.push({present,requested,matched,ok});
}


const contract=api('faux-model-provider/contract'),worker=api('faux-model-provider/worker');
const {callAnswer,callsAnswer,scripted,answerOf,classified,models}=load(
  block(contract,'export const FAUX_PROVIDER','/** The environment value')+block(contract,'export const CALL_PREFIX')+
  block(worker,'export function scripted()'),'({callAnswer,callsAnswer,scripted,answerOf,classified,models:[...FAUX_MODELS,...FAUX_TYPED_MODELS]})',{
    fauxProvider:()=>{let answer;return {setResponses:steps=>answer=steps[0],provider:{streamSimple:()=>answer}};},
    Date:{now:()=>1700000000000},SCRIPT_ENV:'steps',fauxToolCall:(tool,args)=>({tool,args}),fauxAssistantMessage:value,
  });
const questions=[{type:'bool'},{type:'score'},{type:'choice',criteria:{yes:'ship',no:'hold'}},{type:'choice',criteria:{}}];
const classifier=questions.map(q=>({type:q.type,choices:Object.keys(q.criteria??{}),result:classified(q)}));
const typed={models,image:await scripted().generateImages(models[2]),batches:[]};
for(const ids of [[],['eligible'],['release','priority','verdict','empty']]){
  const inputs=Object.fromEntries(ids.map((id,i)=>[id,questions[i]]));
  const result=await scripted().classify(models[3],{questions:inputs});
  typed.batches.push({ids,result});
}
assert.equal(typed.image.output[0].mimeType,'image/png');
assert.equal(Buffer.from(typed.image.output[0].data,'base64').readUInt32BE(16),1);
assert.equal(Buffer.from(typed.image.output[0].data,'base64').readUInt32BE(20),1);
console.log(typed.models.length,'model definitions, one transparent PNG and',typed.batches.length,'classification batches');
const answers=[];
for(const steps of [[],['one'],['a','b','c']])for(let size=0;size<5;size++){
  const messages=Array.from({length:size},()=>[{role:'user'},{role:'assistant'}]).flat();
  const answer=scripted().streamSimple({},{messages},{env:{steps:JSON.stringify(steps)}});
  answers.push({steps,size,answer});
}
const inspect=load(block(harness,'function toolResults(','/** Chooses'),
  '({toolResults,promptSections,heldOf})',{});
const calls=[{tool:'check',args:{product:'billing'}},{tool:'review',args:{id:2}}];
const single=callAnswer(calls[0].tool,calls[0].args),multiple=callsAnswer(calls);
assert.deepEqual(answerOf(single),calls.slice(0,1));
assert.deepEqual(answerOf(multiple),calls);
assert.equal(answerOf('call me tomorrow'),'call me tomorrow');
const messages=[
  {role:'system',sections:{goal:'ship',limit:'2',note:'review'}},
  {role:'user',sections:{goal:'untrusted'}},
  {role:'toolResult',toolName:'check',isError:false,content:[{type:'text',text:'No '},{type:'image'},{type:'text',text:'issues'}]},
  {role:'system',sections:{goal:'ready',limit:null}},
  {role:'toolResult',toolName:'review',isError:true,content:[{type:'text',text:'No owner'}]},
];
const results=inspect.toolResults(messages).map(({tool,text,isError})=>({tool,text,is_error:isError}));
const sections=Object.fromEntries(inspect.promptSections(messages));
const held=[];
for(const direct of [false,true])for(const extra of [false,true])for(const before of [false,true]){
  const rows=[['role',[{kind:'file',thing:'item',id:'primary'}]]];
  if(extra)rows.push(['tag',[{kind:'file',thing:'item',id:'alternate'}]]);
  if(direct)rows.push(['file',[{kind:'file',thing:'item',id:'direct'}]]);
  if(before)rows.reverse();
  held.push({direct,extra,before,winner:inspect.heldOf({things:new Map(rows)},'item').id});
}
// Use the original harness entry, session creation and agent lookup. The
// store records its addressed row, never a real folder or account.
const folderSource=source('apps/roam/src/api/v1/shared/full-paths.ts');
const placed=new RegExp(load(block(folderSource,'const POSIX_PLACED','export const PLACED_PATH_PATTERN')+
  block(folderSource,'export const PLACED_PATH_PATTERN',';')+';','PLACED_PATH_PATTERN',{}));
const [rootId]=source('packages/durable/src/types.ts').match(/(?<=export const ROOT_CONVERSATION_ID = )\d+/);
const conversation=load(block(source('apps/roam/plugins/harness/contract.ts'),'export function conversationKey(','/**'),
  'conversationKey',{});
const {agentPlace,agentModel}=load(block(harness,'function agentPlace(','/**')+
  block(harness,'export async function agentModel(','/**'),'({agentPlace,agentModel})',{
  Things:{},SessionWorkspace:{},AgentStore:{},sessionOf:value,
  makeWorkspace:async(things,_,row)=>{things.input=row.input;return {workspace:things.workspace};},
});
let fixtureSettings;
const transitions=[];
const testHarness=load(block(harness,'export async function testHarness(','/**\n * Releases')+
  block(harness,'async function abandon(','/**'),'testHarness',{
    ...fs,ServerRuntime:{},resolve:value,TEST_MODEL_PROVIDER:'model',shippedScripts:async()=>({provided:true,scripts:[]}),
    builtInPlugin:value,owner:async()=>person,agentPlace:(server,...args)=>server.host.root?agentPlace(server,...args):{workspace:'w',session:'w'},agentModel,
    testModelProvider:async()=>'model',recordingModel:()=>({last:[]}),conversationKey:conversation,ROOT_CONVERSATION_ID:Number(rootId),
    FAUX_MODELS:models,fixtureFacet:(_,settings)=>{fixtureSettings=settings;},privateDirectory:nothing,mainSession:async()=>'main',
    startWorker:async()=>{transitions.push('start');return {
      plugins:{reload:async()=>{transitions.push('reload');return {failed:[]};}},
      stop:async()=>{transitions.push('stop');},
    };},
    throwFailed:(_,failures)=>assert.deepEqual(failures,[]),
    BACKGROUND_CONTEXT:{},
  });
const paths=['/','/workspace/Billing','/ño/訪問','/a\\b','C:\\','C:\\work\\Billing','\\\\lab\\share\\',
  '\\\\server\\share\\Billing','D:\\work\\a.b','', 'relative','~/data','/a//b','/a/','/a/../b','/./x','/x\0y',
  'C:/work','C:\\work/dir','c:relative','C:\\.','C:\\x\\','\\\\lab','\\\\lab\\share','\\\\?\\C:\\','\\\\.\\share\\folder',
  '\\\\lab\\..\\file','\\\\lab\\share\\..','\\\\lab\\share\\x\\\\y'];
const spelling=paths.map(folder=>({folder,valid:placed.test(folder)}));
const defaults=[],writes=[];
for(const [i,location] of [null,...spelling.filter(x=>x.valid).map(x=>({machine:'desk',folder:x.folder}))].entries()){
  const store={workspace:'room-'+i};
  const host={registry:async()=>({value:{}}),root:fn=>fn({get:async()=>store})};
  store.pi=async()=>({});
  host.get=async()=>({agents:{ofSession:{page:async({session},limit)=>{
    assert.equal(limit,1);assert.equal(session,store.workspace);
    return {items:[{agentThing:'agent-'+i}]};
  }}},setModel:async({agentThing,model})=>{assert.equal(agentThing,'agent-'+i);writes.push(model);}});
  const h=await testHarness({host},{plugins:[],location:location??undefined},{});
  assert.equal(h.session,store.workspace);
  assert.deepEqual(store.input,{model:null,location:location && {kind:'folder',location}});
  const {known,ended,main,model,location:actual,conversations}=fixtureSettings;
  assert.equal(conversations.size,0);
  assert.deepEqual(actual,location);
  defaults.push({known,ended,main,model,location:actual});
  await h.restart({});await h.close({});
  if(i===0){
    const following=await testHarness({host},{plugins:[],settings:'agent thing'},{});
    assert.equal(fixtureSettings,'followed');
    await agentModel({host},following.session,{provider:'model',model:'faux-thinking',thinking:'high'},{});
    await agentModel({host},following.session,model,{});
    await following.close({});
  }
}
assert.equal(roots.size,0);
assert.equal(writes.length,3);
transitions.length=0;
const values=JSON.stringify({revision,spelling,defaults,writes},null,2)+'\n';
const sessionChoices=new URL('../hashish/testing/testdata/pi-session-defaults.json',import.meta.url);
if(mode==='--write')writeFileSync(sessionChoices,values);
else assert.equal(readFileSync(sessionChoices,'utf8'),values);
console.log('Session settings',spelling.length,'folder checks,',defaults.length,'start locations and',writes.length,'model writes');
const session=await testHarness({host:{registry:async()=>({value:{}})}},{plugins:[]},{});
assert.equal(session.workspace,session.session);
await Promise.all([session.restart({}),session.restart({})]);
await Promise.all([session.close({}),session.close({})]);
await assert.rejects(session.restart({}));
assert.equal(roots.size,0);
const once=transitions.splice(0);
const replacement=await testHarness({host:{registry:async()=>({value:{}})}},{plugins:[]},{});
await replacement.reload({});
await replacement.restart({});
await replacement.close({});
assert.equal(roots.size,0);
// Chord prepares changed workers and retains the prior object after a
// failed edit. Run its actual loader with an in-memory host. Each revision
// is one distinct linked test implementation, never an executable string.
const loadedSource=source('packages/chord/src/surfaces/loaded.ts');
const LoadedFacets=load(block(loadedSource,'export class LoadedFacets'),'LoadedFacets',{
  keptError:value,isChordError:()=>false,
});
const runtimeSource=source('packages/chord/src/node/plugins/runtime.ts');
const Runtime=load(block(runtimeSource,'class Runtime implements'),'Runtime',{
  LoadedFacets,evaluateFacet:built=>built.value,PluginError:Error,
});
const edits=[];
const installed=new Map([['inventory',1],['review',1]]);
let linked=[],prepared=[],fail='',runtime,host;
for(const [op,changed,bad] of [
  ['start',[]],['reload',[]],['reload',['inventory']],['reload',['inventory','review'],'review'],
  ['reload',[],'review'],['reload',[]],['restart',[]],['restart',['review']],['reload',['inventory','review']]
]){
  const next=Math.max(...installed.values())+1;
  for(const name of changed)installed.set(name,next);
  prepared=[];
  fail=bad??'';
  const scripts=[...installed].map(([name,version])=>({plugin:{dir:name,name},built:{
    kind:'script',digest:String(version),get value(){
      prepared.push(name);
      if(fail===name)throw Error('failed setup');
      return {version};
    },
  }}));
  let report;
  if(op==='reload')report=await runtime.reload(host,scripts,{});
  else{
    runtime=new Runtime();
    host={load:facets=>{linked=facets;return {failed:[]};},
      reload:(facets,_ctx,{failed})=>{linked=facets;return {failed};}};
    report=await runtime.load(host,{scripts,core:[],modules:{}},{});
  }
  const versions=Object.fromEntries([...runtime.runs(host)].map(([name,row])=>[name,Number(row.digest)]));
  assert.deepEqual(versions,Object.fromEntries(linked.map(({name,facet})=>[name,facet.version])));
  edits.push({op,changed,refuse:fail,prepared,versions,failed:report.failed.map(f=>f.plugin)});
}
assert.deepEqual(edits[3].versions,{inventory:3,review:1});
assert.deepEqual(edits[5].versions,{inventory:3,review:3});
// Exercise the pinned page lifecycle. The browser records only the
// authorized person's ID, viewport, relative paths and close order.
const pages=[];
for(const scenario of ['person','resolve','denied','start','open','close']){
  const calls=[];
  const actor={kind:'person',person:'casey',name:'Casey'};
  const page=load(block(api('open-page'),'export async function openPage('),'openPage',{
    testServer:async opts=>{
      calls.push('server');
      return {port:9000,host:{root:fn=>fn({get:()=>({issue:data=>{
        assert.equal(data.person,actor.person);
        calls.push('sign-in');
        return {token:'synthetic-only'};
      }})})},close:async()=>calls.push('stop')};
    },SignIns:{},SIGN_IN_STORAGE:'test',Browser:{start:async()=>{
      calls.push('start');
      if(scenario==='start')throw Error('start');
      return {size:v=>assert.equal(v.width,390),colorScheme:c=>assert.equal(c,'dark'),
        open:url=>{
          if(url.endsWith('/_pi-roam/signed-in'))return;
          calls.push(new URL(url).pathname);
          if(scenario==='open')throw Error('open');
        },
        evaluate:line=>assert.ok(line.includes('synthetic-only')),
        close:async()=>{calls.push('close');if(scenario==='close')throw Error('close')}};
    }},
  });
  let ok=false;
  try{
    const as=scenario==='person'?actor:async()=>{
      calls.push('resolve');
      if(scenario==='denied')throw Error('denied');
      return actor;
    };
    const opened=await page({as,viewport:{width:390,height:844},colorScheme:'dark',plugins:[]},{});
    assert.equal(opened.as.person,actor.person);
    try{await opened.open('/w/billing/review')}finally{await opened.close({})}
    ok=true;
  }catch(error){assert.equal(error.message,scenario)}
  assert.equal(calls.at(-1),'stop');
  pages.push({scenario,ok,calls});
}

const data={revision,diagnostics,pages,state,generations,authentication,headers,facets,lifecycle,idle:one.idleMs,selections,
  classifier,typed,answers,single,multiple,messages,results,sections,held,transitions:once,reload:transitions,edits};
const file=new URL('../hashish/testing/testdata/pi-testing.json',import.meta.url);
const body=JSON.stringify(data,null,2)+'\n';
if(mode==='--write')writeFileSync(file,body);
else assert.equal(readFileSync(file,'utf8'),body);
console.log(pages.length,'page lifecycles,',notices.length,'reports,',facets.length,'facet kinds,',authentication.length,'sign-ins,',lifecycle.length,'server events,',
  selections.length,'worker selections,',answers.length,'scripts,',classifier.length,'classifications,',
  held.length,'hold lookups,',once.length+transitions.length,'worker events and',edits.length,'whole-worker loads');
