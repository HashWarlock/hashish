// Run the three pinned contract suites with isolated adapters. No real
// machines, models or key stores are contacted by the reference run.
import {createHash} from 'node:crypto';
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

const roam=path=>source('apps/roam/'+path+'.ts');
function declaration(path,name,bindings={}) {
  const text=block(roam('plugins/'+path),'export const '+name,';');
  return load(text+';',name,bindings);
}
const pathParts=load(roam('src/api/v1/shared/full-paths'),'pathParts',{});
const SECRET_KEY_BYTES=declaration('secrets/vault-backends','SECRET_KEY_BYTES');
const THINKING_LEVELS=declaration('harness/contract','THINKING_LEVELS');
const DEFAULT_PROMPT_CACHE=declaration('providers/contract','DEFAULT_PROMPT_CACHE');
const ModelRows=declaration('providers/model-rows','ModelRows',{
  ModelInfo:{},ordered:(_,spec)=>{
    assert.deepEqual(spec.order,['name','model']);
    return {compare(a,b){
      for(const key of spec.order)if(a[key]!==b[key])return a[key]<b[key]?-1:1;
      return 0;
    }};
  },
});
class PluginError extends Error {
  constructor(code){super(code);this.code=code;}
}
function machine(fault){
  const windows=['windows','share','drive-relative','bad-share'].includes(fault);
  const home=({windows:'C:/test',share:'\\\\server\\test','drive-relative':'C:local',
    'bad-share':'\\\\server\\',relative:'home'})[fault]??'/test';
  const hidden=[fault==='hidden'?'C:\\private':home];
  let count=0;
  const connect=async()=>{
    if(++count===2 && fault==='reconnect')throw Error('unavailable');
    const env={
      fileInfo:async path=>({ok:path===home,value:{kind:fault==='folder'?'file':'directory'}}),
      exec:async (args,{cwd,onOutput})=>{
        assert.deepEqual(args,windows?['cmd','/c','echo pi']:['sh','-c','echo pi; exit 3']);
        assert.equal(cwd,home);
        onOutput('p');onOutput(fault==='output'?'x':'i\r\n');
        return {ok:true,value:{exitCode:fault==='exit'?1:windows?0:3}};
      },
      createTempDir:async prefix=>({ok:true,value:prefix+'test'}),
      joinPath:async parts=>({ok:true,value:parts.join('/')}),
      writeFile:async (path,text)=>({ok:path.endsWith('/note.txt')&&text==='π on a machine\n'}),
      readTextFile:async()=>({ok:true,value:fault==='read'?'':'π on a machine\n'}),
      remove:async (_,opts)=>({ok:fault!=='remove'&&opts.force&&opts.recursive}),
    };
    return {host:{platform:windows?'windows':'posix',home,hidden,env},close(){}};
  };
  return {connector:{connect},machine:'test'};
}

const digest=key=>createHash('sha256').update(key).digest('hex');
function vault(fault){
  const keys=new Map();
  const backend={
    async provisionKey(id){
      if(!keys.has(id)||fault==='replace'){
        const byte=keys.has(id)?3:id==='one'||fault==='shared'?1:2;
        keys.set(id,Buffer.alloc(fault==='size'?31:SECRET_KEY_BYTES,byte));
      }
      const fingerprint=digest(keys.get(id));
      return fault==='uppercase'?fingerprint.toUpperCase():fingerprint;
    },
    async loadKey(id,fp){
      const key=keys.get(id);
      if(key && (digest(key)===fp||fault==='ignore-fingerprint')){
        if(fault==='corrupt')return Buffer.alloc(32,7);
        return fault==='alias'?key:Buffer.from(key);
      }
      if(fault==='provision-on-load'&&!key)return Buffer.alloc(32);
      if(fault==='untyped')throw Error('pi.secrets.key-missing');
      throw new PluginError('pi.secrets.key-missing');
    },
  };
  return {backend,vaults:['one','two']};
}

