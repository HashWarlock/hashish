// Execute the pinned page decisions with synchronous stand-ins for the
// registry, Locate and React hooks. Only fixture rows reach the hooks.
import assert from 'node:assert/strict';
import {source,evaluate,save} from './lib-pinned-roam.mjs';
import {routes,format} from './lib-pinned-page.mjs';
import {pageMoves} from './lib-pinned-page-moves.mjs';
import {linkCases,viewMoves} from "./lib-pinned-page-links.mjs";

const appOrder=evaluate(source('src/things/app-order.ts'),{},'({appNamed,arrivalOf,pickApp,pickHomeApp})');
const viewOrder=evaluate(source('src/things/view-order.ts'),{},'({orderWorkspace,orderThing,orderParty})');
const keys=evaluate(source('src/things/target-key.ts'),{},'({targetKey,sameTarget})');
const shown=()=>evaluate(source('src/things/shown-targets.ts'),keys,'({showedAt,wasShownAt})');
const nothing=()=>undefined;
const unavailable={kind:'unavailable'};
let query, registered, requested, memory, walk, change, steps;
const hooks={
  ...appOrder,...keys,...routes,UNAVAILABLE:unavailable,LOADING:{kind:'loading'},
  Apps:{},Workspace:{},DefaultApp:{},NO_READ:[],useAskedWorkspaceRead:nothing,
  useCarriedHeld:nothing,useAskedThingHold:nothing,
  useState:start=>[walk ?? start,next=>{walk=next;change=true}],
  useMemo:run=>run(),useCallback:run=>run,useRegistry:()=>registered,useRoute:()=>requested,
  wasShownAt:(...args)=>memory.wasShownAt(...args),
  useHeld:()=>query.pending?{kind:'loading'}:{kind:'ready',held:{data:{app:query.preferred||null}}},
  useLocate(target) {
    if(!target) return {kind:'loading'};
    const same=keys.sameTarget(target,requested.target);
    const read=same?query.read:query.ancestors?.[target.workspace];
    if(!read) return unavailable;
    if(read.state!=='ready')return {kind:read.state};
    return {kind:'ready',placement:target.kind,row:{name:'Fixture'},path:read.rows.map(row=>({
      workspace:row.workspace,opensWith:row.app?{kind:'app',app:row.app}:null,
    }))};
  },
  useViewOrder(target,{asked}) {
    if(!target)return {kind:'loading'};
    const {order,views}=query.read;
    if(order)return {kind:order};
    const facts={asked,own:views.own,views:views.own,opensWith:views.preferred,
      wide:{every:[],byKind:new Map()}};
    const picked=target.kind==='workspace'?viewOrder.orderWorkspace(facts,'page'):
      target.kind==='thing'?viewOrder.orderThing(facts):viewOrder.orderParty(facts);
    return picked.kind==='view'?{kind:'view',shown:{kind:target.kind,entry:picked.entry}}:picked;
  },
  redirect:path=>steps.push({kind:'replace',path}),navigate:path=>steps.push({kind:'push',path}),
};
const host=evaluate(source('src/things/page-view.ts'),hooks,'({drawnPage,useDecided,usePageStep})');
const tests=[], kept=[];
function drawnPage(page,last,route,apps) {
  const out=host.drawnPage(page,last,route,apps);
  kept.push({display:page.kind,address:format(route),
    prior:last.kind==='app'?routes.targetPath(last.path.map(p=>p.workspace),last.target,
      {kind:'app',app:last.app.id},last.piece):'',
    loading:!apps,live:!!apps?.byId.has(last.app?.id),
    changed:!!apps && apps!==last.apps,reloaded:!!apps && last.app!==apps.byId.get(last.app?.id)?.value,
    expected:out===page?'page':out===last?'last':out.app===last.app?'registry':'replacement'});
  return out;
}
const id=s=>s;
evaluate(source('test/things/page-view.test.ts'),{assert,ids:{kind:id,workspace:id,view:id},
  describe:(_,run)=>run(),it:(name,run)=>tests.push({name,run}),drawnPage});
assert.equal(tests.length,6);
for(const t of tests) await t.run();
const app='acme.lab', board='acme.board', view='acme.overview';
const entries=[{id:app,listed:true},{id:board,settings:true,piece:['preferences'],listed:true}];
const registries=[{entries},{entries:[]},{loading:true,entries:[]}];
const facts=(names,opener='')=>({state:'ready',rows:names.map((workspace,i)=>({
  workspace,app:i===0?opener:''})),views:{own:[{id:view,nests:true},{id:'acme.info',nests:false}]}});
