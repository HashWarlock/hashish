// Home layout, tour navigation, and the actual Pi onboarding server over an
// in-memory Things service and a transactional store double.
import assert from 'node:assert/strict';
import {source,evaluate,save} from './lib-pinned-roam.mjs';
const tests=[];
const runner={assert,describe:(_,body)=>body(),it:(name,body)=>{body();tests.push(name)}};
const home=path=>source('plugins/home/'+path);
const tour=path=>source('plugins/onboarding/'+path);
const names={RadiusAccount:{name:'pi.radius.account'},RadiusMachine:{name:'pi.radius.machine'},
  RadiusModels:{name:'pi.radius.models'},McpServerKind:{name:'pi.mcp.server'},SettingsIcon:null};
const floor=home('floor.tsx');
const {floorLayout}=evaluate(floor.slice(floor.indexOf('export function floorLayout'),floor.indexOf('export function Floor(')),{},'{floorLayout}');
const globalThings=home('global-things.ts');
const {floorOf}=evaluate(globalThings.slice(globalThings.indexOf('export function floorOf')),names,'{floorOf}');
const {BEFORE,AFTER,MACHINE}=evaluate(home('test/floor.test.tsx'),{...runner,...names,floorLayout,floorOf},'{BEFORE,AFTER,MACHINE}');
const boards=[];
function layout(items,providers=[],through=[]){
  const shown=floorOf(items,providers,new Set(through));
  const {columns,cells}=floorLayout(shown);
  const order=cells.map(cell=>cell.kind==='slot'?'':cell.thing?.thing??'missing');
  // Preserve evidence of a collision in Pi for tiny one-row floors.
  const broken=order.includes('missing');
  if(broken) assert.ok(!order.includes('') && cells.length<=columns && shown.some(t=>t.defaults));
  return {columns,order,broken};
}
for(const [things,providers,through] of [[BEFORE,[],[]],[AFTER,['pi.radius.models'],['t-radius-mcp']],
  [[...BEFORE,MACHINE],['pi.providers.openrouter'],[]]]){
  const items=things.map(({thing:id,kind,defaults})=>({id,kind,defaults}));
  boards.push({items,providers,through,...layout(things,providers,through)});
}
const sizes=[];
for(let n=0;n<=64;n++)for(const defaults of [...new Set([-1,0,n-1,Math.floor(n/2)])]){
  if(defaults>=n)continue;
  const items=Array.from({length:n},(_,i)=>({thing:String(i),kind:'pi.demo.card',defaults:i===defaults}));
  const result=layout(items);
  sizes.push({n,defaults,columns:result.columns,order:result.order.map(v=>v===''?'s':v==='missing'?'?':v).join(','),broken:result.broken});
}
const TOUR_STEPS=JSON.parse(tour('contract.ts').match(/TOUR_STEPS = (\[[^\]]+\])/)[1].replace(/,\s*\]/,']'));
const api=evaluate(tour('steps.ts'),{TOUR_STEPS},'{STEPS,blockedBefore,nextWaits,nextStep,previousStep,hasBack,stateOf}');
evaluate(tour('test/steps.test.ts'),{...runner,...api,TOUR_STEPS});
const route=evaluate(tour('onboarding-route.ts'),{Track:['coding'],TourStep:TOUR_STEPS,
  checkValue:(options,value)=>options.includes(value)?undefined:'no'},'{onboardingRoute,START}');
evaluate(tour('test/onboarding-route.test.ts'),{...runner,...route});
const routes=[[],['coding'],...TOUR_STEPS.map(s=>['coding',s]),['coding','invalid'],['light'],['agent'],['coding',''],['coding','agent','more'],['~show','agent']].map(parts=>{
  const piece=route.onboardingRoute.parse(parts)?.value;
  if(piece)assert.deepEqual(route.onboardingRoute.format(piece),parts);
  return {parts,valid:!!piece,step:piece?.step??''};
});
const steps=TOUR_STEPS.map(s=>({id:s,thing:api.STEPS[s].thing,talks:api.STEPS[s].talks,
  next:api.nextStep(s)??'',previous:api.previousStep(s)??'',back:api.hasBack(s)}));
const states=[];
for(let k=0;k<81;k++){
  const facts=Object.fromEntries(['provider','defaultsModel','session','agent'].map((name,j)=>[name,[undefined,false,true][Math.floor(k/3**j)%3]]));
  const cases=TOUR_STEPS.map(s=>[api.stateOf(s,facts,s).kind,api.stateOf(s,facts,'').kind,Number(api.nextWaits(s,facts)),api.blockedBefore(s,facts)??''].join('/'));
  states.push(cases.join('|'));
}

const data=new Map(), things=new Map(), owners=new Map();
const storeSource=tour('store.ts'), storeCode=storeSource.slice(storeSource.indexOf('export function serveStore'));
const {serveStore}=evaluate(storeCode,{OnboardingStore:'store',Progress:'progress',FIRST_STEP:TOUR_STEPS[0]},'{serveStore}');
let store,attach,total=0;
const tx={
  get:(_,key)=>data.get(key.person),put:(_,row)=>data.set(row.person,row),
  update:(_,key,change)=>Object.assign(data.get(key.person),change)
};
const host={serve:(name,f)=>{
  if(name==='store')store=f({},{table:()=>1,queries:()=>({ofPerson:1}),tx:body=>body(tx)});
  else attach=f;
}};
const ctx={get:()=>({pi:()=> 'product',archivedOf:({workspaces})=>workspaces.map(id=>things.get(id))})};
const server=tour('server.ts').replace('export default defineFacet','const install = defineFacet');
evaluate(server,{defineFacet:f=>f,serveStore,OnboardingStore:'store',Onboarding:'tracks',Things:1,
  admitOwner:1,SessionWorkspace:1,makeWorkspace:(_a,_b,opts)=>{
    assert.equal(opts.name,'My first session');
    assert.equal(opts.input.nameFromFirstMessage,true);
    const workspace='session-'+(++total);
    things.set(workspace,{archived:false});return {workspace};
  }},'install')(host);
const actions=[];
for(const [person,op,step] of [['alice','reach','session'],['bob','finish'],['alice','parallel'],
  ['alice','open'],['alice','finish'],['bob','open'],['alice','archive'],['alice','open'],
  ['alice','remove'],['alice','open'],['bob','reach','provider'],['alice','reach','anywhere']]){
  if(!owners.has(person))owners.set(person,attach({},{person},null,{get:()=>store,liveQuery:()=>1,derive:()=>1}));
  const owner=owners.get(person), args={track:'coding',step};
  if(op==='archive')things.set(data.get(person).workspace,{archived:true});
  else if(op==='remove')things.delete(data.get(person).workspace);
  else if(op==='parallel'){
    const ids=await Promise.all([owner.open(args,ctx),owner.open(args,ctx)]);
    assert.equal(ids[0],ids[1]);assert.equal(total,1);
  }else await owner[op](args,ctx);
  const row=data.get(person);
  actions.push({person,op,step:step??'',saved:row.step,workspace:row.workspace??'',finished:row.finished,total});
}
save('internal/dashboard/testdata/pi-home.json',{tests,boards,sizes,steps,states,routes,actions});
console.log(tests.length,'Pi tests,',boards.length+sizes.length,'floors (including',sizes.filter(x=>x.broken).length,
  'slot collisions),',states.length*steps.length,'gate checks,',routes.length,'routes,',actions.length,'server transitions');