function provider(fault){
  const bound=fault!=='unbound';
  const request=bound?{model:'a',revision:'v1'}:undefined;
  const live=!['static','static-accept'].includes(fault);
  let cache={...DEFAULT_PROMPT_CACHE},time=live?'pending':'none',status='signedIn';
  const rows=[
    {model:'a',name:'Alpha',thinkingLevels:['off','low','max']},
    {model:'b',name:'Alpha',thinkingLevels:[]},
    {model:'c',name:'🙂',thinkingLevels:['high']},
    {model:'d',name:'\ue000',thinkingLevels:[]},
  ];
  if(fault==='duplicate')rows[1].model='a';
  if(fault==='order')rows.reverse();
  if(fault==='tie')[rows[0],rows[1]]=[rows[1],rows[0]];
  if(fault==='unicode')[rows[2],rows[3]]=[rows[3],rows[2]];
  if(fault==='thinking')rows[0].thinkingLevels=['low','off'];
  if(fault==='repeated')rows[0].thinkingLevels=['off','off'];
  if(fault==='unknown')rows[0].thinkingLevels=['fast'];
  async function authorize(req){
    if(bound&&!req.model&&fault!=='missing')throw new PluginError('pi.providers.needs-model');
    if(bound&&req.model&&req.revision!==request.revision&&fault!=='stale')throw new PluginError('pi.providers.stale');
    return fault==='env'?{auth:{},env:{}}:{auth:fault==='empty'?{}:{headers:{}}};
  }
  const hold=role=>{
    if(role==='outsider'&&fault!=='outsider')throw Error('unavailable');
    const owner=role==='maker',reader=role==='reader',agent=role==='agent';
    const ref={
      info:{get value(){return {providerType:'test',providerName:'Test',status,catalog:{kind:'listed'}};}},
      models:{watch:async()=>({value:{rows,moreAfter:fault==='pages'},stop:async()=>{}})},
      modelsRefreshedAt:{get value(){return {kind:agent&&fault==='visibility'?'none':time};}},
      promptCache:{get value(){return (reader&&fault==='stale-cache')?DEFAULT_PROMPT_CACHE:cache;}},
    };
    if(agent||reader&&fault==='reader-auth')ref.authorize=authorize;
    if(owner||reader&&fault==='reader-sign')ref.signInAgain=async()=>{
      if(fault==='fake-sign')return;
      if(fault==='signed-out')status='signedOut';
      throw Error('unknown attempt');
    };
    if(owner||agent&&fault==='agent-refresh')ref.refreshModels=async()=>{
      if(!live&&fault!=='static-accept')throw Error('no catalog');
      if(fault!=='pending')time='refreshed';
    };
    if(owner||reader&&fault==='reader-cache')ref.setPromptCache=async patch=>
      cache={...(fault==='reset'?DEFAULT_PROMPT_CACHE:cache),...patch};
    return ref;
  };
  return {
    host:{root:async(fn,_,{principal})=>fn({get:async()=>hold(principal)})},Kind:{contract:{}},
    maker:'maker',reader:'reader',agent:'agent',outsider:'outsider',workspace:'test',provider:'test',request,
  };
}

