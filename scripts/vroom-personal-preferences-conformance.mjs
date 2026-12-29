// Run Pi's declarations, schema validators, facet, effective-value and
// transaction callbacks from pinned blobs. Supply only the host and table.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {registerHooks,stripTypeScriptTypes} from 'node:module';

const [repo,mode] = process.argv.slice(2);
assert.ok(repo && process.argv.length === 4 && ['--write','--check'].includes(mode));
const {revision} = JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.equal(revision,'24110871cb139a4a4cfb77fcec32cc6ceb147708');
const source = path => execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',revision+':'+path],
  {encoding:'utf8'});
const plugin = name => source('apps/roam/plugins/'+name+'.ts');
const hooks = registerHooks({
  resolve(specifier,{parentURL}) {
    const url = specifier === '@earendil-works/pi-schema' ? 'ref:/packages/schema/src/index.ts' :
      new URL(specifier,parentURL).href;
    assert.match(url,/^ref:\/(?:packages\/(?:schema|chord)\/src|apps\/roam\/src\/api\/v1\/shared)\/[\w/-]+\.ts$/);
    return {url,shortCircuit:true};
  },
  load(url) {
    return {format:'module',source:stripTypeScriptTypes(source(url.slice('ref:/'.length))),shortCircuit:true};
  },
});
const api = {};
try {
  Object.assign(api,await import('ref:/packages/chord/src/contracts/schema.ts'),
    await import('ref:/packages/chord/src/json.ts'),await import('ref:/apps/roam/src/api/v1/shared/check-value.ts'));
} finally { hooks.deregister(); }

function fragment(text,start,end) {
  const from = text.indexOf(start), to = end ? text.indexOf(end,from) : text.length;
  assert.ok(from >= 0 && from < to,start);
  return text.slice(from,to).replace(/^export /gm,'');
}
const declarations = plugin('preferences/test/preferences.test');
const snippet = [
  fragment(source('apps/roam/src/things/collect.ts'),'export function collectedByKey','/**'),
  source('apps/roam/src/api/v1/shared/ids.ts').match(/^export (const VIEW_ID_PATTERN = .+;)$/m)[1],
  fragment(plugin('preferences/contract'),'function readPreferenceValue','/** The signed-in'),
  fragment(plugin('preferences/store'),'function serveStore'),
  fragment(plugin('preferences/server'),'export default defineFacet').replace('default defineFacet','const install = defineFacet'),
  fragment(declarations,'const testPlugin =','const v1 ='),
  declarations.match(/const malformed = .+;/)[0],
  fragment(plugin('transcript/detail'),'const DetailLevel ='),
  fragment(plugin('chrome/preferences'),'const Theme ='),
  fragment(plugin('chrome/language-preference'),'const Language ='),
].join('\n');
const identity = x => x;
const namespace = prefix => ({preference:(name,description) => ({name:prefix+'.'+name,...description})});
const bindings = {
  ...api,plugin:namespace,transcriptPlugin:namespace('pi.transcript'),chromePlugin:namespace('pi.chrome'),
  Preferences:'registry',PreferenceStore:'store',MyPreferences:'mine',Values:'values',
  defineFacet:identity,allow:identity,deny:()=>null,constant:identity,invalid:()=>new RangeError(),
  messages:{message:identity},
};
function environment(code) {
  const pi = Function(...Object.keys(bindings),'"use strict";\n'+stripTypeScriptTypes(code)+
    '\nreturn {install,old,next,malformed,DetailLevel,Theme,Language,readPreferenceValue,effective,PreferenceKey,collectedByKey}')(
    ...Object.values(bindings));
  const services = {};
  pi.install({serve:(name,handler,settings)=>{services[name]={handler,settings}}});
  const registry = {value:new Map()};
  const rows = new Map();
  const rowId = ({person,key}) => JSON.stringify([person,key]);
  const store = services.store.handler({},{
    registry:()=>registry,table:identity,queries:()=>({one:1}),
    tx:async fn=>{
      const checks = [];
      let next;
      await fn({get:(_,key)=>rows.get(rowId(key)),check:check=>checks.push(check),put:(_,row)=>{next=row}});
      checks.forEach(check=>check());
      rows.set(rowId(next),next);
    },
  });
  const client = (kind,person,key) => {
    const principal = {kind,person};
    const admitted = services.mine.settings.admit({},principal);
    return admitted && services.mine.handler({key},principal,admitted,{
      get:()=>store,registry:()=>registry,liveQuery:(_,key)=>({rows:[rows.get(rowId(key))]}),
      derive:([declarations,row],project)=>project([declarations.value,row]),
    });
  };
  return {pi,services,registry,rows,client};
}
const {pi,services,registry,rows,client} = environment(snippet);
const cases = [];
for (const kind of ['person','worker','anonymous']) {
  cases.push({type:'access',kind,allowed:!!client(kind,'leo',pi.old.name)});
}
for (const key of ['pi','mcp.x','a','a.b-2','a'.repeat(256),'a'.repeat(257),'','A','1.a','a.2','a..b','a-','a--3','a\n','α']) {
  cases.push({type:'key',key,allowed:api.checkValue(pi.PreferenceKey,key) === undefined});
}
for (const [version,value] of [[2,3],[1,3],[3,3],[2,'large'],[2,4]]) {
  cases.push({type:'wire',version,value,result:pi.readPreferenceValue(pi.next,{version,value})});
}
for (const version of [1,2,3]) for (const value of ['large',null,2,4]) {
  cases.push({type:'effective',version,value,result:pi.effective(pi.next,{version,value}).value});
}

