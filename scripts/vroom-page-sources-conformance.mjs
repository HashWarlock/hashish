// Replay Pi's page source constructors and follow callbacks without a DOM.
// Only the contract registration and the observing host below are synthetic.
import assert from 'node:assert/strict';
import {source,chord,part,load,fixture} from './vroom-provider-fixtures.mjs';

const orderKit=load(part(chord('src/contracts/ordered'),'export type OrderedOptions'),
  '{ordered,sameKey,compareToEnd,endOf,keyOf}',{snapshotSchema:row=>row});
const {ordered,sameKey}=orderKit;
const sameJson=load(chord('src/data/plain-json'),'sameJson');
const sortedSplices=load(part(chord('src/host/sorted-splices'),'export function sortedSplices'),
  'sortedSplices',{sameKey,sameJson});
const schema=properties=>({normal:{type:'object',properties,required:Object.keys(properties)}});
const Rows=load(part(chord('test/host/fixtures/ordered'),'export const Row =','/** The provider:'),'Rows',
  {ordered,obj:schema,str:()=>({type:'string'}),bool:()=>({type:'boolean'})});
const page=name=>source('apps/roam/src/api/v1/testing/page/'+name);
const sameValue=load(part(source('apps/roam/src/things/world-rows'),'export function sameValue','\n}')+'\n}','sameValue');
const classes=load(part(page('sources'),'export class StandInValue'),
  '{StandInValue,StandInRows}',{sameValue,sortedSplices});
const {standInValue,standInRows}=load(part(page('stand-in'),'export function standInValue'),
  '{standInValue,standInRows}',{...classes,standInsPlugin:{local:(name,spec)=>({name,...spec})}});

async function replay(kind,initial,updates){
  const rows=kind==='rows';
  const feed=rows?standInRows('products',Rows,initial):standInValue(initial);
  const current=()=>rows?feed.rows:feed.value;
  const trace=[];
  let detach;
  async function attach(id){
    const ctx={id};
    const observer={advance(event,context){
      assert.equal(ctx,context);
      assert.equal(event.retired,false);
      assert.equal(event.kind,'value');
      trace.push({id,value:event.value,ops:event.ops});
      if(id==='a')detach();
    }};
    const follow=fn=>fn(observer,ctx);
    const binding=await (rows?feed.ordered({ordered:follow}):feed.watch({follow}));
    assert.deepEqual(binding.value,current());
    trace.push({id,value:binding.value,ops:[]});
    return binding.detach;
  }
  const a=await attach('a');
  detach=await attach('b');
  const steps=[];
  for(const [i,input] of updates.entries()){
    if(i===3){a();a();}
    feed.set(input);
    steps.push({input,value:current(),events:trace.splice(0)});
  }
  const c=await attach('c');
  feed.set(initial);
  steps.push({input:initial,value:current(),events:trace.splice(0)});
  c();c();
  assert.deepEqual(steps.map(step=>step.events.map(e=>e.id).join('')),['ab','ab','a','','cc']);
  return {kind,initial,steps};
}
const a={id:'1',name:'API',hidden:false},b={id:'2',name:'Edge',hidden:false};
const cases=[
  await replay('value',{id:1,items:[true,null]},[
    {items:[true,null],id:1},{items:[false,null],id:1},null,['changed'],
  ]),
  await replay('rows',[b,a],[[a,b],[b,{...a,hidden:true}],[],[a]]),
  await replay('rows',[],[[],[b,a],[{...b,name:'API'},a],[{...a,name:'New'}]]),
];

// Read complete snapshots as the V loopback client does. The list's end is
// a position in the sort order, even if the original end row disappears.
const OrderedWindow=load(part(chord('src/host/ordered-window'),'export class OrderedWindow'),
  'OrderedWindow',{...orderKit,chordMetrics:()=>({counter:()=>({add(){}})})});
const c={id:'3',name:'Mobile',hidden:false},d={id:'4',name:'Quality',hidden:true};
const e={id:'5',name:'API',hidden:false};
function windowTrace(first){
  const initial=[d,c,b,a];
  const list=standInRows('products',Rows,initial);
  let served;
  list.serve({serve(contract,factory){served={contract,factory}}});
  assert.equal(served.contract.name,'rows-products');
  const host={
    get(contract,params){
      assert.equal(contract,served.contract);
      assert.deepEqual(params,{});
      return served.factory(params,{ordered:attach=>attach});
    },
    list(name,rows,options){
      assert.equal(name,'products');
      assert.equal(typeof rows,'function');
      return options?{kind:'pages',first:options.first}:{kind:'whole'};
    },
  };
  const pages=list.list(host,'products',first?{first}:undefined);
  const source={get rows(){return list.rows},open:()=>({kind:'rows',rows:list.rows}),close(){}};
  const view=new OrderedWindow(source,{order:Rows.data},pages,{kind:'first'},0,{shown(){}},{telemetry:{}});
  const steps=[];
  function record(action,input=[]){
    if(action==='open')view.open();
    if(action==='more')view.ask();
    if(action==='set'){list.set(input);view.sourceChanged(list.rows,undefined)}
    steps.push({action,input,rows:view.rows,more:view.moreAfter});
  }
  record('open');
  record('set',[b,a,e,c,d]);
  record('set',[d,c,e]);
  record('more');
  record('set',[]);
  record('set',[a,e,b,c,d]);
  record('more');
  record('more');
  record('set',[d,c,b,a,e,{...e,id:'6',hidden:true}]);
  view.close();
  return {first,initial,steps};
}
const windows=[0,1,2,4].map(windowTrace);
fixture('testing/testdata/pi-page-sources.json',{cases,windows});
console.log('Replayed',cases.length,'page sources,',cases.flatMap(c=>c.steps).length,
  'updates and',windows.flatMap(c=>c.steps).length,'window snapshots.');
