// Execute the original tests, key claims, Make checks and tree writes.
// Memory tables, watches, scheduling and the test policy folder are local.
// Only the pinned TypeScript declarations below run in this comparison.
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {readFileSync,writeFileSync} from 'node:fs';
import {source,compile,part,world,tables,revision,mode} from './vroom-people-conformance.mjs';
import {file,invalid,forbidden} from './vroom-workspace-rules.mjs';
import {fixtureBindings,maker} from './vroom-make-adapter.mjs';
import {fixtures,body} from './vroom-creation-rules.mjs';

const root='01940e2a-0000-7000-8000-000000000001';
const messages={message:key=>({key})};
const tick=()=>new Promise(resolve=>setImmediate(resolve));
async function eventually(read,ok,ctx){
  for(let i=0;i<10000;i++){
    ctx?.abortSignal?.throwIfAborted();
    const value=await read();
    if(ok(value))return value;
    await tick();
  }
  throw Error('Pinned test did not settle');
}
const until=(obs,ok,ctx)=>eventually(()=>obs.value,ok,ctx);
const impl=compile([
  part(file('keyed-make'),'export const ANSWER_LIVE'),
  body(file('things-object'),'export function thingIdFor<'),
].join('\n'),{createHash,messages,invalid,until,thingsPlugin:{id:x=>'pi.things.'+x}},
  '{KeyedMakes,ANSWER_LIVE,KEYED_WAITS,thingIdFor,derivedId}');
const {str,obj}=fixtureBindings;
const wire=compile(part(file('workspace'),'const MakeArgs =',';')+';',{KindName:str(),Name:str(),obj,unknown:()=>()=>undefined},'MakeArgs');
const policy=compile([
  body(file('policy-compile'),'function compileMatcher('),
  part(file('policy-compile'),'export function urlParts(','/**\n * Kind `facts`'),
  body(file('policy-compile'),'export function matches('),
  body(file('policy'),'function runsBlock('),body(file('policy'),'export function makeBlock('),
  body(file('policy'),'function declaredAs('),
  part(file('policy'),'export function policyRefusal(','/**\n * A context for an owner'),
  body(file('kept'),'export function keptColumns('),body(file('runs-facts'),'export function judgedOf('),
  'const JUDGED = new WeakMap();',
].join('\n'),{messages,forbidden,SET:1,NOT_KEPT:''},
  '{compileMatcher,makeBlock,policyRefusal,keptColumns,judgedOf,urlParts,matches}');
