// Directly compare the pinned Pi readers, switch reports and native
// byte comparisons. Read immutable Git objects without loading a plugin.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {createHash} from 'node:crypto';
import {mkdtempSync,readFileSync,rmSync,unlinkSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';
import {tmpdir} from 'node:os';
import {join} from 'node:path';

const [repo,mode]=process.argv.slice(2);
assert.ok(repo && process.argv.length===4 && ['--check','--write'].includes(mode));
const file=p=>new URL('../'+p,import.meta.url);
const {revision}=JSON.parse(readFileSync(file('docs/vroom/upstream.json')));
const catalog=JSON.parse(readFileSync(file('hashish/internal/roomplugins/catalog.json')));
assert.equal(catalog.revision,revision);
assert.equal(catalog.plugins.length,44);
const src=name=>execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',
  revision+':apps/roam/src/'+name+'.ts'],{encoding:'utf8'});
function part(name,start,end) {
  const s=src(name), i=s.indexOf(start), j=end?s.indexOf(end,i+1):s.length;
  assert.ok(i>=0 && j>i,name);
  return s.slice(i,j);
}
function functions(name,...names) {
  const s=src(name);
  return names.map(fn=>{
    const i=s.search(new RegExp('^(?:export )?function '+fn+'(?:<[^>]+>)?\\(','m'));
    const j=s.indexOf('\n}',i);
    assert.ok(i>=0 && j>i,fn);
    return s.slice(i,j+2);
  }).join('\n');
}
// Only statuses, canonical pointers and effective switches are compared.
// The report's display renderer is immaterial. File paths use stable roles.
const source=[
  'const plugin=name=>({name}), bool=()=>{}, shownValue=value=>value;',
  'const PLUGIN_STATE_REPORTER="pi.plugin-state";',
  functions('api/v1/shared/plugin','kebab','kebabPart','pluginNameMax','pluginNameProblem'),
  functions('api/v1/shared/config-layer','configSourceText'),
  functions('api/v1/shared/plugin-state','switchedOff'),
  functions('config/display','segmentsOf'),
  part('config/config-origin','/**'),
  part('config/pi-config','const PI_KEYS =','/** The server'),
  functions('config/pi-config','escaped'),
  part('required-plugins','/**'),
  part('plugin-switches','/**'),
  functions('plugin-policy','names','checkDenies'),
  part('plugin-state-report','/**'),
  'export {names,checkDenies,piKeys};',
  'import {createHash} from "node:crypto"; import {readFile} from "node:fs/promises";',
  'import {extname,sep} from "node:path";',
  part('base-code-changes','/**'),
].join('\n');
const js=stripTypeScriptTypes(source,{mode:'strip'});
const pi=await import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));
const snapshot={discovery:{problems:[]},verdicts:catalog.plugins.map(({name,requires,facets,default_on})=>({
  claim:name,verdict:{kind:'chosen'},manifest:{name,requires,default:default_on?'on':'off'},
  candidate:{plugin:{name,facets:Object.fromEntries(facets.map(f=>[f,true]))}},
}))};
const roots={sourceOf:()=>({kind:'shipped'}),expectedAdmin:()=>[]};
const listed=pi.chosenPlugins(snapshot.verdicts);
function inspect(device,user,app) {
  const origin={kind:'file',path:'device'}, problems=[];
  const required=pi.names('required',device.required??[],origin,problems);
  const deny=pi.names('deny',device.deny??[],origin,problems);
  pi.checkDenies(device.deny??[],required.names,origin,problems);
  if(problems.length) return {valid:false};
  const policy={required,deny};
  const verdict=pi.requiredVerdict(pi.requiredPlugins(policy,roots),snapshot,policy,{kind:'all'});
  if(verdict.kind==='refused')return {valid:false};
  const {value,dropped}=pi.piKeys(user);
  const state={generation:1,layers:{pi:{kind:'read',value,
    sources:[{source:{kind:'file',path:'switches'},value}]}}};
  const selected=pi.selectionOf(listed,{required:verdict.required,
    denied:new Map([...deny.names].map(k=>[k,origin])),
    file:pi.fileSwitchesOf(state),switches:new Map(Object.entries(app))});
  const entries=pi.pluginStateReport(state,selected).entries;
  const rejected=dropped.map(({at,text})=>text==='only device policy may restrict'?at:
    at.startsWith('/plugins/')?'/plugins':'/');
  rejected.push(...entries.filter(e=>e.status==='not-applied').map(e=>e.at));
  const waiting=entries.filter(e=>e.status==='waiting').map(e=>e.at);
  const states=Array.from(selected,([name,s])=>{
    const source=s.kind==='required'?s.why.kind:s.kind==='free'?s.from:s.by.kind==='base'?'always':s.by.kind;
    if(source==='file')assert.equal(s.by.origin.path,'switches');
    if(source==='denied')assert.equal(s.by.origin.path,'device');
    return {name,on:pi.selected(s),source};
  });
  return {valid:true,states,rejected,waiting};
}

