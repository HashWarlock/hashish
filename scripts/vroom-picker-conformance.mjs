// Run the original provider grouping, ranking and server search tests.
// Record only display metadata. Actor, provider and model IDs are synthetic.
import assert from 'node:assert/strict';
import {provider,part,load,fixture} from './vroom-provider-fixtures.mjs';

const search=load(part(provider('search'),'export function filtered<'),
  '{filtered,modelSearch,searchWords}');
const picker=load(part(provider('model-list'),'export type ListedModel'),
  '{listedProviders,groupedModels,rankedModels}',{searchWords:search.searchWords});
const cases=[],listings=[],orders=[],queries=[],filters=[];
const seen=new WeakMap(),signatures=new Map();
const model=({model,name})=>({model,name});
const data=rows=>rows.map(({provider,name,providerName,models})=>({
  provider,name,provider_name:providerName,models:models.map(model),
}));
const ids=groups=>groups.map(g=>g.provider);
const keys=groups=>groups.flatMap(g=>g.models.map(m=>m.key));
const signature=groups=>JSON.stringify(groups.map(g=>[g.provider,g.providerLabel,g.models.map(m=>m.key)]));
function remember(rows,state){
  seen.set(rows,state);
  signatures.set(signature(rows),state);
  return rows;
}
function listedProviders(rows,before){
  const listed=picker.listedProviders(rows,before);
  const batch=listings.length;
  const old=new Set((before??[]).flatMap(g=>g.models));
  listings.push({rows:data(rows),previous:seen.get(before)?.batch??-1,groups:ids(listed),keys:keys(listed),
    kept:listed.flatMap(g=>g.models.filter(m=>old.has(m)).map(m=>m.key)),
    folded:listed.flatMap(g=>[g.accountText,g.providerText,...g.models.flatMap(m=>[m.nameText,m.idText])])});
  return remember(listed,{batch,order:-1});
}
function groupedModels(groups,recent,current){
  const listed=picker.groupedModels(groups,recent,current);
  const {batch}=seen.get(groups);
  const order=orders.push({batch,recent:Object.fromEntries(recent),current:current??'',groups:ids(listed)})-1;
  return remember(listed,{batch,order});
}
function rankedModels(groups,query){
  const found=picker.rankedModels(groups,query);
  // One upstream test deliberately wraps info in a counting getter.
  const state=seen.get(groups)??signatures.get(signature(groups));
  assert.ok(state);
  queries.push({...state,query,grouped:found===undefined,keys:found?.map(m=>m.key)??[]});
  return found;
}
function filtered(rows,query){
  const found=search.filtered(rows,query);
  filters.push({rows:data(rows),query:query??'',groups:ids(found),
    keys:found.flatMap(g=>g.models.map(m=>g.provider+'\n'+m.model))});
  return found;
}
function modelSearch(models,providerName){
  const engine=search.modelSearch(models,providerName);
  return {filter(query){
    const result=engine.filter(query);
    const rows=[{provider:'local',name:providerName,providerName,models}];
    filters.push({rows:data(rows),query,groups:result.length?['local']:[],keys:result.map(m=>'local\n'+m.model)});
    return result;
  }};
}
const bindings={assert,describe:(_,f)=>f(),it:(name,f)=>{f();cases.push(name);},
  ids:{model:x=>x,thing:x=>x},own:{model:x=>x},ModelProvider:{},
  listedProviders,groupedModels,rankedModels,filtered,modelSearch};
load(part(provider('test/model-list.test'),'const COST ='),'true',bindings);
load(part(provider('test/search.test'),'const model ='),'true',bindings);
assert.equal(cases.length,18);

// Separate accounts can share the same labels and model IDs. Exercise
// normalization, surrogate pairs, query boundaries and stable recency ties.
const sample=[{model:'one',name:'Élan ﬁne'},{model:'two',name:'ΑΘΉΝΑ 𐐀 2.1'},
  {model:'three',name:'模型 𝟚 β'},{model:'shared',name:'Code 12'},{model:'other',name:'Code 12'}];
const rows=['tool','personal','work'].map(provider=>({provider,name:provider+' gateway',
  providerName:'Radius',models:sample}));
const input=listedProviders(rows);
const listed=groupedModels(input,new Map([['personal',1],['work',1]]),'tool');
for(const query of ['éla','fine','Αθηνα','𐐨','模型','2.1','code12','12code','Radius','personal/Co','work 2','🟡','']){
  rankedModels(listed,query);
  filtered(rows,query);
}
fixture('internal/roomsearch/testdata/pi-picker.json',{cases,listings,orders,queries,filters});
console.log(cases.length,'original tests,',listings.length,'listings,',orders.length,
  'group orders,',queries.length,'ranking queries and',filters.length,'filters');
