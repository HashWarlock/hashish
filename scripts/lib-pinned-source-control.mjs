// Pi control sources with its own FollowedValue, fixture base, checks,
// store handlers, source object and command handlers. The adapters below
// substitute the surrounding host, clock, SQL tables and method schemas.
import assert from 'node:assert/strict';
import {DatabaseSync} from 'node:sqlite';
import {randomUUID} from 'node:crypto';
import {source,evaluate} from './lib-pinned-roam.mjs';
import {ids} from './lib-pinned-failures.mjs';

export const file=f=>source('plugins/control/'+f+'.ts');
const noop=()=>{}, identity=x=>x;
export const context={},ServerRuntime={},ServerCommands={},ControlPlugins={};
const controlPlugin={id:identity,local:identity,document:identity,table:identity};
const tokens={...ids,plugin:identity};
export const FollowedValue=evaluate(source('src/followed-value.ts'),{BACKGROUND_CONTEXT:context},'FollowedValue');
export const fixtures=evaluate(file('test/sources-base'),{ids:tokens,FollowedValue},'{SourcesBase,listedSource,stagedSource}');
export const invalid=(_,msg)=>Object.assign(new Error(msg),{code:'invalid'});
export function withCancel(parent){
  const ac=new AbortController(),cancel=reason=>ac.abort(reason);
  const signal=parent.abortSignal;
  if(signal?.aborted)cancel(signal.reason);
  else signal?.addEventListener('abort',()=>cancel(signal.reason),{once:true,signal:ac.signal});
  return {context:{abortSignal:ac.signal},cancel};
}
function awaitWithContext(p,ctx){
  const s=ctx.abortSignal;
  if(!s)return p;
  if(s.aborted)return Promise.reject(s.reason);
  return new Promise((resolve,reject)=>{
    const stopped=()=>reject(s.reason);
    s.addEventListener('abort',stopped,{once:true});
    p.then(resolve,reject).finally(()=>s.removeEventListener('abort',stopped));
  });
}
const epochNow=()=>1000;
const shape=kind=>(x)=>({kind,x});
const schema={obj:shape('object'),arr:shape('array'),opt:shape('optional'),lit:shape('literal'),
  union:shape('union'),str:shape('string'),method:noop,EpochMs:{},PluginSourceKey:{},
  PluginName:shape('string')(),Artifact:{},UpdateCheck:{},int:noop,json:noop,bool:noop};
function valid(type,value){
  switch(type.kind){
    case 'literal':return value===type.x;
    case 'optional':return value===undefined||valid(type.x,value);
    case 'string':return typeof value==='string'&&value.length<=(type.x?.max??128);
    case 'array':return Array.isArray(value)&&value.every(v=>valid(type.x,v));
    case 'object':return value && typeof value==='object' && !Array.isArray(value) &&
      Object.keys(value).every(k=>Object.hasOwn(type.x,k)) && Object.entries(type.x).every(([k,v])=>valid(v,value[k]));
    case 'union':return type.x.some(t=>valid(t,value));
    default:throw Error('unexpected schema');
  }
}

const common={...schema,ServerCommands,ServerRuntime,controlPlugin,invalid,SOURCE_TEXT:schema.str({max:4096})};
const checkSources=evaluate(file('update-checks'),{epochNow},'checkSources');
const {SourcesStore,serveSourcesStore}=evaluate(file('sources-store'),{
  ...common,query:identity,NO_TIME:0
},'{SourcesStore,serveSourcesStore}');
const shared=source('src/api/v1/shared/plugin-state.ts');
const version=evaluate(shared.slice(shared.indexOf('const SHORT_COMMIT'),shared.indexOf('export const UpdateCheck')) ,{},'shownVersion');
const switchedOff=evaluate(shared.slice(shared.indexOf('export function switchedOff(')).split('\n}')[0]+'\n}',{},'switchedOff');
const status=evaluate(file('plugin-states'),{switchedOff},'pluginsStatus');
export const chip=n=>status([],{base:[],restart:[]},{change:{kind:'same'}},0,n);
const contract=file('contract');
export const outcomes=evaluate(contract.slice(contract.indexOf('export function recordFailed('),
  contract.indexOf('export const PLUGIN_SWITCHES')),{},'{recordFailed,outcomeUnsettled}');
