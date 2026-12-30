// Run Pi's type, registration and inbox callbacks. The pinned RequestStore,
// form installer, projection and SQL-shaped seed rows are shared by all cases.
// V replays the trace through the signed host and the Chord store on disk.
import assert from 'node:assert/strict';
import {readFileSync,writeFileSync} from 'node:fs';
import {mock} from 'node:test';
import {compile,part,source,revision,mode,world} from './vroom-people-conformance.mjs';
import {file,forbidden} from './vroom-workspace-rules.mjs';
import {rules} from './vroom-request-rules-conformance.mjs';
import {reference} from './vroom-request-adapter.mjs';
import {declarations,schema,RequestTypes,serveRequestTypes} from './vroom-request-definitions.mjs';

const cases=[],start=Date.UTC(2025,0,1),context={},id=x=>x;
const RequestInbox={},Request={},Things={},ThingsStore={};
const Requests={name:'requests'},RequestAddressees={name:'request-addressees'};
const sourceKey=compile(part(file('contract'),'export function sourceKey','/** The beginning of a thing'),{},'sourceKey');
const projectRequest=compile(part(file('request-objects'),'async function projectRequest','async function mayReadTranscript'),{},'projectRequest');
const raiseAsServer=compile(part(file('request-server'),'export function raiseAsServer'),{},'raiseAsServer');
const ids=new Proxy({},{get:()=>id});
class OwnerTable{
  constructor(t){this.sql={put:t.name};}
  encode(row){return {params:[row]};}
}
class StatementSync{
  constructor(name){this.sourceSQL=name;}
  all(rows){return rows;}
}
const fixture=source('test/plugins/request-poll/server.ts');
const instance=source('test/plugins/request-poll/plugin.ts');
const eventually=async(fn,ok)=>{const result=await fn();if(ok)assert.ok(ok(result));return result;};