const search='pi.search', context='pi.context', reviews='pi.markdown-documents';
const defaults=inspect({}, {}, {}).states;
const app={[search]:false,[context]:false,[reviews]:false};
const cases=[];
function add(device,user={},stored={}) {
  const result=inspect(device,user,stored);
  const changed=(result.states??[]).filter((r,i)=>r.on!==defaults[i].on || r.source!==defaults[i].source);
  cases.push({device:JSON.stringify({plugins:device}),user:JSON.stringify(user),app:stored,
    valid:result.valid,changed,rejected:result.rejected??[],waiting:result.waiting??[]});
}
for (const device of [{},{deny:[search]},{required:[search]},{required:[context]},{deny:[reviews]}]) {
  for (const user of [{},{plugins:{on:[search,reviews],off:[context]}},
    {plugins:{on:[context],off:[search,context,reviews]}},
    {privateKey:'private',plugins:{deny:[search],required:[context],unknown:true,on:['bad name','acme.waiting']}}]) {
    add(device,user);
    add(device,user,app);
  }
}
add({required:[search,search],deny:[reviews]},{plugins:{on:[search],off:[reviews]}});
add({deny:['pi.ssh']},{plugins:{on:['pi.ssh'],off:['pi.backup','pi.sign-in']}});
for(const device of [{deny:['pi.backup']},{deny:['pi.sign-in']},{required:[search],deny:[search]},
  {required:[context],deny:[search]},{required:['bad name']},{deny:['bad name']},{required:['acme.absent']}]) add(device);
function emit(path,sets) {
  const text='{\n  "revision": "'+revision+'",\n'+Object.entries(sets).map(([k,rows])=>
    '  "'+k+'": [\n'+rows.map(r=>'    '+JSON.stringify(r)).join(',\n')+'\n  ]').join(',\n')+'\n}\n';
  if (mode==='--write')writeFileSync(file(path),text);
  else assert.equal(readFileSync(file(path),'utf8'),text,path);
}
emit('hashish/internal/roomplugins/testdata/pi-settings.json',{defaults,cases});

const temp=mkdtempSync(join(tmpdir(),'vroom-base-'));
const images=[];
try {
  const path=join(temp,'hashish.bin');
  const hash=bytes=>createHash('sha256').update(bytes).digest('hex');
  for(const record of ['first image','second image']) {
    writeFileSync(path,record);
    const tracker=new pi.BaseCodeChanges();
    await tracker.record(new Map([[path,hash(record)]]),()=>{});
    for(const value of [record,'other image','',record]) {
      if(value) writeFileSync(path,value); else unlinkSync(path);
      images.push({record,value,changed:(await tracker.changed([path])).length!==0});
    }
  }
} finally {rmSync(temp,{recursive:true,force:true});}
emit('hashish/internal/storage/testdata/pi-base-changes.json',{images});
console.log('Pi settings',cases.length,'configurations,',cases.filter(c=>c.valid).length*44,
  'selections,',images.length,'native base comparisons',mode);
