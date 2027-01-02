// Execute Pi's TestThings facade and Share actions against recorded stores.
// No checkout code outside these pinned declarations is loaded.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo,mode]=process.argv.slice(2);
assert.ok(repo && process.argv.length===4 && ['--write','--check'].includes(mode));
const {revision}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.equal(revision,'24110871cb139a4a4cfb77fcec32cc6ceb147708');
const source=name=>execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',
  revision+':apps/roam/'+name],{encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}});
const things=source('src/api/v1/testing/things-store.ts');
const contract=source('src/things/contract.ts');
const share=source('plugins/things/share.ts');
const js=stripTypeScriptTypes([
  contract.slice(contract.indexOf('export const AGENT_KEY_PREFIX'),contract.indexOf('/** The beginning of a thing\'s item key.')),
  things.slice(things.indexOf('const facades =')),
  share.replace(/^import [^\n]+$/gm,''),
].join('\n').replace(/^export /gm,''));
assert.doesNotMatch(js,/\bimport\s*[('"]|^\s*import\s/m);
const types={};
const pi=Function('ThingsStore','"use strict";\n'+js+
  '\nreturn {thingsStore,write,roleParts,labelsOf,targetOf};')(types);
const data={revision,calls:[],reads:[],shares:[],opens:0,releases:0};
const ctx={},seen=[];
const store={
  async pi(args,c){ assert.equal(c,ctx); if(data.opens===1) throw Error('read failed'); return 'billing'; },
  release(){ data.releases++; },
  madePending:[{id:'pending'}],
};
const host={async get(ty,args,c){
  assert.equal(ty,types); assert.equal(c,ctx); assert.deepEqual(args,{});
  data.opens++; return store;
}};
const json=JSON.stringify;
const methods=[...things.matchAll(/readonly (\w+): StoreCall<"\1">/g)].map(m=>m[1]);
assert.equal(methods.length,32);
for(const method of methods) store[method]=async (args,c)=>{
  assert.equal(c,ctx); seen.push({method,args:json(args)});return {received:args.n};
};
const queries=[...things.matchAll(/store\.(\w+)\.(\w+)\.page\(/g)];
assert.equal(queries.length,16);
for(const [,table,key] of queries) (store[table]??={})[key]={page:async(args,limit,c,opts)=>{
  assert.equal(c,ctx);
  const after=opts?.after??'';
  seen.push({method:table+'.'+key,args:json(args),limit,after});
  if(limit===1) return {items:Object.values(args).includes('absent')?[]:[{n:1}]};
  assert.equal(limit,100);
  return after?{items:[{n:3}]}:{items:[{n:1},{n:2}],next:'next-page'};
}};
await assert.rejects(pi.thingsStore(host,ctx),/read failed/);
const pending=pi.thingsStore(host,ctx);
assert.equal(pending,pi.thingsStore(host,ctx));
const bound=await pending;
assert.equal(bound.pi,'billing');
assert.equal(bound,await pi.thingsStore(host,ctx));
assert.deepEqual([data.opens,data.releases],[2,1]);
assert.deepEqual(bound.madePending,[{id:'pending'}]);
for(const [n,method] of methods.entries()){
  const args={n}; const answer=await bound[method](args,ctx);
  assert.deepEqual(seen.splice(0),[{method,args:json(args)}]);
  data.calls.push({method,args:json(args),answer:json(answer)});
}
const people=[{kind:'person',person:'pat'},{kind:'group',group:'review'},{kind:'agent',session:'review-task'}];
const sources=[people[0],people[2],{kind:'manual'},{kind:'thing',thing:'tool'},
  {kind:'system',as:'owner'},{kind:'invite',invite:'invite-id'},{kind:'plugin',plugin:'demo.sync'},
  {kind:'plugin',plugin:'demo.sync',name:'roster/north'}];
async function read(name,args){
  const rows=await bound[name](...Object.values(args),ctx);
  const ns=rows===undefined?[]:Array.isArray(rows)?rows.map(x=>x.n):[rows.n];
  data.reads.push({name,keys:json(args),steps:seen.splice(0),ns});
}
for(const [name,key] of Object.entries({thing:'thing',workspace:'workspace',placeOf:'thing',person:'person',group:'group',
    children:'parent',placesIn:'workspace',rolesAt:'at',elevationsAt:'at',switchesIn:'workspace',
    groupsOf:'person',membersOf:'group'})) await read(name,{[key]:'entry'});
await read('thing',{thing:'absent'});
await read('persons',{});
for(const by of sources) await read('madeBy',{by,kind:'demo.item'});
for(const party of people) for(const name of ['rolesOf','elevationsOf']) await read(name,{party});
assert.equal(new Set(data.reads.map(run=>run.name)).size,16);
const roles=pi.labelsOf({people:[{name:'publish',label:'Publish'}],agents:[{name:'audit',label:'Audit'}]});
const sender=Object.fromEntries(['setRole','setRoleExtra','unsetRole'].map(method=>
  [method,async(args,c)=>{ assert.equal(c,ctx);return {method,args:json(args)}; }]));
for(const party of people) for(const thing of [undefined,'record']) {
  const row={party,extras:['audit','custom']};
  for(const choice of [{kind:'rung',role:'participant'},{kind:'extra',role:'audit'},
    {kind:'extra',role:'publish'},{kind:'inherit'},{kind:'remove'}]){
    const write=await pi.write(sender,row,choice,thing,ctx);
    data.shares.push({party:json(party),extras:row.extras,choice:{...choice,role:choice.role??'',thing:thing??''},
      target:json(pi.targetOf(party,'billing'))??'',parts:pi.roleParts(row,roles,'Editor',s=>s),...write});
  }
}
assert.equal(data.shares.length,30);

// Keep all four callbacks in Pi's Share table. Record the order inputs
// before sorting and the arguments delivered to its write methods.
{
  const load=(code,deps,result)=>{
    const body=stripTypeScriptTypes(code.replace(/^import [^\n]+$/gm,'').replace(/^export /gm,''));
    assert.doesNotMatch(body,/\bimport\s*[('"]|^\s*import\s/m);
    return Function(...Object.keys(deps),'"use strict";\n'+body+'\nreturn '+result)(...Object.values(deps));
  };
  const rungs=source('src/things/rungs.ts').match(/^export const RUNGS = .*;$/m)[0];
  const ordering=load([rungs,source('src/things/fold.ts'),source('plugins/things/share-order.ts')].join('\n'),
    {},'{shareOrder,hereFirst,isHere}');
  const tests=[];
  let made=[],present=new Set();
  data.orders=[];
  data.choices=[];
  const record=(rows,here)=>{
    const answer=[...rows].sort(ordering.hereFirst(here)).map(r=>r.partyKey);
    data.orders.push({rows:rows.map(({partyKey:party_key,name,role,owner,unnamed})=>
      ({party_key,name,role,owner,unnamed})),here:[...here],answer});
  };
  const suite=source('plugins/things/test/share-rules.test.ts').replace('function row(','function makeRow(');
  load(suite+'\nfunction row(...args){const r=makeRow(...args);made.push(r);return r;}',{
    assert,context:ctx,ids:{person:id=>id,thing:id=>id},describe:(_,run)=>run(),it:(name,run)=>tests.push({name,run}),
    ...ordering,hereFirst:here=>{present=here;return ordering.hereFirst(here);},made,
    async write(store,shown,choice,thing,context){
      const calls=Object.fromEntries(Object.keys(store).map(method=>[method,async(args,c)=>{
        assert.equal(c,ctx);
        data.choices.push({party:json(shown.party),extras:shown.extras,choice:{...choice,thing},method,args:json(args)});
        return store[method](args,c);
      }]));
      return pi.write(calls,shown,choice,thing,context);
    }
  },'null');
  assert.equal(tests.length,4);
  for(const test of tests){
    made.length=0;
    present=new Set();
    const before=data.choices.length;
    await test.run();
    if(data.choices.length===before)record(made,present);
  }
  assert.equal(data.orders.length,3);
  assert.equal(data.choices.length,5);
  const entries=[
    ['person','a','Åda'],['person','b','Ada'],['group','b','A-da'],['agent','x','',true],
    ['person','y','🚪'],['person','z','\uE000'],['person','f','Ｆoo'],['person','e','foo'],
    ['person','k','ΟΔΟΣ'],['person','j','οδος'],['person','i','Zoë'],['person','h','Zoe\u0308'],
  ].map(([kind,id,name,unnamed=false])=>({partyKey:kind+'/'+id,party:{kind,[kind]:id},name,
    owner:false,role:'participant',unnamed}));
  record(entries,new Set());
  record(entries.toReversed(),new Set(['x','b','z']));
  record(entries.map((r,i)=>({...r,owner:i===1,role:['admin','viewer','none','editor'][i%4]})),new Set(['i','e']));
  console.log('Pi Share',tests.length,'original tests,',data.orders.length,'orders and',data.choices.length,'writes.');
}


// Keep the real Place contract, server hook, worker declaration and
// execution. The host, schema constructors and write target are local.
const placeCode=['contract','server','worker'].map((part,i)=>{
  const raw=source('src/api/v1/testing/places/'+part+'.ts');
  const compiled=stripTypeScriptTypes(raw.replace(/^import [\s\S]*? from "[^"]+";/gm,'')
    .replace('export const Place','const Place')
    .replace('export default defineFacet','const entry'+i+' = defineFacet'));
  assert.doesNotMatch(compiled,/\bimport\s*[('"]|^\s*import\s/m);
  return compiled;
}).join('\n');
let server,tool;
const here={},deps={
  bool:()=>true,opt:v=>v,obj:v=>v,str:v=>v,editor:'editor',WorkspaceId:'workspace',
  placesPlugin:{workspace:(name,args)=>({name,...args})},
  defineFacet:f=>f,workspaceServer:(_,kind,hooks)=>{server={...hooks,kind};},
  workspaceTools:(_,kind,spec)=>{assert.equal(kind,server.kind);[tool]=spec.tools({here});},
  defineTool:v=>v,WORKSPACE_FROM:'',MAKER_NOTE:'',answered:v=>v,chord:async(f,c)=>f(c),
  async makeWorkspaceAsAgents(place,parent,kind,{name,input},c){
    assert.equal(place,here);assert.equal(kind,server.kind);assert.equal(c,ctx);
    const privacy=await server.making({input});
    const workspace='test-place-'+(data.places.length+1);
    data.places.push({workspace,parent,name,is_private:privacy.private});
    return workspace;
  }
};
data.places=[];
Function(...Object.keys(deps),'"use strict";\n'+placeCode+'\nentry1({});entry2({},{});')(...Object.values(deps));
assert.equal(server.kind.leaf,false);
assert.equal(server.kind.make.atLeast,'editor');
assert.equal(tool.name,'make');
assert.deepEqual(tool.parameters.name,{min:1,max:200});
for(const args of [{workspace:'billing',name:'First'},{workspace:'billing',name:'Second',private:false},
  {workspace:'test-place-1',name:'Review',private:true}]){
  const output=await tool.execute(args,{},ctx);
  assert.deepEqual(output,{workspace:data.places.at(-1).workspace});
}
const out=new URL('../hashish/testing/testdata/pi-thing-testing.json',import.meta.url);
const expected=json(data)+'\n';
if(mode==='--write') writeFileSync(out,expected);
else assert.equal(readFileSync(out,'utf8'),expected);
console.log('Pi TestThings',data.calls.length,'calls,',data.reads.length,'reads,',
  data.reads.flatMap(x=>x.steps).length,'pages and',data.shares.length,'Share operations and',data.places.length,'Place creations.');
