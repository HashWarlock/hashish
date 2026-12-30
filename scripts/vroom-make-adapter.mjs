// Pinned Make path. The test host supplies schema primitives, transactions,
// registry snapshots, hook storage and optional compiled policy bindings.
import assert from 'node:assert/strict';
import {compile,part,tables} from './vroom-people-conformance.mjs';
import {file,forbidden,invalid} from './vroom-workspace-rules.mjs';

const stub=(name,from)=>part(file(name),from,'\n}\n')+'\n}';
const method=(name,from)=>part(file(name),'\t'+from,'\n\t}')+'\n\t}';
const object=v=>v!==null&&typeof v==='object'&&!Array.isArray(v);
const leaf=ok=>v=>ok(v)?undefined:'value';
const optional=Symbol('optional');
const opt=check=>({[optional]:check});
const str=({min=0,max=Infinity}={})=>leaf(x=>typeof x==='string'&&[...x].length>=min&&[...x].length<=max);
const obj=props=>{
  const required=Object.keys(props).filter(k=>!props[k][optional]);
  const properties=Object.fromEntries(Object.entries(props).map(([k,c])=>{
    const check=c[optional]??c;
    if(typeof check==='function')return [k,check];
    // partialMakeInput removes only the top-level required list.
    assert.ok(check.properties&&!check.required);
    return [k,obj(Object.fromEntries(Object.entries(check.properties).map(([name,field])=>[name,opt(field)])))];
  }));
  const check=v=>object(v)&&required.every(k=>Object.hasOwn(v,k))&&
    Object.keys(v).every(k=>Object.hasOwn(properties,k)&&properties[k](v[k])===undefined)?undefined:'object';
  return Object.assign(check,{properties,required});
};
const schema={str,obj,opt,KindName:str({min:1}),RequestValue:leaf(v=>v!==undefined),map:()=>leaf(object)};
const declaration=compile(part(file('request-thing-input'),'export const THING_REQUEST_SHORT'),{
  ...schema,NAME_MAX:200,thingsPlugin:{id:s=>'pi.things.'+s},
},'{ThingRequest,MakeName,THING_REQUEST_SHORT,makePrefillSchema}');
export function makeForms(plugin){
  return compile(part(file('request-builtins'),'const ChoiceFields ='),{
    ...schema,...declaration,thingsPlugin:plugin('pi.things'),viewer:'viewer',
    ThingRequestTargetFields:{kind:schema.KindName,category:leaf(x=>['kind','interface'].includes(x))},
  },'{ThingRequestForm,ThingRequestAnswer,ThingRequest}');
}
const rules=compile([
  stub('interface','export function contradicts('),stub('interface','export function implementedName('),
  stub('request-thing','export function thingRequestKinds('),
  stub('declaration','export function covers('),part(file('rungs'),'export function reaches(rung:'),
  stub('makes','export function makeRefusalOf('),stub('makes','export function mayMake('),
].join('\n'),{...declaration,NO_KIND:'',invalid,RUNGS:['viewer','participant','editor','admin']},
  '{thingRequestKinds,makeRefusalOf,mayMake}');

export const fixtureBindings={
  str,obj,opt,ThingId:str(),checkValue:(check,v)=>check(v),participant:'participant',editor:'editor',
  plugin:name=>({
    name,interface:(short,opts)=>({name:name+'.'+short,identity:{version:opts.version,fingerprint:'empty'}}),
    thing:(short,opts)=>({name:name+'.'+short,...opts}),
  }),
  thingInterface:({faces},face)=>faces.set(face.name,{value:{versions:[face.identity]}}),
  thingServer:({kinds,hooks},item,hook)=>{
    kinds.set(item.name,{value:{name:item.name,input:item.input,interface:item.implements,
      make:{for:'all',atLeast:{people:item.make.atLeast}}}});
    hooks.set(item.name,{value:{...hook,makingThing:hook.making}});
  },
};

