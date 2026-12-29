// Run Pi's actual render hook, listener and per-name drain against synthetic
// commits. The driver supplies React's public test inputs, not a live DOM.
import assert from 'node:assert/strict';
import {source,provider,part,load,fixture} from './vroom-provider-fixtures.mjs';

const page=name=>source('apps/roam/src/api/v1/testing/page/'+name);
const world={};
const hooks=load(page('renders'),'{installRenderHook,listen}',{globalThis:world});
hooks.installRenderHook();
const drain=part(page('page-stand-ins'),'rendered: (name) => {','back: (told)');
function begin(){
  const renders=new Map(),stop=hooks.listen(renders);
  return {...load('const observer={'+drain+'};','observer',{renders}),stop};
}
function commit(nodes){
  const stack=[];
  for(const item of nodes){
    let type;
    if(item.kind==='memo')type={$$typeof:Symbol.for('react.memo')};
    else if(item.kind==='component'){
      type=function(){};
      Object.defineProperty(type,'name',{value:item.name});
      if(item.display_name!==undefined)type.displayName=item.display_name;
    }else type='div';
    const node={type,key:item.key??null,flags:item.worked?1:0,child:null,sibling:null,
      alternate:item.previous?{child:item.reused_children?null:{}}:null};
    const parent=stack[item.depth-1];
    if(parent){
      if(parent.child===null)parent.child=node;
      else stack[item.depth].sibling=node;
      if(parent.alternate?.child===null)parent.alternate.child=parent.child;
    }
    stack[item.depth]=node;
    stack.length=item.depth+1;
  }
  world.__REACT_DEVTOOLS_GLOBAL_HOOK__.onCommitFiberRoot(1,{current:stack[0]});
}
const mount=(depth,name,attrs={})=>({depth,kind:'component',name,...attrs});
const root={depth:0,kind:'host'};
const memo=(depth,key)=>({depth,kind:'memo',key});
const keys=values=>values.map(key=>({keyed:key!==null,key:key??''}));
const phases=[];
let observer=begin();
function phase(nodes,names){
  if(nodes.length)commit(nodes);
  phases.push({nodes,reads:names.map(name=>({name,values:keys(observer.rendered(name))}))});
}
phase([root,mount(1,'Row'),mount(1,'Row',{key:''}),mount(1,'Raw',{display_name:'Chip'}),
  mount(1,'Raw',{display_name:'',key:'α'}),memo(1,'outer'),memo(2,'inner'),mount(3,'Row',{key:'ignored'}),
  mount(4,'Row',{key:'child'}),memo(1),mount(2,'Row',{key:'hidden'})],['Row','Row','Raw','']);
assert.deepEqual(phases[0].reads[0].values,keys([null,'','outer','child',null]));
phase([root,mount(1,'Row',{previous:true,worked:true,reused_children:true,key:'kept\nline'}),
  mount(2,'Row',{key:'skipped'}),mount(1,'Chip',{previous:true}),mount(2,'Chip',{key:'new'}),
  mount(1,'Row',{previous:true,worked:false})],['Chip','Row','Chip']);
assert.deepEqual(phases[1].reads[0].values,keys([null,'new']));
let seed=19011;
const next=n=>{seed=(Math.imul(seed,1664525)+1013904223)>>>0;return (seed>>>8)%n;};
const names=['Row','Chip','Panel',''];
for(let step=0;step<48;step++){
  const nodes=[root];
  for(let i=0;i<16;i++){
    const depth=1+next(Math.min(nodes.at(-1).depth+1,6));
    const kind=['component','component','host','memo'][next(4)];
    const node={depth,kind,previous:!!next(2),worked:!!next(2),reused_children:!!next(2)};
    if(next(3))node.key=['','p-a\none','二','a','b'][next(5)];
    if(kind==='component'){
      node.name=names[next(4)];
      if(!next(4))node.display_name=names[next(4)];
    }
    nodes.push(node);
  }
  phase(nodes,[names[next(4)],names[next(4)]]);
}
phase([],names);
observer.stop();
commit([root,mount(1,'Row')]);
assert.deepEqual(observer.rendered('Row'),[]);

// Reproduce the original 30 -> 31 -> 31 -> 41 model list changes with the
// pinned test data and listing. Unchanged catalog rows retain identity.
const test=source('apps/roam/plugins/providers/test/model-picker.stand-ins.test','.tsx');
const body=part(test,'it("renders only the row a change touches','assert.deepEqual(page.errors');
assert.match(body,/page\.rendered\("ModelRow"\), \[.[$]\{alpha\}\\np-a-new.\]/);
const sizes=[...body.matchAll(/assert\.equal\(shownRows\(\), (\d+)/g)].map(m=>+m[1]);
assert.deepEqual(sizes,[30,31,31,41]);
const {alpha,beta,gamma,delta,model,ten,listedOf}=load(
  part(test,'const [alpha,','const Models =')+'\n'+part(test,'const ten =',';'+ '\n')+';\n'+
  part(test,'function listedOf(','/** The picker over'),
  '{alpha,beta,gamma,delta,model,ten,listedOf}');
const {searchWords}=load(part(provider('search'),'export function filtered<'),'{searchWords}');
const {listedProviders}=load(part(provider('model-list'),'export type ListedModel'),'{listedProviders}',{searchWords});
observer=begin();
const screens=[];
let prior,old=new Map();
for(let step=0;step<4;step++){
  const rows=listedOf(step>=2?[alpha,beta,gamma,delta]:[alpha,beta,gamma]).map(({provider,name})=>{
    const models=provider===delta&&step===2?[]:ten(provider);
    if(step>0&&provider===alpha)models.push(model('p-a-new'));
    return {name,provider,providerName:name,models};
  });
  for(const row of rows)row.models=row.models.map(m=>old.get(row.provider+'\n'+m.model)?.info??m);
  prior=listedProviders(rows,prior);
  const listed=prior.flatMap(group=>group.models);
  assert.equal(listed.length,sizes[step]);
  const nodes=[root,mount(1,'ModelPickerView',{previous:!!step,worked:true})];
  for(const m of listed)nodes.push(memo(2,m.key),mount(3,'ModelRow',
    {previous:old.has(m.key),worked:m!==old.get(m.key)}));
  commit(nodes);
  old=new Map(listed.map(item=>[item.key,item]));
  screens.push({rows:rows.map(({name,provider,models})=>({name,provider,provider_name:name,
    models:models.map(({model,name})=>({model,name}))})),size:listed.length,
    drawn:keys(observer.rendered('ModelRow')),view:keys(observer.rendered('ModelPickerView'))});
}
assert.deepEqual(screens[1].drawn,keys([alpha+'\np-a-new']));
assert.deepEqual(screens[2].drawn,[]);
assert.equal(screens[3].drawn.length,10);
observer.stop();
fixture('testing/testdata/pi-page-renders.json',{phases,screens});
console.log(phases.length,'phases,',phases.reduce((a,p)=>a+p.reads.length,0),
 'reads and',screens.map(s=>s.drawn.length+'/'+s.size).join(', '),'model rows drawn');