const all = [pi.DetailLevel,pi.Theme,pi.Language,pi.malformed];
function activate(schema) {
  registry.value = services.registry.handler.compose([{plugin:'test',value:[...all,...(schema?[pi[schema]]:[])]}],
    {report:()=>{}});
  assert.ok(!registry.value.has(pi.malformed.name));
}
async function run(schema,person,key,write) {
  activate(schema);
  const mine = client('person',person,key);
  let accepted = true;
  if (write) {
    try { await mine.set(write,{}); } catch (error) { assert.ok(error instanceof RangeError); accepted=false; }
  }
  const result = client('person',person,key).current;
  cases.push({type:'request',schema,person,key,write:write??null,accepted,result});
}
const size = (schema,version,value,person='leo') =>
  run(schema,person,pi.old.name,version === undefined ? undefined : {version,value});
await run('old','leo',pi.malformed.name);
await size('old');
await size('old',2,'large');
await size('old',1,3);
await size('old',1,'large');
await size('old',undefined,undefined,'pat');
await size('old');
await size('');
await size('',1,'small');
await size('next');
await size('next',1,'small');
await size('old');
await size('next',2,2);
await size('old');
await size('old',1,'small');
await size('next');
for (const [name,values] of [
  ['DetailLevel',[1,2,3,4,5,0,2.5,'2',false,null,{},[]]],
  ['Theme',['dark','light','system','auto','Dark',false,0,{},null]],
  ['Language',['en','pt-BR','zh-Hant-419','en-12345678','abcdefgh-12345678-12345678-12345678',
    'abcdefgh-12345678-12345678-12345678-x','a','en_US','123','en-','en-123456789','Русский','éa',2,null]],
]) {
  const {name:key,version} = pi[name];
  await run('','leo',key);
  for (const value of values) await run('','leo',key,{version,value});
  await run('','pat',key);
}
const file = new URL('../hashish/internal/roomplugins/testdata/pi-personal-preferences.json',import.meta.url);
const expected = '[\n'+cases.map(row=>'  '+JSON.stringify(row)).join(',\n')+'\n]\n';
if (mode === '--write') writeFileSync(file,expected);
else assert.equal(readFileSync(file,'utf8'),expected);
console.log(cases.length,'pinned preference cases,',cases.filter(c=>!c.accepted && c.write).length,'refused writes');

