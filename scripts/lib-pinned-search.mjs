// Shared comparison adapters for plugins/search. Each database and all
// editable server and worker copies live under disposable test directories.
import assert from 'node:assert/strict';
import {DatabaseSync} from 'node:sqlite';
import {mkdtempSync,rmSync} from 'node:fs';
import {mkdir,mkdtemp,readFile,rm,stat,writeFile} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {stripTypeScriptTypes} from 'node:module';
import {fileURLToPath} from 'node:url';
import {source,evaluate} from './lib-pinned-roam.mjs';
import {pinnedDatabase} from './vroom-search-database.mjs';

export const plugin=file=>source('plugins/search/'+file);
export const Database=await pinnedDatabase(p=>stripTypeScriptTypes(source(p.slice('apps/roam/'.length))),
  js=>'data:text/javascript;base64,'+Buffer.from(js).toString('base64'));
const state=kind=>({value:{kind}}),id=x=>x;
export const uuid=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
export const ids=new Proxy({session:x=>uuid(x==='first'?1:2)},{get:(obj,key)=>obj[key]??id});
export const symbols=Object.fromEntries(['SearchIndex','SessionSearch','SearchFeed','SearchHistory',
  'SessionRemoved','ServerRuntime','SessionAccess','Locate','SessionWorkspace','AgentKind'].map(name=>[name,{name}]));
const {SearchIndex,SessionSearch,SessionRemoved,ServerRuntime,SessionAccess,Locate,AgentKind}=symbols;
const injected={...symbols,allow:id,constant:id,deny:()=>null,callerKeyOf:id,NOT_ASKED:{},join,
  isChordError:e=>!!e.code};
