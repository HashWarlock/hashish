// The pinned catalog, memo, declarations and registration change handler
// drive one subscribed view. In-memory tables stand in for the test host.
import assert from 'node:assert/strict';
import {readFileSync,writeFileSync} from 'node:fs';
import {compile,source,part,revision,mode,world} from './vroom-people-conformance.mjs';
import {file,api as pi} from './vroom-workspace-rules.mjs';

const lines=source('test/things/workspace-object.test.ts').split('\n');
const section=(a,b)=>lines.slice(a-1,b).join('\n')+'\n';
const body=(s,marker)=>part(s,marker,'\n}\n')+'\n}';
const method=(s,marker)=>part(s,'\t'+marker,'\n\t}')+'\n\t}';
const kinds=source('test/things/kinds.ts'),access=file('access-rules'),rungs=file('rungs');
const nameOf=(name,opts)=>({name:'test.'+name,...opts});
const identity=x=>x,ids={plugin:identity,view:identity};
const sourceCode=[
  part(rungs,'export const RUNGS =',';')+';',
  body(rungs,'export function reaches('),body(rungs,'function rankOf('),
  body(file('kind'),'export function makeOf('),body(file('declaration'),'export function covers('),
  part(file('makes'),'export function mayMake('),body(access,'function sameSet('),
  part(kinds,'export const Board =','/** The board\'s declared plugin'),
  part(kinds,'export const TestLeaf =','/** The chained kind'),
  part(kinds,'export const SPACES_PLUGIN =','/** The workspace tests\' kinds\' plugin'),
  section(99,113),
  'class Index { #s; constructor(s){this.#s=s;this.reads=s.reads;} read(at,role,memo){return this.#makes(at,TestArea.name,role,"people",memo);}',
  method(access,'#makes(workspace:'),'}',
  'class Registry { #makeCatalog; #catalog; #views; #lists=[]; #pulses={askAll(){}}; views={redeclaredFor(){},redeclared(){}};',
  'constructor(make,ask){this.#makeCatalog=make;this.#catalog=make();this.#views=[ask];}',
  '#ask(f){f()} #askList(){} #rolePlacesRecataloged(){}',
  method(file('world'),'catalogChanged(summaries:'),'}',
].join('\n');
const no=()=>{};
const definitions=compile(sourceCode,{
  partyRungsOf:pi.partyRungsOf,WORLD_MAKES:'world-makes',testNames:{workspace:nameOf,thing:nameOf},
  viewer:'viewer',editor:'editor',participant:'participant',admin:'admin',label:identity,
  ids,method:no,obj:no,str:no,opt:no,bool:no,defineFacet:identity,
  workspaceServer:(host,kind,hooks)=>host.workspaces.set(kind.name,{value:kind,hooks}),
  thingServer:(host,kind,hooks)=>host.items.set(kind.name,{value:kind,hooks}),
},'{Index,Registry,Board,TestSession,TestArea,Extra,SPACES_PLUGIN,EXTRA_PLUGIN,spacesFacet,spacesFacetOf,extraFacetOf,mayMake,catalogOf,makeOf}');
const {Index,Registry,Board,SPACES_PLUGIN,EXTRA_PLUGIN,spacesFacet,catalogOf,makeOf}=definitions;
const callbacksSource=section(116,145)+section(1126,1187);
const clean=()=>({items:new Map(),workspaces:new Map()});
const cases=[];
async function run(index){
  const f=await world(),{tx,rows,record,store}=f;
  const plugins=new Map(),hooks=new Map();
  let computations=0,asks=0,menu,catalog,registry;
  const install=(key,facet)=>{
    const host=clean();facet(host);
    plugins.set(key,host);
    hooks.clear();
    const things=new Map(),spaces=new Map();
    const add=(map,value)=>map.set(value.name,{value:{...value,make:makeOf(value.make,value.name),
      for:Object.fromEntries(Object.entries(value.ticks??{}).map(([k,t])=>[k,t.for??'all'])),policy:{kind:value.name}}});
    add(things,Board);add(things,pi.Guard);
    for(const plugin of plugins.values()){
      for(const {value} of plugin.items.values())add(things,value);
      for(const {value,hooks:methods} of plugin.workspaces.values()){
        add(spaces,value);hooks.set(value.name,{value:methods});
      }
    }
    catalog=catalogOf(things,spaces,{gates:new Map(),locked:new Map(),compiled:{of:no}});
  };
  install(SPACES_PLUGIN,spacesFacet);
  const indexer=new Index({catalog:()=>catalog,reads:{places:{index:()=>({get:(workspace,kind)=>
    new Set(rows('places').filter(t=>t.workspace===workspace&&tx.get('things',{thing:t.thing}).kind===kind))})}},
    context:{telemetry:{metrics:{counter:()=>({add:n=>computations+=n})}}}});
  store.makeWorkspace=async args=>{
    const workspace=f.mint();tx.put('workspaces',{workspace,kind:args.kind,name:args.name,parent:args.workspace});
    return record('makeWorkspace',args,workspace);
  };
  store.make=async args=>{
    const thing=f.mint();tx.put('things',{thing,kind:args.kind,name:args.name});
    tx.put('places',{thing,workspace:args.workspace});
    return record('make',args,thing);
  };
  store.workspaces={children:{page:async()=>({items:[{workspace:'pi'}]})}};
  const holding=async({person},workspace,fn)=>{
    const memo={},party={own:pi.partyKey({kind:'person',person}),groups:[]};
    const grants={row:(at,partyKey)=>tx.get('roles',{at,partyKey}),elevated:()=>false};
    menu=()=>indexer.read(workspace,pi.roleAt(party,[{at:workspace,private:false},{at:'pi',private:false}],grants).role,memo);
    registry=new Registry(()=>catalog,()=>{asks++;menu();});
    record('hold',{person,workspace},menu());
    await fn({makes:{get value(){return record('choices',{},menu());}}},{});
  };
  const w={close:no,host:{get:async()=>store,registry:async()=>({value:hooks})},
    count:what=>{menu();return record('count',{what},what==='world-asks'?asks:computations);},
    reload:async(plugin,_,facet)=>{
      const name=plugin===SPACES_PLUGIN?'test.session':'test.extra';
      const previous=hooks.get(name)?.value;
      install(plugin,facet);registry?.catalogChanged([]);
      const next=hooks.get(name)?.value;
      assert.notEqual(next,previous);
      record('bind',{name,installed:!!next,hook:name==='test.extra'&&!!next?.making});
    }};
  const callbacks=[];
  compile(callbacksSource,{...definitions,w,store,pi:'pi',context:{},assert,holding,within:identity,
    world:async(_,extra)=>{for(const {name,facet} of extra){assert.equal(name,EXTRA_PLUGIN);await w.reload(name,{},facet);}return w;},
    until:async(observable,ok)=>assert.ok(ok(observable.value)),thingsPlugin:{id:identity},KindHooks:{},ThingsStore:{},NO_PARENT:'',
    BY:{kind:'plugin',plugin:'test.maker'},describe:(_,fn)=>fn(),it:(title,fn)=>callbacks.push({title,fn})},'null');
  assert.equal(callbacks.length,3);
  const {title,fn}=callbacks[index];
  const line=lines.findIndex(x=>x.includes('it("'+title+'"'))+1;
  assert.equal(line,[1127,1150,1162][index]);
  try{await fn();}catch(e){console.error(line,title);throw e;}
  cases.push({line,title,minted:f.minted,steps:f.steps});
}
for(let i=0;i<3;i++)await run(i);
const out=new URL('../hashish/testing/testdata/workspace_creation.json',import.meta.url);
const expected=JSON.stringify({revision,cases},null,2)+'\n';
if(mode==='--write')writeFileSync(out,expected);
else assert.ok(readFileSync(out,'utf8')===expected,'Creation menu reference differs');
const steps=cases.flatMap(c=>c.steps);
console.log('Workspace creation |',cases.length,'original callbacks,',steps.length,'steps,',steps.filter(s=>s.refused).length,'refusals');