// Replay the pinned component's pick handler and its four test bodies.
// Hooks, pending actions and the DOM read are local, with the order of
// promise settlements controlled by the original test callbacks.
{
  const root='apps/roam/plugins/preferences/';
  const part=source(root+'choice.tsx');
  const suite=source(root+'test/choice.test.tsx');
  const core=fragment(part,'const action = useAction();','const offered =');
  const start=part.indexOf('onPick={(text) => {');
  const end=part.indexOf('}}',start);
  assert.ok(start>0 && end>start);
  const click=part.slice(start+'onPick={'.length,end+1);
  const create=Function('options','value','onPick','useAction','useState','useRef',
    '"use strict";\n'+stripTypeScriptTypes(core+'\nconst click=(text:string)=>('+click+')(text);')+'\nreturn click;');
  const traces=[],tests=[];
  const picks=new Map();
  let current;
  function opened(initial='a',values=['a','b','c']){
    const trace={initial,options:values,steps:[]};
    traces.push(trace);
    picks.clear();
    let pending=0,issued=0,refusal;
    const action={get pending(){return pending>0},async overlap(op){
      pending++;
      try{await op({});return {kind:'saved'}}
      catch(error){return {kind:'failed',error:error.message}}
      finally{pending--}
    }};
    const click=create(values.map(value=>({value})),initial,value=>{
      const pair=Promise.withResolvers();
      picks.set(value,{...pair,id:++issued});
      return pair.promise;
    },()=>action,()=>[undefined,text=>{refusal=text}],value=>({current:value}));
    const record=(op,text,id,message='')=>trace.steps.push({op,text,id,message,pending,refusal:refusal??''});
    current={said:()=>refusal??null,choose(text){
      const before=issued;
      click(text);
      record('pick',text,before===issued?0:issued);
    },async answer(value,message){
      const task=picks.get(value);
      assert.ok(task);
      if(message)task.reject(Error(message));else task.resolve();
      await new Promise(resolve=>setImmediate(resolve));
      record('settle',String(value),task.id,message);
    }};
    return current;
  }
  const env={assert,describe:(_,run)=>run(),it:(title,fn)=>tests.push({title,fn}),opened,picks,
    pick:(ui,value)=>ui.choose(String(value)),save:(ui,value)=>ui.answer(value,''),
    refuse:(ui,value,reason)=>ui.answer(value,reason),said:()=>current.said(),waitFor:fn=>fn()};
  Function(...Object.keys(env),'"use strict";\n'+stripTypeScriptTypes(fragment(suite,'describe("a preference')))(
    ...Object.values(env));
  assert.equal(tests.length,4);
  for(const test of tests){
    const count=traces.length;
    await test.fn();
    assert.equal(traces.length,count+1);
    traces.at(-1).title=test.title;
  }
  const levels=opened(2,[1,2,3,4]);
  for(const target of ['2','0','01','1','1','2'])levels.choose(target);
  await levels.answer(1,'Earlier refusal');
  await levels.answer(2,'');
  const language=opened(null,['','en','pt-BR']);
  language.choose('');
  await language.answer('','');
  language.choose('pt-BR');
  await language.answer('pt-BR','Unavailable');
  // Use the same server handler on two sign-ins for one person, a
  // separate reader, an old writer, and a later write.
  rows.clear();
  activate('');
  const key='pi.chrome.theme',shared=[];
  const observe=(kind,person)=>{
    const session=client(kind,person,key);
    return session?session.current:null;
  };
  for(const [kind,person,write] of [['person','leo'],['person','leo',{version:1,value:'wrong'}],
    ['worker','leo'],['person','leo',{version:1,value:'dark'}],['person','pat'],
    ['person','leo',{version:2,value:'light'}],['person','leo'],['person','pat',{version:1,value:'light'}]]){
    const mine=client(kind,person,key);
    let ok=!!mine;
    if(write)try{await mine.set(write,{})}catch(error){assert.ok(error instanceof RangeError);ok=false}
    shared.push({kind,person,write:write??null,ok,leo:observe('person','leo'),pat:observe('person','pat')});
  }
  const target=new URL('../hashish/internal/roomplugins/testdata/pi-preference-choice.json',import.meta.url);
  const data=JSON.stringify({revision,traces,shared},null,2)+'\n';
  if(mode==='--write')writeFileSync(target,data);else assert.equal(readFileSync(target,'utf8'),data);
  console.log('Preference choice',tests.length,'Pi test callbacks,',traces.length,'rows,',
    traces.flatMap(t=>t.steps).length,'steps and',shared.length,'sharing steps');
}

