// Offline comparison only. Read schema builders, normal forms, fingerprints,
// plugin name checks and registry updates from the same Git tree as Roam.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {compile,part,source,revision} from './vroom-people-conformance.mjs';
import {file,invalid} from './vroom-workspace-rules.mjs';
import {rules} from './vroom-request-rules-conformance.mjs';

const pkg=path=>execFileSync('git',['--no-replace-objects','-C',process.argv[2],'cat-file','blob',
  revision+':packages/'+path+'.ts'],{encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}});
const body=(s,m)=>part(s,m,'\n}\n')+'\n}';
const base=compile(part(pkg('schema/src/builders'),'export function str('),{},
  '{strSchema:str,intSchema:int,objSchema:obj,boolSchema:bool,Optional,opt}');
const constructors=pkg('chord/src/contracts/schema');
export const schema=compile(part(constructors,'export function str(','/** An array, with optional length bounds')+
  body(constructors,'function limits('),base,'{obj,opt,str,bool,int,oneOf}');
const isJsonValue=compile(part(pkg('chord/src/json'),'export function isJsonValue('),{},'isJsonValue');
const snapshotSchema=compile(part(pkg('chord/src/contracts/snapshot'),'export type Snapshot ='),
  {isJsonValue,Followed:class{}},'snapshotSchema');
const schemaFingerprint=compile(part(pkg('chord/src/contracts/fingerprint'),'export const NORMAL_FORM_VERSION'),
  {snapshotSchema},'schemaFingerprint');
const checkShort=compile(part(source('src/api/v1/shared/plugin.ts'),'function kebab(part:'),{},'checkShort');
// Only the primitives used by these fixtures. Unknown shapes fail the comparison.
function checkValue(s,v){
  if(s.anyOf)return s.anyOf.some(x=>checkValue(x,v)===undefined)?undefined:'literal';
  if('const' in s&&v!==s.const)return 'const';
  if(s.type==='object'){
    if(!v||typeof v!=='object'||Array.isArray(v)||(s.required??[]).some(k=>!Object.hasOwn(v,k)))return 'object';
    return Object.keys(v).find(k=>!Object.hasOwn(s.properties,k)||checkValue(s.properties[k],v[k])!==undefined);
  }
  if(s.type==='integer')return Number.isSafeInteger(v)&&v>=(s.minimum??-Infinity)?undefined:'integer';
  assert.ok(['string','boolean'].includes(s.type));
  return typeof v===s.type?undefined:s.type;
}
const define=compile(part(file('request-type'),'export function defineRequest'),{
  ...schema,...rules,isJsonValue,schemaFingerprint,checkValue,invalid,messages:{message:key=>({key})},
  RUNGS:['viewer','participant','editor','admin'],
},'defineRequest');
export const RequestTypes={};
export const serveRequestTypes=compile(body(file('request-server'),'export function serveRequestTypes('),
  {RequestTypes},'serveRequestTypes');
const requestFormAllows=compile(body(file('request-store'),'export function requestFormAllows('),{},'requestFormAllows');
const install=compile('async function install(tx,requestTypes,reportError){\n'+
  part(file('store'),'for (const { value: type } of requestTypes.value.values()) {','\n\t\t\t}, ctx);')+'\n}',
  {requestFormAllows,requestForms:'forms',AskRole:{},AskElevation:{},ThingRequestForm:{},ctx:{}},'install');

export function declarations(api,record,capture){
  const specs=new Map(),registry={value:api.forms};
  function watch(method,args,job,output=x=>x){
    let result;
    try{result=job();}catch(e){record(method,args,null,true);throw e;}
    record(method,args,output(result)??null);
    return result;
  }
  function declare(plugin,short,d){
    const resolution=typeof d.resolve==='function'?d.resolve({}):d.resolve??rules.first();
    const custom=resolution.kind==='custom';
    const spec={plugin,short,version:d.version,input_schema:JSON.stringify(d.input),answer_schema:JSON.stringify(d.answer),
      rule:JSON.stringify(custom?{kind:'custom'}:resolution),tally:d.tally,lasts:d.lasts,title:d.title,
      result_schema:JSON.stringify(resolution.schema),custom:custom?(plugin==='test.requests'?'zero':'yes'):'',
      describe:d.describe?(d.version===1?'text':'current'):'',
      migration:!d.migrate?'':d.migrate.majorityField?(plugin==='test.requests'?'choice':'vote'):
        short==='question'?'forbidden':'copy'};
    const make=()=>{checkShort(plugin,short);return define(plugin+'.'+short,d);};
    const type=capture?watch('define',spec,make,({name,version,fingerprint,lasts,tally,atLeast})=>
      ({name,version,fingerprint,lasts,tally,atLeast})):make();
    specs.set(type,spec);
    if(capture){
      for(const m of ['inputAt','answerAt','ruleFor','ruleAt','describeInput','decide']){
        const run=type[m];
        type[m]=(...a)=>watch(m,{spec,values:a,missing:a[0]===undefined},()=>run(...a));
      }
    }
    return type;
  }
  const plugin=name=>({request:(short,d)=>declare(name,short,d)});
  const defineRequest=(name,d)=>declare(name.slice(0,name.lastIndexOf('.')),name.split('.').at(-1),d);
  async function reload(name,_,facet){
    let proposed;
    await facet({}, {contribute:(what,items)=>{assert.equal(what,RequestTypes);proposed=items;}});
    assert.ok(proposed);
    for(const [key,item] of registry.value)if(item.plugin===name)registry.value.delete(key);
    for(const type of proposed)registry.value.set(type.name,{value:type,plugin:name});
    const refused=[];
    await install(api.tx,registry,line=>{refused.push(line.split(' ').at(-1));console.error(line);});
    const entries=proposed.map(type=>specs.get(type));
    const forms=proposed.map(type=>api.tx.get('forms',{type:type.name}));
    record('install',{plugin:name,entries},{refused,forms});
  }
  return {plugin,defineRequest,registry,reload};
}