const main=facts(['pi','lab']), opened=facts(['pi','lab'],app);
const empty={...main,views:{own:[]}};
const cases=[];
function compare(path,read=main,opts={}) {
  requested=routes.routeOf(path);
  query={path,read,...opts};
  walk=undefined;
  memory=shown();
  if(opts.known) memory.showedAt(requested.target,requested.path);
  const apps=registries[opts.registry??0];
  if(apps.loading) registered=undefined;
  else {
    const rows=apps.entries.map(row=>({...row,settingsPiece:row.piece}));
    registered={first:rows[0],byId:new Map(rows.map(value=>[value.id,{value}]))};
  }
  let out, count=0;
  do {
    change=false;
    out=host.useDecided();
    assert.ok(++count<8);
  } while(change);
  const page=out.shown;
  const expected={kind:out.kind==='wait'?'loading':out.kind==='replace'?'replace':
    page.kind==='target'?page.content.kind:page.kind};
  if(out.kind==='replace')expected.replacement=out.path;
  if(page?.kind==='app')Object.assign(expected,{id:page.app.id,root:page.root??'',focused:!!page.focus,piece:page.piece});
  if(page?.content?.kind==='view')Object.assign(expected,{id:page.content.shown.entry.id,piece:page.content.piece});
  steps=[];
  if(['app','view'].includes(expected.kind)) {
    for(const current of [true,false]) {
      const step=host.usePageStep(page,current);
      step(['new','here:2'],'replace');
      step(['new','here:2'],'push');
    }
    assert.equal(steps.length,3);
  }
  cases.push({...query,expected,steps});
}
for(const registry of [0,1,2]) {
  for(const path of ['/','/-/kept?app=acme.lab','/?app=removed']) {
    for(const opts of [{},{preferred:board},{pending:true}]) compare(path,main,{registry,...opts});
  }
}
compare('/unmapped');
for(const suffix of ['', '/t/item','/p/bob','/g/design']) {
  const root='/w/pi/lab'+suffix;
  for(const path of [root,root+'/-/kept?app=acme.lab',root+'/-/kept?view=acme.overview',
      root+'/-/kept?view=gone',root+'?app=gone','/at/w/lab'+suffix+'?from=acme.board']) {
    for(const read of [main,opened,empty,{state:'loading'},{state:'unavailable'},{state:'failed'}])
      compare(path,read);
    compare(path,main,{registry:2});
  }
  for(const order of ['loading','failed','unavailable']) compare(root,{...main,order});
  for(const known of [false,true]) {
    for(const choice of ['?app=acme.lab','/-/p?app=gone','/-/p?view=acme.info']) {
      const old=root+choice, moved=facts(['pi','team','lab'],board);
      compare(old,moved,{known});
      compare(old,moved,{known,registry:2});
    }
    for(const state of ['ready','unavailable','loading','failed']) {
      const parent=state==='ready'?facts(['pi','lab']):{state};
      compare(root+'/-/p?app=acme.lab',{state:'unavailable'},
        {known,ancestors:{lab:parent,pi:facts(['pi'])}});
    }
  }
}
for(const path of ['/w/pi/lab/settings','/w/pi/lab/t/item/settings?app=not-a-choice',
  '/at/w/lab/t/item/settings?from=acme.board','/at/w/lab/settings?from=acme.lab',
  '/w/pi/lab/settings/-/stray','/at/w/lab','/at/w/lab/t/item/-/x?app=gone']) {
  for(const read of [main,empty,opened,{...main,order:'loading'},{...main,order:'failed'},{...main,order:'unavailable'}])
    compare(path,read);
}
compare('/w/pi/lab?app=acme.lab',main);
compare('/w/pi/lab?app=acme.board',{...main,rows:[{workspace:'pi'},{workspace:'lab',app:board}]});
for(const path of ['/w/pi/old','/w/pi/lab','/w/pi/lab/-/different?app=acme.lab',
  '/w/pi/lab?app=acme.board','/w/other/lab?app=acme.lab','/w/pi/lab/p/al?app=acme.lab']) {
  const prior={kind:'app',app:{id:app},target:{kind:'workspace',workspace:'lab'},path:main.rows,piece:[]};
  drawnPage(unavailable,prior,routes.routeOf(path),{byId:new Map([[app,{value:prior.app}]])});
}
save('internal/roomregistry/testdata/pi-page-host.json',{checks:tests.map(t=>t.name),registries,cases,kept});
console.log('PASS',tests.length,'Pi drawn page tests,',kept.length,'retention cases,',cases.length,
  'decisions and',cases.reduce((a,c)=>a+c.steps.length,0),'address changes');

// Keep one shown-target map per document across each original move,
// replacement and Back traversal. A reload starts a separate map.
const moves=await pageMoves((address,rows,entries,fresh)=>{
  if(fresh) memory=shown();
  registered={first:entries[0],byId:new Map(entries.map(value=>[value.id,{value}]))};
  requested=routes.routeOf(address);
  query={read:{state:'ready',rows,views:{own:[]}}};
  walk=undefined;
  const result=host.useDecided();
  if(requested.kind==='target' && result.kind==='shown' &&
      !['unavailable','failed'].includes(result.shown.kind))memory.showedAt(requested.target,requested.path);
  return result;
});
save('internal/roomregistry/testdata/pi-page-follow.json',moves);
console.log('PASS',moves.traces.length,'Pi page-follow callbacks on stand-ins,',
  moves.traces.reduce((n,t)=>n+t.steps.length,0),'history observations');

const links=await linkCases();
const views=await viewMoves((address,rows,apps,own)=>{
  requested=routes.routeOf(address);
  registered=apps;
  query={read:{state:rows.length?'ready':'unavailable',rows,views:{own}}};
  memory=shown();
  walk=undefined;
  return host.useDecided();
});
save('internal/roomregistry/testdata/pi-frame-links.json',{...links,views});
console.log('PASS',links.checks.length,'Pi link and destination callbacks,',
  views.checks.length,'view-host callbacks on stand-ins,',views.moves.length,'moves');