const serveSessionSearch=evaluate(plugin('session-search.ts'),injected,'serveSessionSearch');
const code=plugin('server.ts');
async function cp(_,dest){
  await mkdir(dest,{recursive:true});
  for(const name of ['server.ts','worker.ts'])await writeFile(join(dest,name),plugin(name));
}
export const until=async(value,ok)=>{
  for(let n=0;n<2500;n++){
    const item=value && typeof value==='object' && 'value' in value?value.value:value;
    if(ok(item))return item;
    await new Promise(r=>setTimeout(r,2));
  }
  throw Error('watch did not settle');
};
export async function eventually(fn,ok){
  for(let n=0;n<2500;n++){
    const value=await fn();
    if(ok(value))return value;
    await new Promise(r=>setTimeout(r,2));
  }
  throw Error('result did not settle');
}
export const context={};
export function serverAdapter(SearchDatabase=Database,observe=()=>{}){
  return async function testServer(options={}){
    const dataDir=await mkdtemp(join(tmpdir(),'pi-search-fixture-'));
    const shippedRoot=join(dataDir,'plugins'),places=new Map(),runtime={dataDir,runner:()=>({state:()=>({})})};
    let registered,active,db,phase,opening,onRemoved,closed=false;
    const events=[],index={state:state('loading'),release(){}};
    const things={pi:'pi',madePending:[],makeWorkspace:({name,input})=>{
      const key=uuid(places.size+1);
      places.set(key,{name,read:input.shared});
      return key;
    },placesIn:workspace=>[{kind:AgentKind.name,thing:workspace}],
    setRole:({workspace,role})=>{places.get(workspace).read=role!=='none'},
    renameWorkspace:({workspace,name})=>{places.get(workspace).name=name}};
    const forPerson={
      get:(kind,{session,workspace})=>{
        const p=places.get(session??workspace);
        const ref={state:state('live'),release(){}};
        if(kind===SessionAccess)return {...ref,answer:{value:{ticks:p.read?['read']:[],agentThing:session}}};
        assert.equal(kind,Locate);
        return {...ref,located:{value:{kind:'ready',path:[{name:p.name}]}}};
      }
    };
    function bind(kind,principal){
      if(kind===SearchIndex)return index;
      const {fn,admit}=registered.get(kind);
      const grant=admit({},principal);
      if(!grant){
        observe({op:'refused',kind:principal.kind,session:principal.session});
        throw Object.assign(Error(kind===symbols.SearchFeed?'worker only':'forbidden'),{code:'forbidden'});
      }
      const service=fn({},principal,grant,{get:key=>{assert.equal(key,SearchIndex);return index}});
      if(kind!==SessionSearch)return service;
      return {async search(args){
        const hits=await service.search(args,forPerson);
        observe({op:'person',args,places:Object.fromEntries(places),hits});
        return hits;
      }};
    }
    const host={things,
      get:async kind=>bind(kind,{kind:'server'}),
      hold:kind=>bind(kind,{kind:'server'}),
      root:(fn,ctx,opts)=>fn({get:async kind=>bind(kind,opts?.principal??{kind:'server'})}),
      registry:key=>{assert.equal(key,ServerRuntime);return {value:runtime}},
      serve:(key,fn,opts)=>registered.set(key,{fn,admit:opts.admit}),
    };
    async function attach(running){
      if(db){db.close();db=undefined}
      registered=new Map();
      runtime.listening=()=>running?1:undefined;
      evaluate(code,{...injected,SearchDatabase,serveSessionSearch,
        defineFacet:fn=>fn(host,{contribute:(key,fn)=>{assert.equal(key,SessionRemoved);onRemoved=fn}})});
      const slot={};
      active=registered.get(SearchIndex).fn({},{
        registry:host.registry,
        open(fn){opening=fn();return slot}
      });
      phase=running?'running':'startup';
      try{
        slot.value=db=await opening;
        for(const [k,v] of Object.entries(active))index[k]=v;
        index.state.value={kind:'live'};
      }catch(error){index.state.value={kind:'failed',cause:{error}}}
      events.push([phase,index.state.value.kind]);
    }
    const t={things,places,dataDir,shippedRoot,host,events,bind,errors:[],
      async apply(ctx){
        if(t.workerApply)await t.workerApply(ctx);
        else await attach(true);
        return {};
      },
      async restart(){await attach(false);return t},
      async stop(){if(db){db.close();db=undefined}},
      async close(){if(!closed){await t.stop();closed=true;await rm(dataDir,{recursive:true,force:true})}},
      async client(principal){return {get:async kind=>bind(kind,principal),close(){}}},
      async remove(session){await onRemoved(session,{get:host.get})}
    };
    if(!options.leaveOut?.includes('search')||options.shipped||options.bases)await attach(false);
    return t;
  };
}
export const common={assert,context,ids,...symbols,DatabaseSync,mkdtempSync,rmSync,mkdtemp,stat,cp,readFile,
  writeFile,rm,tmpdir,join,fileURLToPath,until,eventually,epochOf:Math.round,sessionOf:id,within:()=>context,
  person:async()=>({kind:'person',person:'reader'}),BY:{kind:'person',person:'owner'},
  refused:async(p,code)=>assert.rejects(p,e=>e.code===code)};
export async function assertions(file,imports,onStart=()=>{},onDone=()=>{},chosen=()=>true){
  const cases=[],before=[],after=[],end=[];
  const body=plugin('test/'+file).replaceAll('import.meta.url','"file:///fixture/search/test/case.ts"');
  evaluate(body,{...common,...imports,describe:(_,fn)=>fn(),it:(title,fn)=>cases.push({title,fn}),
    beforeEach:fn=>before.push(fn),afterEach:fn=>after.push(fn),after:fn=>end.push(fn)});
  try{
    for(const [i,{title,fn}] of cases.entries()){
      if(!chosen(i))continue;
      const methods=[];
      const test={mock:{method(obj,name,f){const old=obj[name];obj[name]=f;methods.push(()=>obj[name]=old)},
        timers:imports.timers}};
      onStart(file,title,i);
      try{
        for(const f of before)await f();
        await fn(test);
        onDone(file,title,i);
      }catch(err){console.error(file,title);throw err}
      finally{
        for(const revert of methods.reverse())revert();
        for(const f of after)await f();
      }
    }
  }finally{for(const f of end)await f()}
}
