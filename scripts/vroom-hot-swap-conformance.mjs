// Execute the pinned probe, including prepare, firstLoad, walk, adoption,
// collection decisions and cleanup. Storage, clocks, hosts and heap readings
// are in-memory adapters. The V suite uses native weak references instead.
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {source,part,load,fixture} from './vroom-provider-fixtures.mjs';

const probe=source('apps/roam/src/api/v1/testing/hot-swap/probe');
const code=part(probe,'export type HotSwapLane','async function openWorld(')+
  part(probe,'async function walk(','async function makeWorld(')+part(probe,'type Outcome =');
const kinds=['server','worker','web'];
const facets=plugins=>plugins.flatMap(plugin=>kinds.map(kind=>({plugin,kind,path:plugin+'/'+kind})));
const definitions=[
  {lane:'together'}, {lane:'idle'}, {lane:'alone',applies:2},
  {lane:'alone',alone:['catalog'],applies:2}, {lane:'idle',remove:['catalog'],applies:2},
  {lane:'together',fail:'web'}, {lane:'idle',fail:'server'}, {lane:'together',fail:'worker'},
  {lane:'idle',leak:true,plugins:['catalog']},
  {lane:'idle',applies:0}, {lane:'alone',applies:1}, {lane:'alone',alone:[]},
  {lane:'alone',alone:['missing']}, {lane:'idle',remove:['unknown']},
  {lane:'idle',remove:['catalog','board']}, {lane:'idle',plugins:[]},
  {lane:'idle',lost:true}, {lane:'idle',document:true}, {lane:'together',first:true},
];
async function compare(options,bundled){
  const plugins=options.plugins??['catalog','board'];
  const files=bundled??facets(plugins), written=new Map(), current=new Map(), removed=new Set(),roots=new Set();
  const tokens=[],steps=[];
  let ticks=0,applies=0,actions=0,release=0,heard=0,problem=[];
  const take=kind=>tokens.filter(t=>t.kind===kind);
  const world=async (_,setup)=>{
    const page={browser:{evaluate:()=>!options.document||applies===0},server:{
      errors:[],apply(){
        ticks+=6000;
        applies++;
        const reports=[];
        problem=[];
        for(const kind of kinds){
          const host=kind==='worker'?'session':kind;
          const failed=[];
          const advance=(key,token)=>{
            const previous=current.get(key);
            if(previous&&!options.leak)previous.alive=false;
            if(token)current.set(key,token);
            else current.delete(key);
          };
          for(const [key,token] of current){
            if(token.kind===kind&&removed.has(token.plugin))advance(key);
          }
          for(const [key,t] of written){
            if(t.kind!==kind)continue;
            if(options.fail===kind&&t.gen===1&&t.plugin==='catalog'){
              failed.push({plugin:t.plugin,error:'setup'});
              if(kind==='web')problem.push({kind:'plugins',failed});
              t.alive=false;
            }else advance(key,t);
          }
          reports.push({name:kind==='worker'?'workers':kind,hosts:[{host,kind:'reloaded',
            report:{plugins:{changed:[]},failed}}]});
        }
        written.clear();heard++;
        return {steps:reports};
      },
    }};
    const heap={get heard(){return heard},failures:()=>problem};
    setup.state.connect(kinds.map(kind=>({
      name:kind==='web'?'page':kind,kind,peek:()=>take(kind),
      tokens:()=>take(kind).map(t=>options.lost&&t.gen===1&&t.kind==='web'?{...t,alive:false}:t),
      snapshot:()=>{},
    })),'session');
    await setup.state.firstLoad(page,heap);
    return {page,heap,tour:{}};
  };
  const {hotSwapRun}=load(code,'{hotSwapRun}',{
    FACET_KINDS:kinds,randomUUID:()=> 'run',tmpdir:()=>'/fixture',join:(...p)=>p.join('/'),
    mkdtemp:p=>{roots.add(p);return p},realpath:p=>p,removeTree:p=>roots.delete(p),
    copyBuiltIns:()=>{roots.add('/bundled');return '/bundled'},
    copyPlugins:()=>bundled?[]:plugins,discover:root=>({
      facets:bundled&&root!=='/bundled'?[]:files,
      folders:new Map(plugins.map(p=>[p,[p]])),
    }),
    markGeneration:(entries,gen,run)=>{
      for(const {plugin,kind,path} of entries){
        const t={plugin,kind,gen,run,alive:!(options.first&&kind==='server'&&gen===0)};
        tokens.push(t);
        if(gen===0)current.set(path,t);else written.set(path,t);
      }
    },
    rm:p=>removed.add(p.split('/').at(-1)),releaseTokens:()=>{release++},
    openWorld:world,idle:()=>{},tour:()=>{actions++;return ['catalog']},
    performance:{now:()=>ticks},nextTurn:()=>{throw Error('unexpected wait')},
    readHeapSnapshot:()=>({}),nodesByStringProperty:()=>new Map(),tokenName:()=>'',retainingPaths:()=>[],
  });
  const spec={plugins,lane:options.lane,applies:options.applies??3,subset:options.alone!==undefined,
    alone:options.alone??[],remove:options.remove??[],fail:options.fail??'',leak:!!options.leak,
    lost:!!options.lost,document:!!options.document,first:!!options.first};
  let report;
  try{
    report=await hotSwapRun({...options,plugins,afterStep:(_,name)=>{if(name!=='first load')steps.push(name)}},{});
  }catch(e){
    assert.match(e.message,/^hotSwapProbe:/);
    assert.equal(roots.size,0);
    return {spec,refused:true};
  }
  assert.equal(roots.size,0);
  assert.equal(release,1);
  assert.equal(actions,report.toured.length);
  return {spec,refused:false,marked:report.marked,steps,tours:actions,
    failures:report.applyFailures.map(text=>text.replace(/: setup$/,'')),
    retained:report.retained.map(t=>t.step+': '+t.host+' '+t.plugin+'/'+t.kind+'#'+t.gen).sort()};
}
const cases=[];
for(const input of definitions)cases.push(await compare(input));
assert.equal(cases.filter(c=>!c.refused).length,9);
assert.equal(cases[8].retained.length,9);
assert.equal(cases[5].failures.length,1);
// The pinned manifest comparison validates each facet against its Git
// entry. Use Chord's folder names for the probe, including the alone lane.
const catalog=JSON.parse(readFileSync(new URL('../hashish/internal/roomplugins/catalog.json',import.meta.url)));
const plugins=catalog.plugins.map(p=>p.name.slice(3));
const bundled=catalog.plugins.flatMap(({name,facets})=>facets.map(kind=>({
  plugin:name.slice(3),kind,path:name+'/'+kind,
})));
assert.equal(plugins.length,44);
assert.equal(bundled.length,109);
const lanes=[];
for(const lane of ['together','idle','alone']){
  const answer=await compare({lane,builtIns:'marked',plugins,applies:lane==='alone'?2:3},bundled);
  assert.equal(answer.refused,false);
  assert.deepEqual(answer.failures,[]);
  assert.deepEqual(answer.retained,[]);
  assert.deepEqual(answer.marked,bundled.map(f=>f.plugin+'/'+f.kind));
  lanes.push({lane,applies:answer.spec.applies,steps:answer.steps,tours:answer.tours});
}
fixture('testing/testdata/pi-hot-swap.json',{cases,lanes});
console.log('Bundled schedules',bundled.length,'facets,',lanes.flatMap(l=>l.steps).length,'applies');
console.log('Pinned hot swap probe',cases.length,'cases,',cases.filter(c=>c.refused).length,
  'stops,',cases.flatMap(c=>c.steps??[]).length,'applies.');