const methods=part(file('store'),'make: ({ key, kept, ...args }','\n\t\t\tmakeWorkspace:');
const cases=[];
const vectors=[];
const callbacks=['keyed-make','make-policy','make'];
const commits=[177,438,486,550,561,586];
const checkSpace=compile([
  body(file('tree'),'function holdsRefusal('),body(file('tree'),'export function makeWorkspaceRefusal('),
].join('\n'),{Pi:{name:'pi.things.pi'},messages,invalid,mustBeLive:(c,id)=>c.workspaces.get({workspace:id})},'makeWorkspaceRefusal');
const kinds=source('test/things/kinds.ts');
const seed=compile([
  part(kinds,'export const MADE =','\n};')+'\n};',
  'function install(host){',
  part(kinds,'thingServer(host, Seeded, {','thingServer(host, Login,'),
  '}',
].join('\n'),{...fixtureBindings,Seeded:{name:fixtures.Seeded.name,input:obj({text:fixtureBindings.opt(str())}),make:{atLeast:'editor'}},untilAborted:()=>new Promise(()=>{})},'{MADE,install}');
const json=JSON.stringify;
const codeOf=e=>[e.code,e.details?.message?.key].filter(Boolean).join('/');
const names={kind:x=>x,plugin:x=>x,person:x=>x,workspace:x=>x};
const ThingsStore={},Things={},Workspace={};
function layers(input){
  const kinds=new Map();
  for(const [kind,rules] of Object.entries(input.kinds)){
    const prepare=list=>list.map(x=>{
      const entry=policy.compileMatcher({kind:'url',url:x.url},'');
      assert.ok(entry);return entry;
    });
    const deny=prepare(rules.deny??[]).map(matcher=>({by:'admin',matcher}));
    const allow=rules.allow?[{by:'admin',matchers:prepare(rules.allow)}]:[];
    kinds.set(kind,{make:{rule:'all'},deny,allow});
  }
  return {gates:new Map(),locked:new Map(),compiled:{of:info=>kinds.get(info.kind)}};
}
async function run(suite,index){
  const path='test/things/'+suite+'.test.ts',raw=source(path);
  const f=await world(),{tx,rows}=f;
  const registry={kinds:new Map(),hooks:new Map(),faces:new Map()};
  const commit=suite==='make';
  const fixturesUnderTest=maker(f,()=>1700000000000,registry,{...policy,SET:1,
    mustBeLive:(c,workspace)=>{
      const place=c.workspaces.get({workspace});
      if(!place||place.archivedAt)throw invalid('args','absent workspace');
      return place;
    }});
  const tree=new fixturesUnderTest.TreeWrites(tables,f.roleOps);
  let current=layers({kinds:{}}),waits=0;
  const steps=[],tests=[],before=[],after=[],jobs=new Map(),prepared=new Set();
  const record=(op,args,answer=null)=>{
    const row={op,args:json(args),answer:json(answer),refused:false};
    steps.push(row);return row;
  };
  const addSpace=(workspace,kind='test.area',parent=root)=>tx.put('workspaces',{workspace,kind,archivedAt:0,parent:workspace===root?'':parent});
  addSpace(root);
  const reads={workspaces:{get:args=>tx.get('workspaces',args)}};
  let serial=Promise.resolve();
  const spaceKinds=new Map([['test.area',{value:{leaf:false}}],['test.leaf',{value:{leaf:true}}]]);
  const makeStore={
    tree,workspaceKinds:()=>spaceKinds,kinds:()=>registry.kinds,hooks:()=>registry.hooks,
    policy:()=>current,refuseWrite:()=>{},
    pending:{
      begin:({thing})=>{assert.ok(!prepared.has(thing));prepared.add(thing);},
      settled:thing=>prepared.delete(thing),
      commit:()=>{},
      undo:async({thing,kind})=>{prepared.delete(thing);await registry.hooks.get(kind).value.deleted?.(thing);},
    },
    write:(fn,ctx,checks)=>{
      const turn=serial.then(async()=>{
      const saved=['things','places','roles'].map(k=>[k,rows(k)]);
      try{
        const result=await fn(tx);
        const prior=saved.find(([key])=>key==='places')[1];
        const places={index:()=>({get:(workspace,kind)=>new Set(prior.filter(x=>x.workspace===workspace&&x.kind===kind))})};
        checks.structure({reads:{...reads,places}});
        return result;
      }catch(e){
        for(const [k,items] of saved){
          for(const row of rows(k))tx.delete(k,row);
          for(const row of items)tx.put(k,row);
        }
        throw e;
      }
      });
      serial=turn.catch(()=>{});return turn;
    },
  };
  const keyed=new impl.KeyedMakes({
    pi:()=>root,
    runs:[{get value(){return [...jobs.keys()].map(key=>({phase:'running',key}));}}],
    standing:async thing=>{
      const row=rows('places').find(row=>row.thing===thing);
      if(!row)return 'none';
      return tx.get('workspaces',row).archivedAt?'archived':'live';
    },
  });
  const {make}=compile('const store={'+methods+'};',{
    world:{pi:root},keyed,invalid,makeStore,make:fixturesUnderTest.make,restores:{value:{refuseWrite(){}}},
    ANSWER_LIVE:impl.ANSWER_LIVE,
  },'store');
  function remove(row){
    const {thing,kind}=row;
    tx.delete('places',row);tx.delete('things',row);
    assert.ok(!jobs.has(thing));
    const run=registry.hooks.get(kind).value.deleted(thing).finally(()=>jobs.delete(thing));
    jobs.set(thing,run);
  }
  const store={
    workspaces:{children:{page:async()=>({items:[{workspace:root}]})}},
    policyReport:{value:null},
    machineOwner:async()=>({person:f.minted[0]}),
    async make(args,ctx){
      const s=record('make',args);
      try{
        const id=await make(args,ctx);
        s.answer=json(id);
        const notify=registry.hooks.get(args.kind)?.value.made;
        if(notify)await notify({thing:id,input:args.input},ctx);
        return id;
      }catch(e){
        if(!e.code && !ctx.abortSignal?.aborted)throw e;
        s.answer=json(ctx.abortSignal?.aborted?'cancelled':codeOf(e));s.refused=true;throw e;
      }
    },
    async remove(args){
      record('remove',args);remove(tx.get('places',args));
    },
    async makeWorkspace(args){
      try{checkSpace(reads,name=>spaceKinds.get(name)?.value,args);}
      catch(e){record('makeWorkspace',args,codeOf(e)).refused=true;throw e;}
      const id=f.mint();addSpace(id,args.kind,args.workspace);record('makeWorkspace',args,id);return id;
    },
    async setArchived(args){
      record('setArchived',args);tx.update('workspaces',args,{archivedAt:args.archived?1:0});
    },
    async move(args){
      record('move',args);
      const row=tx.get('places',{thing:args.thing,workspace:args.from});
      tx.delete('places',row);tx.put('places',{...row,workspace:args.workspace});
    },
    async removeWorkspace(args){
      record('removeWorkspace',args);
      for(const row of rows('places'))if(row.workspace===args.workspace)remove(row);
      tx.delete('workspaces',args);
    },
    async judgedRow(args){
      const value=policy.judgedOf(tx.get('things',args));
      record('judgedRow',args,value);
      return value;
    },
  };
  const here={async makeThing(args){
    assert.ok(wire(args));
    record('wire',args,'invalid').refused=true;throw invalid('args','unknown workspace argument');
  }};
  const get=async name=>name===Workspace?here:store;
  const context={get,telemetry:{metrics:{counter:key=>{
    assert.equal(key,impl.KEYED_WAITS);
    return {add:n=>{waits+=n;}};
  }}}};
  const w={host:{get,root:(fn,ctx)=>fn(ctx)},rows,runs:()=>jobs.size,count:()=>waits,close:async()=>{},
    reload:async()=>{seed.install(registry);record('reload',{});}};
  const installSingle=(host,info,hook)=>{
    const entry={...info,input:info.input??obj({}),make:{atLeast:'editor'}};
    fixtureBindings.thingServer(host,entry,hook);
    host.kinds.get(info.name).value.override=true;
  };
  const check=(a,b,c)=>{assert.deepEqual(a,b,c);};
  const env={...fixtureBindings,context,defineFacet:x=>x,ids:names,NO_PARENT:'',TestArea:fixtures.TestArea,
    describe:(_,fn)=>fn(),it:(title,fn)=>tests.push({title,fn}),beforeEach:fn=>before.push(fn),afterEach:fn=>after.push(fn),
    assert:{equal:assert.equal,deepEqual:check,rejects:assert.rejects,match:assert.match},
    viewer:'viewer',Workspace,ThingsStore,Things,KEYED_WAITS:impl.KEYED_WAITS,until,eventually,within:()=>context,
    isChordError:(e,code)=>!!e.code&&(!code||code===e.code),
    world:async(_,facets=[])=>{
      if(commit){seed.install(registry);installSingle(registry,fixtures.Defaults,{});}
      for(const x of facets)x.facet(registry);
      for(const {value} of registry.kinds.values())value.policy={kind:value.name};
      return w;
    },
    uuidv7:()=>f.mint(),int:()=>x=>Number.isSafeInteger(x)?undefined:'integer',method:()=>({}),
    union:list=>v=>list.some(check=>check(v)===undefined)?undefined:'union',nul:()=>v=>v===null?undefined:'null',
    derivedId:(pi,kind,key)=>{
      const id=impl.derivedId(pi,kind,key);
      record('derive',{pi,kind,key},id);return id;
    },
    thingIdFor:(pi,kind,key)=>{
      const id=impl.thingIdFor(pi,kind,key);
      record('derive',{pi,kind:kind.name,key},id);return id;
    },
    withCancel:parent=>{
      const c=new AbortController();
      return {context:{...parent,abortSignal:c.signal},cancel:()=>{record('cancel',{});c.abort();}};
    },
    // Stand in for the private policy directory. The original tests
    // write each complete JSON snapshot and await a newer generation.
    realpath:x=>x,mkdtemp:()=>'/fixture',tmpdir:()=>'/fixture',join:(...names)=>names.join('/'),rm:async()=>{},
    writeFile:async(path,raw)=>{
      assert.equal(path,'/fixture/pi.json');
      const doc=JSON.parse(raw);
      current=layers(doc);record('install',doc);
      store.policyReport.value={generation:(store.policyReport.value?.generation??0)+1};
    },
  };
  const kept=suite==='keyed-make';
  let hooks;
  if(commit){
    const lines=raw.split('\n');
    const callbacks=commits.map(start=>{
      const end=lines.indexOf('\t});',start);
      assert.ok(end>start && lines[start-1].startsWith('\tit("'));
      return lines.slice(start-1,end+1).join('\n');
    });
    compile([
      part(raw,'const testNames =','/** A workspace kind another plugin'),
      part(raw,'let w: TestWorld;','describe("the ids a make gives"'),...callbacks,
    ].join('\n'),{...env,...fixtures,MADE:seed.MADE,SPACES_PLUGIN:'spaces',PROBE:{facet(){}},
      hooks:{get value(){return registry.hooks;}},thingServer:installSingle},'null');
    hooks=seed.MADE;
  }else hooks=compile(part(raw,'const testNames ='),env,kept?'KEPT':'SEEN');
  assert.equal(tests.length,commit?commits.length:kept?11:4);
  const {title,fn}=tests[index];
  const line=raw.split('\n').findIndex(s=>s.includes('it("'+title+'"'))+1;
  assert.ok(line);
  try{
    for(const start of before)await start();
    await fn({after:cb=>after.push(cb)});
    for(const stop of after)await stop();
  }catch(e){console.error(path,line,title);throw e;}
  assert.equal(prepared.size,0);assert.equal(jobs.size,0);
  const state=commit?{making:hooks.making.length,made:hooks.made.length,deleted:hooks.deleted.length,
    items:rows('things').length,places:rows('places').length}:kept?{events:hooks.events,data:Object.fromEntries(hooks.data)}:hooks;
  cases.push({file:path,title,line,steps,state:json(state),waited:waits>0});
}
for(const [i,suite] of callbacks.entries()) for(let n=0;n<[11,4,commits.length][i];n++)await run(suite,n);
for(const pi of [root,'6ba7b810-9dad-11d1-80b4-00c04fd430c8']){
  for(const kind of ['test.kept','test.other']){
    for(const key of ['models','Models','','one\ntwo','✓','café','cafe\u0301','🚀']){
      vectors.push({pi,kind,key,id:impl.derivedId(pi,kind,key)});
    }
  }
}
const out=new URL('../hashish/testing/testdata/server_make.json',import.meta.url);
const data=JSON.stringify({revision,root,cases,vectors},null,2)+'\n';
if(mode==='--write')writeFileSync(out,data);
else assert.ok(readFileSync(out,'utf8')===data,'Server creation fixture changed');
for(const suite of callbacks){
  const group=cases.filter(c=>c.file.endsWith('/'+suite+'.test.ts'));
  const steps=group.flatMap(c=>c.steps);
  console.log(suite,group.length,'callbacks',steps.length,'steps',steps.filter(s=>s.refused).length,'refusals');
}
console.log('UUIDv5 vectors',vectors.length,'archive sweeps',cases[8].steps.filter(s=>s.op==='removeWorkspace').length);