// Execute the actual four contract tests. Substitute only the test world:
// recompose registrations when a facet changes, keep table rows across
// restart and project a fresh value on every read of a live binding.
async function serviceTests(code) {
  const {pi,services,registry,rows,client}=environment(code);
  const tests=[],groups=[];
  let group,active;
  function register(declaration) {
    let entries=[];
    declaration({}, {contribute(name,items) {
      assert.equal(name,bindings.Preferences);
      entries=[{plugin:'test-preferences',value:items}];
    }});
    registry.value=services.registry.handler.compose(entries,{report:()=>{}});
    const version=registry.value.get(pi.old.name)?.value.version;
    active=version===1?'old':version===2?'next':'';
  }
  function connection({kind,person=''}) {
    return {async get(name,{key}) {
      assert.equal(name,bindings.MyPreferences);
      const held=()=>client(kind,person,key);
      const accepted=!!held();
      group.steps.push({type:'access',kind,allowed:accepted});
      if(!accepted)throw Object.assign(Error('forbidden'),{code:'forbidden'});
      function record(write=null,accepted=true) {
        const result=held().current;
        group.steps.push({type:'request',person,schema:active,key,write,accepted,result});
        return result;
      }
      return {current:{get value(){return record()}},async set(write) {
        try { await held().set(write,{}) }
        catch(error) {
          if(!(error instanceof RangeError))throw error;
          record(write,false);
          throw Object.assign(error,{code:'invalid'});
        }
        record(write);
      }};
    }};
  }
  function world(_,facets,options={}) {
    assert.equal(facets[0].facet,pi.install);
    register(facets[1].facet);
    if(options.at) {
      assert.equal(options.at,'test-db');
      group.steps.push({type:'restart'});
    } else rows.clear();
    return {path:'test-db',errors:[],stop:()=>{},close:()=>{},
      reload(name,_,decl){assert.equal(name,'test-preferences');register(decl)},
      host:{...connection({kind:'anonymous'}),root:(run,_,{principal})=>run(connection(principal))}};
  }
  const env={...bindings,assert,describe:(_,run)=>run(),it:(title,fn)=>tests.push({title,fn}),
    ids:{person:identity,session:identity},world,preferences:pi.install,context:{},
    isChordError:error=>['invalid','forbidden'].includes(error.code),
    until(current,ready) {
      const readyValue=current.value;
      assert.ok(ready(readyValue));
      return readyValue;
    },
    readPreferenceValue(declaration,{version,value}) {
      const result=pi.readPreferenceValue(declaration,{version,value});
      group.steps.push({type:'wire',version,value,result});
      return result;
    }};
  Function(...Object.keys(env),'"use strict";\n'+stripTypeScriptTypes(fragment(declarations,'const LEO =')))(
    ...Object.values(env));
  assert.equal(tests.length,4);
  for(const {title,fn} of tests) {
    group={title,steps:[]};
    await fn();
    groups.push(group);
  }
  return groups;
}

const groups=await serviceTests(snippet);
const mutations=plugin('preferences/test/mutations');
const changes=Function('mutate','preferences','"use strict";return '+fragment(mutations,'mutate(['))(
  identity,['plugins/preferences/test/preferences.test.ts']
);
assert.equal(changes.length,4);
for(const change of changes) {
  assert.equal(snippet.split(change.find).length,2);
  await assert.rejects(serviceTests(snippet.replace(change.find,change.replace)),error=>
    error.code==='ERR_ASSERTION' && String(error).includes(change.fails),change.rule);
}