async function run(suite,code,from,index,count){
  const f=await world(),{tx,record,store}=f;
  let now=start,reads=0,revisionNumber=1;
  const api=reference(f,()=>now,(name,rows)=>{
    const result=new StatementSync(name).all(rows);
    if(name===RequestAddressees.name)reads+=result.length;
    return result;
  });
  const {plugin,defineRequest,registry,reload}=declarations(api,record,suite==='request-type');
  const callbacks=[],after=[],defineFacet=id,db=api.tx;
  class DatabaseSync{
    prepare(t){return {run:r=>db.put(t,r)};}
    exec(sql){assert.ok(['BEGIN','COMMIT'].includes(sql));}
    close(){}
  }
  const pluginFacet=async path=>{
    if(['sessions','files'].includes(path))return {name:path};
    assert.equal(path,'test/plugins/request-poll');
    const requestPollPlugin=compile(part(instance,'export const requestPollPlugin'),{plugin},'requestPollPlugin');
    const facet=compile(part(fixture,'const input =').replace('export default','const result ='),
      {...schema,...rules,defineFacet,requestPollPlugin,serveRequestTypes},'result');
    return {name:'roam-test-request-poll',facet};
  };
  const root='pi',transcripts=new Map();
  tx.put('workspaces',{workspace:root,name:'Root',kind:'pi.things.pi',parent:'',path:[root],archivedAt:0,private:false});
  store.workspaces={children:{page:()=>({items:[{workspace:root}]})}};
  store.places={here:{page:({workspace})=>({items:[{thing:transcripts.get(workspace)}]})}};
  store.makeWorkspace=async args=>{
    const workspace=f.mint();
    assert.equal(args.workspace,root);
    const session=args.kind==='test.session';
    tx.put('workspaces',{workspace,name:args.name,kind:args.kind,parent:root,path:[root,workspace],private:session,archivedAt:0});
    record('makeWorkspace',{...args,input:{}},workspace);
    if(session){
      const thing=f.mint();
      transcripts.set(workspace,thing);
      record('make',{workspace,kind:'test.board',name:'Transcript',input:{},by:args.by},thing);
    }
    return workspace;
  };
  const putRole=store.setRole;
  store.setRole=async args=>{await putRole(args);revisionNumber++;};
  store.beginRestore=async()=>record('beginRestore',{});
  const things={raise:async args=>record('raiseAsServer',args,await api.raise(args))};
  function principalCtx({kind,person}){
    const mayRead=session=>{
      const row=at=>tx.get('roles',{at,partyKey:sourceKey({kind,person})});
      return !!row(session)&&row(session).role!=='none'&&row(transcripts.get(session))?.role!=='none';
    };
    return {get:async(ref,{request})=>{
      if(kind!=='person'){
        record('denied',{kind},null,true);
        throw forbidden('person required');
      }
      if(ref===RequestInbox){
        const call=m=>async args=>{
          reads=0;
          const data=await api.requests[m](db,person,args);
          if(m==='count')return record(m,{person,args,reads},data);
          const rows=await Promise.all(data.rows.map(r=>projectRequest(r,mayRead)));
          return record(m,{person,args},{...data,rows});
        };
        return {page:call('page'),count:call('count'),actionablePage:call('actionablePage'),
          revision:{get value(){return record('revision',{person},String(revisionNumber));}}};
      }
      assert.equal(ref,Request);
      return {
        read:async()=>record('read',{person,request},await projectRequest(await api.requests.read(db,request,person),mayRead)),
        answer:async args=>{
          const key={person,request,args};
          try{return record('answer',key,(await api.requests.answer(db,request,person,args.answer)).outcome);}
          catch(e){record('answer',key,e.code+'/'+e.details?.message?.key,true);throw e;}
        }
      };
    }};
  }
  async function setup(_,facets,options={}){
    if(options.at){
      if(api.list('requests').length)record('seed',{rows:api.list('requests'),members:api.list('request-addressees'),
        transcripts:Object.fromEntries(transcripts)});
      record('restart',{});
    }
    const host={
      registry:async key=>{assert.equal(key,RequestTypes);return registry;},
      get:async key=>{if(key===Things)return things;assert.equal(key,ThingsStore);return store;},
      root:(fn,_,{principal})=>fn(principalCtx(principal)),
    };
    const {name,facet}=facets[0];
    await reload(name,context,facet);
    return {path:'fixture',host,errors:[],reload,stop:async()=>{},close:async()=>{},
      rows:t=>structuredClone(api.list(t==='request-forms'?'forms':t))};
  }
  compile(part(code,from),{...schema,...rules,firstResponse:rules.first,assert,context,defineRequest,plugin,defineFacet,
    RequestTypes,Request,RequestInbox,ThingsStore,Things,serveRequestTypes,raiseAsServer,eventually,pluginFacet,
    thingsHost:setup,world:setup,sessionOf:id,builtInPlugin:id,ids,sourceKey,NO_PARENT:'',NO_WORKSPACE:'',NO_TIME:0,
    OwnerTable,DatabaseSync,StatementSync,Requests,RequestAddressees,TestArea:{name:'test.area'},
    SessionWorkspace:{name:'test.session'},epochNow:()=>now,epochPlus:(a,b)=>a+b,withTicks:id,within:id,
    isChordError:(e,c)=>e.code===c,until:async(signal,accept)=>{const v=signal.value;assert.ok(accept(v));return v;},
    test:(title,fn)=>callbacks.push({title,fn})},'null');
  assert.equal(callbacks.length,count);
  const {title,fn}=callbacks[index],line=code.split('\n').findIndex(x=>x.includes('test("'+title+'"'))+1;
  assert.ok(line);
  try{
    await fn({after:fn=>after.push(fn),mock:{fn:(...a)=>mock.fn(...a),method:(object,key,fn)=>{
      if(object!==Date)return mock.method(object,key,fn);
      assert.equal(key,'now');
      now=fn();record('clock',{now});
    }}});
    for(const fn of after.reverse())await fn();
  }catch(e){process.stderr.write(suite+' '+line+' '+title+'\n');throw e;}
  finally{mock.restoreAll();}
  cases.push({suite,line,title,minted:f.minted,steps:f.steps});
}
for(const [name,from,count] of [['type','const name =',5],['server','const requests =',3],['inbox','const requests =',9]]){
  const suite='request-'+name,code=source('test/things/'+suite+'.test.ts');
  for(let i=0;i<count;i++)await run(suite,code,from,i,count);
}
const out=new URL('../hashish/testing/testdata/request_inbox.json',import.meta.url);
const expected=JSON.stringify({revision,start,cases},null,2)+'\n';
if(mode==='--write')writeFileSync(out,expected);else assert.equal(readFileSync(out,'utf8'),expected);
const steps=cases.flatMap(c=>c.steps);
console.log('Request forms and inbox',revision,cases.length,'callbacks',steps.length,'steps',steps.filter(s=>s.refused).length,'refusals');