// Compare the pinned URL matcher with an independent V parser. Include
// shared prefixes, complete segments, significant escapes and port changes.
const prefixes=[
  'https://a.test/', 'https://A.test:443/docs', 'https://a.test/docs/',
  'https://a.test/docs/api', 'https://a.test/docs/%7Euser', 'https://a.test/docs/a%2Fb',
  'https://a.test/docs//', 'https://a.test:80/docs', 'http://a.test:80/', 'http://a.test:443/docs',
  'https://b.test/', 'https://a.test/docs/a%3Ab',
];
const urls=[];
for(const origin of ['https://a.test','https://A.TEST:443','https://a.test:80','http://a.test',
  'http://a.test:443','https://b.test','https://a.test.evil.test','https://a.test:8443']){
  for(const path of ['','/','/docs','/docs/','/docs2','/Docs','/docs//ref','/docs/api','/docs/api/users',
    '/docs/%61pi','/docs/%7euser','/docs/~user/home','/docs/a%2fb','/docs/a/b','/docs/a%3Ab','/docs/a:b']){
    urls.push(origin+path);
  }
}
const matrix=prefixes.map(prefix=>{
  const cmp=policy.compileMatcher({kind:'url',url:prefix},'');
  return urls.map(url=>Number(policy.matches(cmp,{kind:'url',url},policy.urlParts(url)))).join('');
});
const decisions=[];
for(let limit=0;limit<5;limit++)for(let bits=0;bits<16;bits++){
  const has=n=>Boolean(bits&(1<<n));
  const layer={kind:'test.made-server'};
  const target={kind:'url',url:'https://a.test/docs/api'};
  const spec={deny:has(1)?[{url:prefixes[1]}]:[],...(has(2)?{allow:[{url:prefixes[has(3)?2:10]}]}:{})};
  const state=layers({kinds:{[layer.kind]:spec}});
  const p=state.compiled.of(layer);
  if(limit===1)p.invalid={by:'admin'};
  if(limit===2)p.make={rule:'none',by:'admin'};
  if(limit===3)p.make={rule:'listed',by:'admin'};
  if(limit===4)state.locked.set(layer.kind,{by:'admin'});
  const reason=policy.makeBlock(state,layer,'new',target,null,has(0)?'server':'wire');
  decisions.push(reason?codeOf(policy.policyRefusal(layer.kind,reason)):'');
}
const urlFile=new URL('../hashish/testing/testdata/server_urls.json',import.meta.url);
const comparison=json({prefixes,urls,matrix,decisions})+'\n';
if(mode==='--write')writeFileSync(urlFile,JSON.stringify(JSON.parse(comparison),null,2)+'\n');
else assert.equal(json(JSON.parse(readFileSync(urlFile,'utf8')))+'\n',comparison);
console.log('URL matrix',urls.length*prefixes.length,'matches',matrix.join('').split('1').length-1,'policy cases',decisions.length);