const originalWeb=source('apps/roam/plugins/preferences/web.tsx');
const pageCode=fragment(originalWeb,'export default defineFacet').replace('default defineFacet','const install = defineFacet');
const pageBindings={defineFacet:identity,collectedByKey:pi.collectedByKey,Translations:'translations',Components:'components',
  PreferenceChoice:'pi.preferences.choice',PreferenceChoicePart:'choice',componentOf:(name,part)=>({name,part}),
  messages:{translations:{}},PreferenceViews:'preference_views',PreferenceSections:'preference_sections',ProfileRows:'profile_rows'};
const pageInit=Function(...Object.keys(pageBindings),'"use strict";\n'+stripTypeScriptTypes(pageCode)+'\nreturn install')(
  ...Object.values(pageBindings));
const tables=new Map();
pageInit({serve:(name,handler)=>tables.set(name,handler)},{contribute(name,items){
  if(name==='components')assert.deepEqual(items,[{name:'pi.preferences.choice',part:'choice'}]);
}});
const registries=[];
for(const [kind,handler] of tables) {
  const keyOf={preference_views:entry=>entry.preference.name,preference_sections:entry=>entry.name,
    profile_rows:entry=>entry.part}[kind];
  const row=(plugin,...keys)=>({plugin,object_type:'',items:keys.map((key,i)=>({key,reference:plugin+'.'+i}))});
  const rows=[row('zeta','pi.theme','pi.language'),row('alpha','pi.theme','pi.theme','pi.quality'),
    row('beta','pi.language','pi.quality','pi.review')];
  const steps=[],active=[];
  function check() {
    const conflicts=[];
    const table=active.map(({plugin,items})=>({plugin,value:items.map(({key,reference})=>({
      owner:plugin,reference,preference:{name:key},name:key,part:key,
    }))})).sort((a,b)=>a.plugin<b.plugin?-1:1);
    const entries=handler.compose(table,{report({message,plugins}){
      conflicts.push({key:JSON.parse(message.split(' is contributed')[0]),plugins});
    }}).map(entry=>[entry.owner,'',keyOf(entry),entry.reference].join('|'));
    steps.push({entries,conflicts,busy:0,connection:''});
  }
  check();
  for(const row of rows){active.push(row);check()}
  while(active.length){active.pop();check()}
  registries.push({kind,rows,steps});
}
assert.equal(registries.length,3);
// Run the original hook across renders. Keep the ref between renders,
// re-evaluate memoized expressions and provide a new setter for each hold.
const contract=plugin('preferences/contract.web');
const ref={current:undefined};
let hold,submitted;
const web={MyPreferences:bindings.MyPreferences,readPreferenceValue:pi.readPreferenceValue,
  useMemo:fn=>fn(),useCallback:identity,useLayoutEffect:fn=>fn(),useRef:()=>ref,
  useHeld:(name,params,fields)=>{
    assert.equal(name,bindings.MyPreferences);
    assert.deepEqual(fields,['current']);
    assert.equal(params.key,hold.key);
    return hold;
  },invalid:bindings.invalid,messages:bindings.messages};
const usePreference=Function(...Object.keys(web),'"use strict";\n'+
  stripTypeScriptTypes(fragment(contract,'export function usePreference'))+'\nreturn usePreference;')(...Object.values(web));
