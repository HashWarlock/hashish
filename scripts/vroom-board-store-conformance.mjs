// Exercise Pi canvas storage over the pinned Chord host, named queries,
// transaction engine and node:sqlite. Only the board-kind fixture is local.
import assert from 'node:assert/strict';
import {DatabaseSync} from 'node:sqlite';
import {createHash} from 'node:crypto';
import {fileURLToPath} from 'node:url';
import {source,evaluate,save} from './lib-pinned-roam.mjs';
import {storeReference} from './vroom-store-reference.mjs';

const chord=await storeReference(process.argv[2],{board:true});
const {defineFacet,local,defineTable,createHost,hostKind,str,lit,union,obj,int,context,
  openStore,sqliteBackend,NodeSqliteDatabase}=chord;
const plugin=name=>source('plugins/canvas/'+name+'.ts');
const boardContract=plugin('contract');
const Caller=union([obj({kind:lit('person'),person:str()}),obj({kind:lit('agent'),session:str()}),obj({kind:lit('server')})]);
const names=['ITEMS_MAX','POINTS_MAX','TEXT_TOTAL_MAX','STROKE_POINTS_MAX','TEXT_MAX','ITEMS_PER_CALL',
  'Item','ItemBody','ItemId','NewItem','ItemChange','ItemStyle','Rect'];
const types=evaluate(boardContract.slice(boardContract.indexOf('export const ITEMS_MAX'),
  boardContract.indexOf('const SKETCHES =')),{...chord,Caller},'{'+names.join(',')+'}');
const {ERASED_MAX,BoardId}=evaluate(boardContract.slice(boardContract.indexOf('export const ERASED_MAX'),
  boardContract.indexOf('export const BoardViewer')),{str},'{ERASED_MAX,BoardId}');
let tick=10;
const {CanvasStore,serveStore}=evaluate(plugin('store'),{...chord,...types,ERASED_MAX,BoardId,Caller,EpochMs:int(),
  epochNow:()=>++tick,messages:{message:key=>key},canvasPlugin:{
    table:(name,spec)=>defineTable('pi.canvas.'+name,spec),
    local:(name,spec)=>local('pi.canvas.'+name,spec)
  }},'{CanvasStore,serveStore}');
const canvasServer=defineFacet(serveStore),Server=hostKind('server');
const digest=ids=>createHash('sha256').update(ids.join('\n')).digest('hex');
const cases=[],plans=[];
let steps=[];
const record=row=>steps.push(row);
const compact=ids=>ids.length>12?{count:ids.length,digest:digest(ids)}:ids;
function pack(row){
  const {id,x,y,w,h,rotation,body,style}=row;
  assert.deepEqual([y,w,h,rotation,style],[0,10,10,0,{color:'ink',stroke:'medium',fill:'none'}]);
  if(body.kind==='pencil'){
    if(body.points.length%2)return [id,x,'odd',body.points];
    assert.ok(body.points.every((v,i)=>v===(i%7)/7));
    return [id,x,'pencil',body.points.length/2];
  }
  if(body.kind==='text'){
    if(body.size===20&&/^a+$/.test(body.text))return [id,x,'fill',body.text.length];
    return [id,x,'text',body.text,body.size];
  }
  assert.equal(body.kind,'rect');
  return [id,x];
}
function observe(store){
  const result={items:{ofBoard:{async page(args,...rest){
    const page=await store.items.ofBoard.page(args,...rest);
    const rows=page.items;
    record({op:'read',board:args.board,rows:rows.length>12?compact(rows.map(x=>x.id)):rows});
    return page;
  }}}};
  for(const op of ['add','change','erase','restore','clear','drop']){
    result[op]=async(args,ctx)=>{
      const step={op,board:args.board};
      if(op==='add'){
        step.author=args.author;
        if(args.items.length>12 && args.items.every((x,i)=>x.id===args.items[0].id[0]+(parseInt(args.items[0].id.slice(1))+i)
          &&JSON.stringify(pack(x).slice(1))===JSON.stringify(pack(args.items[0]).slice(1)))){
          step.range=[args.items.length,...pack(args.items[0])];
        }else step.items=args.items.map(pack);
      }else if(op==='change')step.items=args.changes;
      else if(args.items){
        if(args.items.length>12){
          const [first]=args.items;
          assert.ok(args.items.every((id,i)=>id===first[0]+(Number(first.slice(1))+i)));
          step.range=[args.items.length,first];
        }else step.items=args.items;
      }
      try{
        const reply=await store[op](args,ctx);
        if(Array.isArray(reply))step.answer=compact(reply);
        return reply;
      }catch(e){
        assert.equal(e.code,'invalid');
        step.denied=e.details?.message??e.code;
        throw e;
      }finally{record(step)}
    };
  }
  return result;
}
async function kindServer(){
  const store=await openStore(sqliteBackend(new NodeSqliteDatabase(new DatabaseSync(':memory:'))),context);
  const errors=[];
  const host=createHost({address:Server(),principal:{kind:'server'},store,onError:e=>errors.push(e)});
  await host.load([{name:'pi.canvas',facet:canvasServer}],context);
  return {host:{get:async(...args)=>observe(await host.get(...args))},close:async()=>{
    await host.close(context);
    await store.close(context);
    assert.deepEqual(errors,[]);
  }};
}
async function test(file,overrides){
  const tests=[],before=[],after=[];
  evaluate(plugin('test/'+file).replaceAll('import.meta.url','"file:///fixture/test/store.test.ts"'),{
    ...types,assert,context,ERASED_MAX,canvasServer,CanvasStore,BoardKind:{},fileURLToPath,
    ids:new Proxy({},{get:()=>id=>id}),kindServer,
    refused:(p,code,key)=>assert.rejects(p,e=>e.code===code&&(!key||e.details?.message===key)),
    it:(title,fn)=>tests.push({title,fn}),describe:(_,fn)=>fn(),before:fn=>before.push(fn),after:fn=>after.push(fn),
    ...overrides
  });
  try{
    for(const fn of before)await fn();
    for(const {title,fn} of tests){
      steps=[];
      try{await fn()}catch(e){console.error(title);throw e}
      cases.push({file:file+'.ts',title,steps});
    }
  }finally{for(const fn of after)await fn()}
}
await test('store.test',{});
const helpers=evaluate(source('test/things/plans.ts'),{assert,context,DatabaseSync},'{assertPlans,pages,recorded}');
await test('plans.test',{...chord,...helpers,Server,THINGS:{},RUNTIME:{},Things:{},
  createHost:options=>{
    const host=createHost(options);
    return {get:(kind,...rest)=>kind===CanvasStore?host.get(kind,...rest):{},
      load:(entries,ctx)=>host.load(entries.slice(-1),ctx), close:ctx=>host.close(ctx)};
  },
  makeThing:()=>({thing:'plan'}),thingsStore:()=>({pi:'root'}),
  assertPlans:async(recorded,entries)=>{
    await helpers.assertPlans(recorded,entries);
    for(const [name,reads,index] of entries)plans.push({name,index,pages:reads.length});
  }
});
assert.equal(cases.length,16);
assert.equal(plans.length,2);
save('internal/roomboard/testdata/pi-board-store.json',{cases,plans});
console.log('Pi canvas',cases.length,'callbacks,',cases.flatMap(c=>c.steps).length,'operations,',plans.length,'ordered query plans');