export const answers=evaluate(file('answer'),{...outcomes,shownVersion:version},'{sourceAnswer,sourceRowLines,applyAnswer,switchAnswer,restartedText}');
export const SourcesObject='sources';
export function sourceCommands(runtime,conditions){
  const commands=new Map();
  const serve=evaluate(file('source-commands'),{...common,...answers,SourcesObject,
    checkValue:(schema,value)=>valid(schema,value)?undefined:'invalid command arguments',
    contribute:(_host,_name,run)=>run({
      get:()=>conditions,registry:()=>({value:runtime}),contribute:(_reg,command)=>commands.set(command.name,command)
    })
  },'serveSourceCommands');
  serve({});
  return commands;
}

// Each world has a real SQLite store. Run the pinned store methods over
// this minimal table / document adapter, including close and reopen.
function persisted(path){
  const db=new DatabaseSync(path??':memory:');
  db.exec('CREATE TABLE IF NOT EXISTS schedule (id INTEGER PRIMARY KEY, state TEXT);'+
    'CREATE TABLE IF NOT EXISTS updates (source TEXT PRIMARY KEY, payload TEXT)');
  const get=db.prepare('SELECT state FROM schedule WHERE id=1');
  const schedule={value:JSON.parse(get.get()?.state??'{"lastRunAt":0,"automatic":true}'),
    async change(edit){edit(this.value);db.prepare('INSERT OR REPLACE INTO schedule VALUES (1,?)').run(JSON.stringify(this.value))}};
  const storage={
    table:()=>({rows:()=>db.prepare('SELECT payload FROM updates').all().map(r=>JSON.parse(r.payload))}),
    document:()=>schedule,derive:([v],f)=>({get value(){return f([v.value])}}),
    async tx(run){
      db.exec('BEGIN');
      try{
        const result=await run({
          put:(_table,row)=>db.prepare('INSERT OR REPLACE INTO updates VALUES(?,?)').run(row.source,JSON.stringify(row)),
          delete:(_table,row)=>db.prepare('DELETE FROM updates WHERE source=?').run(row.source)
        });
        db.exec('COMMIT');return result;
      }catch(e){db.exec('ROLLBACK');throw e}
    }
  };
  let store;
  serveSourcesStore({serve:(_k,make)=>{store=make({},storage)}});
  return {store,close:()=>db.close()};
}

export async function piSources(runtime,path){
  const own=withCancel(context),sql=persisted(path);
  let service,starter,err;
  const alarms=new Set(),attached=[],detach=[];
  const sleep=(delay,ctx)=>new Promise((resolve,reject)=>{
    const wake=()=>{alarms.delete(wake);resolve()};
    if(delay===0)alarms.add(wake);
    const stop=()=>{alarms.delete(wake);reject(ctx.abortSignal.reason)};
    if(ctx.abortSignal.aborted)stop();else ctx.abortSignal.addEventListener('abort',stop,{once:true});
  });
  const self={
    registry:()=>({value:runtime}),get:()=>sql.store,
    writable:value=>({value,set(v){this.value=v}}),
    derive:(inputs,f)=>({get value(){return f(inputs.map(it=>it.value))}}),
    follow(attach){
      const h={};
      attached.push(attach({advance:call=>{h.value=call.value;h.on?.(call).catch(e=>{err=e})}},own.context)
        .then(start=>{h.value=start.value;detach.push(start.detach)}));
      return h;
    },
    on:(v,f)=>{v.on=f},ordered:f=>f,onLive:f=>{starter=f}
  };
  const serve=evaluate(file('sources-object'),{
    ...common,SourcesStore,checkSources,epochNow,epochOf:()=>100,withCancel,awaitWithContext,sleep,
    uuidv7:randomUUID,switchedOff,PluginNameSchema:{},SOURCE_METHODS:{install:{}},SourceRow:{},UpdatesState:{},
    SourceRowOrder:{compare:(a,b)=>a.source<b.source?-1:a.source>b.source?1:0},BACKGROUND_CONTEXT:context
  },'serveSourcesObject');
  serve({serve:(_key,make)=>{service=make({},self)}});
  await Promise.all(attached);
  const live=starter(own.context).catch(e=>{if(!own.context.abortSignal.aborted)err=e});
  await new Promise(r=>setImmediate(r));
  return {service,async pulse(){
    if(err)throw err;
    for(const wake of [...alarms])wake();
  },async close(){
    own.cancel(Error('closed'));
    await live;
    for(const stop of detach)stop();
    sql.close();
    if(err)throw err;
  }};
}