const renders=[];
for(const [decl,version,value,next] of [
  [pi.Theme,0,null,'dark'],[pi.Theme,1,'dark','light'],[pi.Theme,0,null,'light'],
  [pi.Language,0,null,'fr'],[pi.Theme,0,null,'light'],[pi.Language,1,'fr','en'],
  [pi.Theme,0,null,'system'],[pi.Language,0,null,'en'],[pi.Language,1,null,'es'],
  [pi.Language,0,null,'pt-BR'],[pi.DetailLevel,1,4,2],[pi.DetailLevel,0,null,3],
  [pi.DetailLevel,2,4,1],[pi.DetailLevel,1,'wrong',4],[pi.Theme,1,'blue','dark'],
  [pi.Theme,1,'light','system'],[pi.Theme,0,null,'dark']
]){
  const key=decl.name;
  const current=version?{version,value}:null;
  hold=current?{kind:'ready',key,held:{data:{current},plain:{set:request=>{submitted=request}}}}
    :{kind:'waiting',key};
  submitted=null;
  const [shown,save]=usePreference(decl);
  if(current)await save(next,{});
  else await assert.rejects(save(next,{}),RangeError);
  renders.push({key,current,shown,next,submitted});
}
// Both the full chrome and testServer's fallback provide a page hold.
// Exercise the original callbacks against the same preference table.
const server=source('apps/roam/src/api/v1/testing/test-server.ts');
const fallback=fragment(server,'const NO_LANGUAGE_PICK =','/**');
const chrome=fragment(plugin('chrome/server'),'export default defineFacet').replace('default defineFacet','const shipped = defineFacet');
const input={...bindings,Theme:pi.Theme,Language:pi.Language,readPreferenceValue:pi.readPreferenceValue,
  PageHeadScripts:'head',THEME_HEAD_SCRIPT:'test',LocaleChoice:'language',forbidden:()=>new RangeError()};
const providers=Function(...Object.keys(input),'"use strict";\n'+stripTypeScriptTypes(fallback+'\n'+chrome)+
  '\nreturn [NO_LANGUAGE_PICK,shipped]')(...Object.values(input));
function page(provider,kind,person){
  let handler;
  providers[Number(provider)]({serve(name,fn){assert.equal(name,'language');handler=fn;}},{contribute:()=>{}});
  return handler({}, {kind,person},{get:(name,params)=>{
    assert.equal(name,bindings.MyPreferences);
    return client(kind,person,params.key);
  },derive:(values,compute)=>compute(values)});
}
const languageSteps=[];
rows.clear();
activate('');
for(const [enabled,kind,person,op,value] of [
  [false,'person','leo','read',null],[false,'person','leo','choose','fr'],
  [true,'worker','leo','read',null],[true,'worker','leo','choose','en'],
  [true,'person','leo','read',null],[true,'person','leo','choose','pt-BR'],
  [true,'person','pat','choose','ja'],[true,'person','leo','choose','en_US'],
  [true,'person','leo','preference','fr'],[true,'person','leo','choose',null],
  [true,'person','leo','choose','zh-Hant-419'],[true,'person','pat','read',null]
]){
  let accepted=true;
  try{
    if(op==='choose')await page(enabled,kind,person).choose(value,{});
    if(op==='preference')await client(kind,person,pi.Language.name).set({version:1,value},{});
  }catch(error){assert.ok(error instanceof RangeError);accepted=false}
  const pick=(kind,person)=>page(enabled,kind,person).pick;
  languageSteps.push({enabled,kind,person,op,value,accepted,pick:pick(kind,person),
    leo:pick('person','leo'),pat:pick('person','pat')});
}
console.log(languageSteps.length,'page language observations,',languageSteps.filter(s=>!s.accepted).length,'refusals');
const contractData={revision,groups,registries,renders,languageSteps,controls:changes.map(c=>c.rule)};
const outfile=new URL('../hashish/internal/roomplugins/testdata/pi-preference-contracts.json',import.meta.url);
const contractText=JSON.stringify(contractData,null,2)+'\n';
if(mode==='--write')writeFileSync(outfile,contractText);else assert.equal(readFileSync(outfile,'utf8'),contractText);
console.log(groups.length,'preference contract tests,',groups.flatMap(g=>g.steps).length,'operations,',
  changes.length,'detected mutations,',registries.flatMap(r=>r.steps).length,'registry snapshots,',renders.length,'renders');