export function maker(f,now,registry,overrides={}){
  const {TreeWrites,makeFromRequest,make}=compile([
    part(file('contract'),'export function sourceKey','/** The beginning of a thing'),
    stub('contract','export function pluginOfName('),stub('tree','function oneHere('),
    stub('tree','export function makeRefusal('),stub('tree','export function belowRefusal('),
    'class TreeWrites { #t; #roles; constructor(t,roles){this.#t=t;this.#roles=roles;}',
    method('tree','async make(tx:'),method('tree','#putThing('),'}',
    part(file('make'),'export async function make<'),
    part(file('request-thing'),'export async function makeFromRequest('),
  ].join('\n'),{
    ...fixtureBindings,invalid,forbidden,NO_VIEW:'',messages:{message:key=>({key})},
    NEEDS_RUNG:{editor:'needsEditor',participant:'needsParticipant',admin:'needsAdmin'},
    epochNow:now,uuidv7:()=>f.mint(),checkRequirements:()=>{},runChecks:async()=>{},
    mayMake:rules.mayMake,makeBlock:()=>undefined,keptColumns:()=>({}),newFacts:()=>({}),
    mustBeLive:(c,at)=>{const line=c.workspaces.get({workspace:at});assert.equal(line?.archivedAt,0);return line;},
    ...overrides,
  },'{TreeWrites,makeFromRequest,make}');
  const lookup=rules.thingRequestKinds(()=>registry.kinds,()=>registry.faces);
  const tree=new TreeWrites(tables,f.roleOps);
  const spaceKinds=new Map([['test.area',{value:{leaf:false}}]]);
  function bind(api,commit,hook){
    const asks=api.roles;
    const choose=(at,who,kind)=>{
      const entry=registry.kinds.get(kind)?.value;
      return rules.makeRefusalOf(entry&&{...entry,kind:'thing'},asks.roleAt(who,at).role,'people',true,false);
    };
    asks.makeRefusal=choose;
    asks.answer=(at,_,who)=>({makes:[...registry.kinds.keys()].filter(k=>!choose(at,asks.who(who),k))});
    const pending=new Map();
    const store={
      tree,workspaceKinds:()=>spaceKinds,kinds:()=>registry.kinds,hooks:()=>registry.hooks,
      refuseWrite:()=>{},policy:()=>({}),makeRefusal:(at,p,kind)=>choose(at,asks.who(p),kind),
      pending:{
        begin:value=>pending.set(value.thing,{...value}),
        settled:thing=>pending.delete(thing),
        undo:async({thing,kind})=>{
          await registry.hooks.get(kind)?.value.deleted?.(thing);
          hook(thing,'retired');pending.delete(thing);
        },
        commit:(_tx,job,_as,by)=>pending.set(job.thing,{...job,by}),
      },
      write:async(fn,_,checked)=>commit(async db=>{
        const result=await fn(db);
        if(!checked.permission.allowed(asks))throw checked.permission.refusal();
        checked.structure(asks);
        return result;
      }),
    };
    return async(plan,request,person)=>{
      const out=await makeFromRequest(store,plan.workspace,person,plan.answer,
        (db,thing)=>api.requests.completeThing(db,request,person,plan.answer,thing),{});
      const item=out.result.thing,notify=registry.hooks.get(plan.answer.kind).value.made;
      if(notify){
        await notify({thing:item,by:{kind:'person',person}});
        hook(item,'made');
      }
      return out;
    };
  }
  return {lookup,bind,TreeWrites,make};
}

// Synthetic registrations and permission bits cover name reuse, missing
// implementations, version conflicts and owner changes independently.
export function targetGrid(){
  const canMakeAny=compile(stub('request-store','function canMakeAny('),{},'canMakeAny');
  const rows=[];
  for(let n=0;n<512;n++){
    const yes=i=>Boolean(n & 1<<i);
    const initialKinds=new Map(),initialFaces=new Map();
    const target='example.target';
    if(yes(0))initialKinds.set(target,{value:{name:target}});
    if(yes(1))initialFaces.set(target,{value:{versions:[]}});
    let category=0;
    try{
      category=['','kind','interface'].indexOf(rules.thingRequestKinds(()=>initialKinds,()=>initialFaces).target(target).category);
      assert.ok(category>0);
    }catch(e){
      assert.equal(e.code,'invalid');
      assert.match(e.message,/no thing kind or interface/);
    }
    if(!category){rows.push([n,0,0,0]);continue;}
    const a={kind:target,category:category===1?'kind':'interface'};
    const kinds=new Map(),faces=new Map();
    const chosen=yes(3)?target:'example.other';
    const identity={version:1,fingerprint:'one'};
    if(yes(2))kinds.set(chosen,{value:{name:chosen,interface:{name:yes(5)?target:'example.alt',identity}}});
    if(yes(4))faces.set(target,{value:{versions:[{version:yes(6)?1:2,fingerprint:yes(7)?'one':'two'}]}});
    const fresh=rules.thingRequestKinds(()=>kinds,()=>faces);
    const matches=fresh.matches(a,chosen);
    const choices=fresh.choices(a);
    assert.equal(choices.length,Number(matches));
    const permissions={who:x=>x,makeRefusal:(_,p,k)=>{
      assert.equal(k,chosen);assert.equal(p.person,'reviewer');
      return yes(8)?undefined:'forbidden';
    }};
    const permitted=canMakeAny({rules:permissions},'somewhere','reviewer',choices);
    rows.push([n,category,Number(matches),Number(permitted)]);
  }
  return rows.map(r=>r.join(' ')).join('\n')+'\n';
}
