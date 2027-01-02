// Execute the eight archive, cut and writer ordering callbacks at the pin.
// The adapter supplies deterministic turns and the original seed hooks.
import assert from 'node:assert/strict';
import {mock} from 'node:test';
import {readFileSync,writeFileSync} from 'node:fs';
import {compile,source,revision,mode,world} from './vroom-people-conformance.mjs';
import {api as pi,forbidden} from './vroom-workspace-rules.mjs';
import {archiveStore,reference,start} from './vroom-workspace-archive-adapter.mjs';

const lines=source('test/things/workspace-object.test.ts').split('\n');
const segment=(a,b)=>lines.slice(a-1,b).join('\n')+'\n';
const fixture=segment(116,145)+segment(859,1060)+'\n});\n'+segment(1704,1732);
const Workspace={},Things={},Board={name:'test.board',contract:{}},Seeded={name:'test.seeded'};
const ids=new Proxy({},{get:()=>x=>x}),root='pi';
const viewOf=principal=>principal.kind==='worker'?{worker:principal.session}:{person:principal.person};
const refused=(p,code,key)=>assert.rejects(p,e=>(!code||code===e.code)&&(!key||key===e.details?.message?.key));
const eventually=async(read,ok)=>{
  for(let n=0;n<20;n++){
    const result=await read();if(ok(result))return result;
    await new Promise(resolve=>setImmediate(resolve));
  }
  throw Error('value did not settle');
};
const cases=[];
async function run(index){
  const f=await world(),{tx,rows,record,store}=f;
  const core=archiveStore(f);
  const MADE={making:[],made:[],calls:0};
  const seed=reference.installSeed(MADE);
  const current=workspace=>tx.get('workspaces',{workspace});
  tx.put('workspaces',{workspace:root,name:'Root',kind:'pi.things.pi',parent:'',path:[root],pathText:'pi/',archivedAt:0,private:false});
  let nextHandle=0,tail=Promise.resolve(),writer;
  const serialize=job=>{
    const turn=tail.then(job);tail=turn.catch(()=>{});return turn;
  };
  const observed=(name,args,job)=>serialize(async()=>{
    try{return record(name,args,await job());}
    catch(e){
      if(!['forbidden','invalid'].includes(e.code))throw e;
      record(name,args,e.code+'/'+(e.details?.message?.key??''),true);throw e;
    }
  });
  store.makeWorkspace=async args=>{
    core.checkLive(args.workspace);
    const workspace=f.mint(),parent=current(args.workspace);
    const init=await pi.creation.get(args.kind)({workspace,input:args.input});
    tx.put('workspaces',{workspace,name:args.name,kind:args.kind,parent:args.workspace,path:[...parent.path,workspace],
      pathText:parent.pathText+workspace+'/',private:init.private??false,showsThings:true,archivedAt:0});
    return record('makeWorkspace',args,workspace);
  };
  store.make=async args=>{
    const seeded=args.kind===Seeded.name;
    if(seeded){
      const hook=seed.making({thing:'in-flight'});
      if(MADE.gate)record('making',args);
      await hook;
    }
    try{core.checkLive(args.workspace);}catch(e){record('make',args,'invalid/',true);throw e;}
    const thing=f.mint();
    tx.put('things',{thing,name:args.name,kind:args.kind,archivedAt:0});
    tx.put('places',{thing,workspace:args.workspace,archivedAt:0});
    record('make',args,thing);
    if(seeded){
      core.attach({thing,workspace:args.workspace});
      const delivery=seed.made({thing,input:args.input},{});
      record('madeStart',{thing},core.pending());
      delivery.then(()=>{core.complete(thing);record('madeDone',{thing},core.pending());});
    }
    return thing;
  };
  store.madePending={get value(){return core.pending();}};
  store.setArchived=args=>observed('setArchived',args,()=>core.setArchived(args));
  store.removeWorkspace=args=>observed('removeWorkspace',args,()=>core.removeWorkspace(args));
  store.moveWorkspace=async args=>{
    reference.moveWorkspaceRefusal(core.cache,()=>({leaf:false}),args,{kind:'moving'});
    const above=current(args.to);
    tx.update('workspaces',args,{parent:args.to,path:[...above.path,args.workspace],pathText:above.pathText+args.workspace+'/'});
    return record('moved',args,current(args.workspace).parent);
  };
  store.workspaces={one:{page:async({workspace})=>{
    const row=current(workspace);
    record('archiveStamp',{workspace},row.archivedAt);
    return {items:[row]};
  }}};
  const bind=async(principal,workspace,thing)=>{
    const id=++nextHandle;
    const input={id,...viewOf(principal),workspace,...(thing?{thing}:{})};
    const open=()=>thing?core.place(principal,workspace,thing):!!core.admission(workspace,principal);
    const allowed=open();record('hold',input,allowed,!allowed);
    if(!allowed)throw forbidden('denied');
    const state={get value(){
      const kind=open()?'live':'failed';
      return {kind:record('heldState',{id},kind)};
    }};
    const info={get value(){assert.ok(open());return {name:record('heldName',{id},current(workspace).name)};}};
    const actions=core.bind(pi.actorOfPrincipal(principal),workspace);
    const ref={state,info};
    for(const name of ['archiveWorkspace','removeWorkspace']){
      Object.defineProperty(ref,name,{get(){
        const moves=core.admission(workspace,principal)?.granted.includes('move')??false;
        record('canMove',{id},moves);
        if(!moves)return;
        return args=>{
          if(name==='removeWorkspace'&&writer)return serialize(async()=>{
            await actions[name](args,{});
            const [child,parent]=writer.mock.calls.at(-1).arguments.slice(2);
            record('staged',{id,...args},{workspace:child,parent});
            return null;
          });
          return observed(name,{id,...args},()=>actions[name](args,{}));
        };
      }});
    }
    return ref;
  };
  const holding=async(p,workspace,fn)=>fn(await bind(p,workspace),{});
  const w={rows:table=>{
    if(table==='workspaces')return record('workspaceIds',{},rows('workspaces').map(({workspace})=>({workspace})));
    assert.equal(table,'places');return record('places',{},rows('places').map(({workspace,thing})=>({workspace,thing})));
  },host:{
    get:async type=>{assert.equal(type,Things);return {archivedOf:async args=>record('archivedOf',args,await core.archivedOf(args.workspaces))};},
    root:(fn,_,{principal})=>fn({get:(type,{workspace,thing})=>{
      assert.ok(type===Workspace||type===Board.contract);return bind(principal,workspace,thing);
    }}),
  }};
  const callbacks=[];
  compile(fixture,{assert,w,store,pi:root,ids,context:{},BY:{kind:'plugin',plugin:'test.maker'},holding,Board,Seeded,MADE,
    Workspace,Things,TreeWrites:reference.TreeWrites,TestArea:{name:'test.area'},eventually,refused,
    until:(observable,ok)=>eventually(()=>observable.value,ok),within:x=>x,
    ticksOf:()=>Object.entries(pi.methods).map(([name,value])=>({name,...value})),
    describe:(_,fn)=>fn(),it:(title,fn)=>callbacks.push({title,fn})},'null');
  assert.equal(callbacks.length,8);
  const {title,fn}=callbacks[index];
  const line=lines.findIndex(x=>x.includes('it("'+title+'"'))+1;assert.ok(line);
  try{
    await fn({mock:{method:(...args)=>writer=mock.method(...args)}});
    await tail;
  }catch(error){console.error('Case',line,title);throw error;}
  finally{mock.restoreAll();}
  assert.deepEqual(core.pending(),[]);
  cases.push({line,title,minted:f.minted,steps:f.steps});
}
for(let i=0;i<8;i++)await run(i);
const out=new URL('../hashish/testing/testdata/workspace_archive.json',import.meta.url);
const expected=JSON.stringify({revision,start,cases},null,2)+'\n';
if(mode==='--write')writeFileSync(out,expected);
else assert.ok(readFileSync(out,'utf8')===expected,'Workspace archive reference differs');
const steps=cases.flatMap(c=>c.steps);
console.log('Workspace archive |',cases.length,'original callbacks,',steps.length,'steps,',steps.filter(s=>s.refused).length,'refusals');
