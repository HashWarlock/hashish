// Rebuild the bundled Roam inventory and selection oracles with Node 24.
// Read trusted, pinned Git objects. No plugin entry point or install runs.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';

const [repo,mode] = process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length!==4)
  throw Error('Usage: node scripts/vroom-plugin-conformance.mjs <pi-repository> --check|--write');
const {revision,projects} = JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[0-9a-f]{40}$/);
const root = revision+':apps/roam';
const git = (...args)=>execFileSync('git',['--no-replace-objects','-C',repo,...args],{encoding:'utf8'});
const blob = path=>git('cat-file','blob',root+'/'+path);
const files = git('ls-tree','-rz','--name-only',root+'/plugins').split('\0').filter(Boolean);
const dirs = files.filter(f=>/^[^/]+\/plugin\.json$/.test(f)).map(f=>f.split('/')[0]).sort();
assert.deepEqual(dirs,projects['apps/roam'].bundledPlugins);
assert.equal(dirs.length,44);

// Run the pin's complete verdict and switch modules without importing
// their application hosts. Provide just the named, pure dependencies each
// decision uses. A base declaration only reads plugin(name).name.
function moduleBody(file) {
  const src=blob('src/'+file+'.ts');
  const start=src.indexOf('\n/**');
  assert.ok(start>0 && !src.slice(start).includes('\nimport '));
  return src.slice(start);
}
function functions(file,names) {
  const src=blob('src/'+file+'.ts');
  return names.map(name=>{
    const start=src.search(new RegExp('^(?:export )?function '+name+'\\(', 'm'));
    const end=src.indexOf('\n}',start);
    assert.ok(start>=0 && end>start,'Missing Pi function '+name);
    return src.slice(start,end+2);
  }).join('\n');
}
const source=[
  functions('api/v1/shared/plugin',['kebab','kebabPart','pluginNameMax','pluginNameProblem']),
  functions('api/v1/shared/plugin-state',['switchedOff']),
  functions('api/v1/shared/config-layer',['configSourceText']),
  functions('plugin-manifest',['quoted','requiresOf','defaultOf']),
  'const MANIFEST_BOUNDS={name:pluginNameMax()};',
  'const plugin=name=>({name});',
  'export {requiresOf,defaultOf};',
  moduleBody('required-plugins'),
  moduleBody('plugin-switches'),
].join('\n');
const js=stripTypeScriptTypes(source,{mode:'strip'});
const pi=await import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));
const base=Array.from(pi.BASE_REQUIRED,([name,{facets}])=>({name,facets}));
const plugins=dirs.map(dir=>{
  const m=JSON.parse(blob('plugins/'+dir+'/plugin.json'));
  assert.equal(m.name,'pi.'+dir);
  assert.equal(pi.pluginNameProblem(m.name),undefined);
  const requires=pi.requiresOf(m.requires), fallback=pi.defaultOf(m.default);
  assert.equal(requires.kind,'value');
  assert.equal(fallback.kind,'value');
  const paths=files.filter(f=>f.startsWith(dir+'/')).map(f=>f.slice(dir.length+1));
  const facets=['server','worker','web'].filter(kind=>paths.includes(kind+'.ts') || paths.includes(kind+'.tsx'));
  const tests=paths.filter(f=>/\.(test|spec)\.tsx?$/.test(f)).length;
  return {name:m.name,requires:requires.value,facets,default_on:fallback.value==='on',tests};
});

// Model the already chosen, shipped folders only. Folder discovery, source
// trust, hot reload and facet execution are outside this comparison.
const snapshot={
  discovery:{problems:[]},
  verdicts:plugins.map(({name,requires,facets,default_on})=>({
    claim:name,verdict:{kind:'chosen'},
    manifest:{name,requires,default:default_on?'on':'off'},
    candidate:{plugin:{name,facets:Object.fromEntries(facets.map(f=>[f,true]))}},
  })),
};
const listed=pi.chosenPlugins(snapshot.verdicts);
const rootSet={sourceOf:()=>({kind:'shipped'}),expectedAdmin:()=>[]};
const origin={kind:'file',path:'policy.json'};
const names=keys=>({names:new Set(keys),origin});
const origins=(keys=[])=>new Map(keys.map(name=>[name,origin]));

