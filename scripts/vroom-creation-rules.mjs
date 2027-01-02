// Use the pinned declarations, party thresholds and Make rules. Only the
// registry, schema primitives and test layer snapshots are local.
import assert from 'node:assert/strict';
import {source,compile,part} from './vroom-people-conformance.mjs';
import {api as pi,file} from './vroom-workspace-rules.mjs';

export const body=(s,marker)=>part(s,marker,'\n}\n')+'\n}';
const test=source('test/things/kinds.ts'),rungs=file('rungs');
export const rules=compile([
  part(rungs,'export const RUNGS =',';')+';',
  body(rungs,'export function reaches('),body(rungs,'function rankOf('),
  body(file('kind'),'export function makeOf('),body(file('declaration'),'export function covers('),
  part(file('makes'),'export function mayMake('),
].join('\n'),{partyRungsOf:pi.partyRungsOf,viewer:'viewer',participant:'participant',editor:'editor',admin:'admin'},
 '{makeOf,catalogOf,makesOf,mayMake,mayMakeKind,makeRefusalOf,policyChangesOf,policyRefusalOf,sameCatalog,sameMakes}');
const noop=()=>{},identity=x=>x;
export const roles=['none','viewer','participant','editor','admin'];
export const plugin=prefix=>{
  const member=(short,opts)=>{
    const name=prefix+'.'+short;
    const ticks={...opts.implements?.ticks,...opts.ticks};
    const info={name,override:false,appliesOnlyBelow:false,...opts,make:rules.makeOf(opts.make,name),
      for:Object.fromEntries(Object.entries(ticks).map(([k,v])=>[k,v.for??'all']))};
    return {name,info,contract:{name}};
  };
  return {workspace:member,thing:member,interface:(short,opts)=>({name:prefix+'.'+short,...opts})};
};
export const primitives={obj:noop,method:noop,str:noop,opt:noop,bool:noop,oneOf:noop,ids:{plugin:identity,view:identity},
  plugin,testNames:plugin('test'),label:identity,viewer:'viewer',participant:'participant',editor:'editor',admin:'admin'};
export const fixtures=compile([
  part(test,'export const Board =','/** The board\'s declared plugin'),
  part(test,'export const TestLeaf =','/** The chained kind'),
  part(source('src/api/v1/testing/places/contract.ts'),'export const Place ='),
].join('\n'),{...primitives,placesPlugin:plugin('pi.test-places')},
 '{Board,TestArea,TestSession,TestLeaf,Login,Defaults,Tools,Seeded,Guide,Place}');
export const Pi=plugin('pi.things').workspace('pi',{leaf:false});
const policies=source('test/things/policies.ts');
export const policy=compile([
  part(policies,'export const now =','/** Row `thing`'),
  part(policies,'export const lockOf =','/** The MCP plugin'),
  part(policies,'export const OPEN_POLICY:'),
].join('\n'),{AT:{},compilePolicy:layers=>{assert.deepEqual(layers,[]);return {of:noop};},
  kindFactsOf:info=>({kind:info.name})},'{lockOf,now,withFacts,OPEN_POLICY}');
export function catalog(session=true,place=false){
  const {Board,Login,Defaults,Tools,Seeded,Guide,TestArea,TestLeaf,TestSession,Place}=fixtures;
  const things=[Board,Login,Defaults,Tools,Seeded,Guide];
  const spaces=[Pi,TestArea,TestLeaf,...(session?[TestSession]:[]),...(place?[Place]:[])];
  return rules.catalogOf(new Map(things.map(k=>[k.name,{value:policy.withFacts(k.info)}])),
    new Map(spaces.map(k=>[k.name,{value:k.info}])),policy.OPEN_POLICY);
}