const suites=[];
async function compare(name,entry,labels,setup,valid,invalid) {
  const tests=[];
  const code=block(roam('src/api/v1/testing/'+name+'-kit'),'export function '+entry+'(');
  const define=load(code,entry,{
    assert,context:{},describe:(_,fn)=>fn(),it:(title,fn)=>tests.push({title,fn}),
    pathParts,createHash,PluginError,SECRET_KEY_BYTES,THINKING_LEVELS,DEFAULT_PROMPT_CACHE,ModelRows,
    within:()=>{},until:async (source,predicate)=>{assert.ok(predicate(source.value));return source.value;},
  });
  let active='',starts=0;
  define(name,async()=>{starts++;return setup(active);});
  assert.equal(tests.length,labels.length);
  const rows=[];
  for(const fault of [...valid,...invalid]){
    const failed=[],skipped=[],passed=[];
    active=fault;
    starts=0;
    for(const [index,test] of tests.entries()){
      let skip=false;
      const after=[];
      try{
        await test.fn({after:fn=>after.push(fn),skip:()=>{skip=true;}});
        (skip?skipped:passed).push(labels[index]);
      }catch(error){
        const unavailable=fault==='reconnect'&&error.message==='unavailable';
        const lost=['alias','uppercase'].includes(fault)&&error instanceof PluginError&&error.code==='pi.secrets.key-missing';
        if(!(error instanceof assert.AssertionError)&&!unavailable&&!lost)throw error;
        failed.push(labels[index]);
      }finally{for(const close of after.reverse())await close();}
    }
    assert.equal(starts,labels.length);
    assert.equal(failed.length===0,valid.includes(fault),name+' '+fault);
    rows.push({fault,passed,failed,skipped});
  }
  suites.push({name,labels,rows});
}
await compare('machine','machineConnectorCases',['home','command','file','hidden','reconnect'],machine,
  ['posix','windows','share'],['drive-relative','bad-share','relative','folder','hidden','reconnect','output','exit','read','remove']);
await compare('vault','vaultBackendCases',['fingerprint','provision','reload','unprovisioned','mismatch','isolation'],vault,
  ['normal'],['replace','shared','size','uppercase','alias','corrupt','ignore-fingerprint','provision-on-load','untyped']);
await compare('model-provider','modelProviderCases',
  ['catalog','auth','sign-in','visibility','management','refresh','defaults','cache','revision'],provider,
  ['normal','unbound','env','static'],['duplicate','order','tie','unicode','thinking','repeated','unknown','pages',
  'empty','reader-auth','reader-sign','fake-sign','signed-out','visibility','agent-refresh','outsider','static-accept',
  'pending','reader-cache','reset','stale-cache','missing','stale']);

const file=new URL('../hashish/testing/testdata/pi-interface-kits.json',import.meta.url);
// Keep the checked-in fixture readable at one row per adapter.
const groups=suites.map(({name,labels,rows})=>
  '  {"name":'+JSON.stringify(name)+',"labels":'+JSON.stringify(labels)+',"rows":[\n    '+
  rows.map(r=>JSON.stringify(r)).join(',\n    ')+'\n  ]}');
const data='{"revision":"'+revision+'","suites":[\n'+groups.join(',\n')+'\n]}\n';
if(mode==='--write')writeFileSync(file,data);
else assert.equal(readFileSync(file,'utf8'),data);
for(const s of suites)console.log(s.name,s.labels.length+' cases',s.rows.length+' scenarios',
  s.rows.filter(r=>r.failed.length>0).length+' faulty adapters detected');

const {vaultReference}=await import('./vroom-vault-reference.mjs');
const native=await vaultReference(roam,block,load,SECRET_KEY_BYTES,PluginError);
const vaultFile=new URL('../hashish/internal/keystore/testdata/pi-vault.json',import.meta.url);
const vaultData=JSON.stringify({revision,...native},null,2)+'\n';
if(mode==='--write')writeFileSync(vaultFile,vaultData);
else assert.equal(readFileSync(vaultFile,'utf8'),vaultData,'Native key custody reference differs');
console.log(native.results.length,'pinned Keychain callbacks and',native.records.length,'record cases');

const {providerReference}=await import('./vroom-provider-reference.mjs');
const providers=await providerReference(roam,block,load,
  {assert,context:{},PluginError,DEFAULT_PROMPT_CACHE,THINKING_LEVELS,ModelRows},
  suites.find(s=>s.name==='model-provider').labels);
const providerFile=new URL('../hashish/testing/testdata/pi-provider-server.json',import.meta.url);
const providerData=JSON.stringify({revision,...providers},null,2)+'\n';
if(mode==='--write')writeFileSync(providerFile,providerData);
else assert.equal(readFileSync(providerFile,'utf8'),providerData,'Provider server reference differs');
console.log(providers.profiles.length,'built-in provider profiles,',providers.checks.length,
  'request outcomes and',providers.patches.length,'cache changes');
