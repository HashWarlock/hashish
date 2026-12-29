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
  collectedByKey:(entries,key)=>new Map(entries.flatMap(e=>e.value.map(value=>[key(value),{value}]))),
};
const pi = Function(...Object.keys(bindings),'"use strict";\n'+stripTypeScriptTypes(snippet)+
  '\nreturn {install,old,next,malformed,DetailLevel,Theme,Language,readPreferenceValue,effective,PreferenceKey}')(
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