function preview(plan) {
  const policy={required:names(plan.required),deny:names(plan.deny)};
  const required=pi.requiredPlugins(policy,rootSet);
  const verdict=pi.requiredVerdict(required,snapshot,policy,{kind:'all'});
  if(verdict.kind==='refused'){
    // Negative discovery cases each use one known failing name. Pi reports
    // diagnostics as prose. Verify both name and cause before normalizing.
    assert.equal(verdict.error.problems.length,1);
    const line=verdict.error.problems[0];
    const denied=line.endsWith(', which policy.json denies');
    if(!denied) assert.ok(line.endsWith(", which isn't installed"));
    const targets=denied?plan.deny:plan.required;
    assert.equal(targets.length,1);
    assert.ok(line.includes(targets[0]));
    const problem={kind:'discovery',plugin:targets[0],through:[],reason:denied?'denied':'missing'};
    return {states:[],also:[],problems:[problem]};
  }
  const inputs={
    required:verdict.required,
    denied:origins(plan.deny),
    file:{on:origins(plan.file_on),off:origins(plan.file_off)},
    switches:new Map(Object.entries(plan.switches??{})),
  };
  const states=Array.from(pi.selectionOf(listed,inputs),([name,s])=>{
    const source=s.kind==='required'?s.why.kind:s.kind==='free'?s.from:s.by.kind==='base'?'always':s.by.kind;
    return {name,on:pi.selected(s),source,parent:s.why?.parent??'',seed:s.why?.seed??''};
  });
  const request={plugins:plan.plugins??[],on:plan.on??false,others:plan.leave?'leave':'ask'};
  const proposals=request.plugins.length?pi.proposalFor(request,listed,inputs):[];
  const also=[],problems=[];
  for(const p of proposals){
    if(p.kind==='also') also.push(...p.on,...p.off);
    else problems.push({kind:p.kind,plugin:p.plugin??p.name,through:p.through??[],reason:p.reason?.kind??''});
  }
  return {states,also,problems};
}

const plans=[
  {},
  ...plugins.flatMap(({name})=>[false,true].map(on=>({plugins:[name],on}))),
  {required:['pi.coding'],plugins:['pi.providers']},
  {required:['pi.sessions','pi.coding'],plugins:['pi.coding','pi.secrets']},
  {required:['pi.auth'],switches:{'pi.secrets':false},file_off:['pi.auth']},
  {deny:['pi.search'],plugins:['pi.context'],on:true},
  {deny:['pi.backup'],plugins:['pi.backup'],on:true},
  {file_on:['pi.context'],plugins:['pi.search']},
  {file_off:['pi.search'],plugins:['pi.context'],on:true},
  {file_on:['pi.search'],file_off:['pi.search'],switches:{'pi.search':false},plugins:['pi.context'],on:true},
  {file_on:['pi.sessions'],switches:{'pi.providers':false},plugins:['pi.secrets']},
  {file_off:['pi.backup','pi.chrome','pi.home'],switches:{'pi.home':true},plugins:['pi.home'],on:true},
  {deny:['pi.auth'],file_on:['pi.auth'],switches:{'pi.auth':true},plugins:['pi.coding'],on:true},
  {switches:{'pi.secrets':false,'pi.transcript':false,'pi.auth':false},plugins:['pi.coding'],on:true},
  {switches:{'pi.sessions':false},plugins:['pi.files']},
  {switches:{'pi.sessions':false},plugins:['pi.files'],leave:true},
  {plugins:['pi.unknown','pi.auth','pi.unknown','pi.sign-in','pi.backup']},
  {plugins:['pi.auth','pi.auth','pi.providers','pi.mcp']},
  {required:['pi.coding'],deny:['pi.files']},
  {deny:['pi.sign-in']},
  {required:['pi.unknown']},
];
const default_states=preview({}).states;
assert.equal(default_states.length,plugins.length);
// Each case stores only changed states. Restore unchanged rows from
// default_states unless discovery was refused (there is then no selection).
const cases=plans.map(plan=>{
  const result=preview(plan);
  result.states=result.states.filter((state,i)=>JSON.stringify(state)!==JSON.stringify(default_states[i]));
  return {plan,result};
});

// One row per entry keeps the full catalog and each proposal diff readable.
function emit(path,tables) {
  const url=new URL('../hashish/internal/roomplugins/'+path,import.meta.url);
  const fields=Object.entries(tables).map(([key,rows])=>'  "'+key+'": [\n'+
    rows.map(row=>'    '+JSON.stringify(row)).join(',\n')+'\n  ]');
  const output='{\n  "revision": "'+revision+'",\n'+fields.join(',\n')+'\n}\n';
  if(mode==='--write') writeFileSync(url,output);
  else assert.equal(readFileSync(url,'utf8'),output,'Pi plugin fixture changed: '+path);
}
emit('catalog.json',{base,plugins});
emit('testdata/pi-plugins.json',{default_states,cases});
console.log('Roam:',plugins.length,'bundled plugins,',base.length,'base requirements,',
  plugins.reduce((n,p)=>n+p.tests,0),'test files,',cases.length,'selection cases',mode);
