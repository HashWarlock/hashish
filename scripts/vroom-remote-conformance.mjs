// Run the pinned Chord implementations against controlled decision, source,
// contract and transport ports. No external endpoints or installed packages.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo,mode]=process.argv.slice(2);
assert.ok(repo && ['--write','--check'].includes(mode) && process.argv.length===4);
const {revision,projects}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.equal(revision,'24110871cb139a4a4cfb77fcec32cc6ceb147708');
const git=(...args)=>execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}
});
const tree=revision+':packages/chord';
assert.equal(git('rev-parse','--verify',tree).trim(),projects['packages/chord'].tree);
const source=file=>git('cat-file','blob',tree+'/src/'+file+'.ts');
async function reference(files, ports='') {
  const body=files.map(file=>source(file).replace(/^import [^;]+;$/gm,'')).join('\n');
  const js=stripTypeScriptTypes(ports+'\n'+body,{mode:'strip'});
  assert.doesNotMatch(js,/\bimport\s*[(.'"]|^\s*import\s/m);
  return import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'))
    .catch(error=>{throw Error('Cannot load pinned modules '+files+': '+error.message)});
}

const {CallWindow}=await reference(['remote/calls']);
function exercise(limit,seed) {
  const window=new CallWindow(), waiting=new Map(), active=new Map(),steps=[];
  let sent=[],next=0;
  const random=n=>{seed=(Math.imul(seed,1664525)+1013904223)>>>0;return (seed>>>9)%n};
  function step(op,id=0,hold=0,owner=0) {
    sent=[];
    let removed=[];
    if(op==='submit') {
      const item={id,hold,owner,send(){waiting.delete(id);active.set(id,item);sent.push(id)}};
      waiting.set(id,item);
      window.submit(item);
    } else if(op==='open') window.opened(limit||undefined);
    else if(op==='free') {
      assert.ok(active.delete(id));
      window.freed();
    } else if(op==='remove') {
      const queued=waiting.get(id);
      window.remove(queued??{});
      if(queued) removed=[queued];
    } else if(op==='hold') removed=window.removeHold(hold);
    else if(op==='owner') removed=window.removeWhere(item=>item.owner===owner);
    else if(op==='clear') removed=window.clear();
    else assert.fail(op);
    for(const item of removed)assert.ok(waiting.delete(item.id));
    if(limit)assert.ok(active.size<=limit);
    steps.push({op,id,hold,owner,sent,removed:removed.map(item=>item.id),size:active.size+waiting.size});
  }
  const submit=()=>step('submit',next++,random(5),random(4));
  for(let i=0;i<9;i++)submit();
  step('remove',4);
  step('open');
  for(let i=0;i<64;i++){
    const choice=random(16);
    if(choice<8)submit();
    else if(choice<12 && active.size)step('free',[...active.keys()][random(active.size)]);
    else if(choice===12)step('remove',random(next));
    else if(choice===13)step('owner',0,0,random(4));
    else if(choice===14)step('hold',0,random(5));
    else step('clear');
  }
  while(active.size)step('free',active.keys().next().value);
  assert.equal(waiting.size,0);
  return {limit,steps};
}
const windows=[0,1,2,3,8,32].flatMap(limit=>[42,217,513,1024].map(seed=>exercise(limit,seed)));

const context={telemetry:{metrics:{}}};
const {RouteAdmission}=await reference(['host/route-admission'],`
const createContextKey=name=>name, withContextValue=(key,value,ctx)=>ctx;
const sameCause=(a,b)=>a.kind===b.kind;
class Decision {
  constructor({moved}){this.moved=moved}
  declare(read){this.port=read();this.port.changed=this.moved}
  now(){return this.port.value}
  async settle(){return this.now()}
  release(){this.port.released=true}
}`);
const verdict=ok=>ok?{kind:'allow'}:{kind:'deny',error:'denied'};
const routes=[];
for(const initial of [false,true])for(const during of [false,true])for(const live of [false,true]){
  const port={value:verdict(initial)},messages=[];
  const route=new RouteAdmission({principalKeyOf:p=>p.kind},{},()=>port,context);
  const path={link:{},forward(){messages.push('allow')},withhold(){messages.push('deny')},withholds(){return true}};
  const gate=route.gate({key:'selected'},()=>path);
  const holder={caller:{principal:{kind:'reader'}}};
  assert.equal(gate.joined(holder),false);
  if(!live)gate.left(holder);
  port.value=verdict(during);
  port.changed();
  await new Promise(resolve=>setImmediate(resolve));
  const forwarded=messages.includes('allow');
  assert.equal(forwarded,live && during);
  port.value=verdict(false);
  port.changed();
  if(live){
    assert.equal(messages.at(-1),'deny');
    gate.left(holder);
  }
  assert.ok(port.released);
  const count=messages.length;
  port.value=verdict(true);
  port.changed();
  assert.equal(count,messages.length);
  routes.push({initial,during,live,forwarded});
}

const {RevocationKeys,canonicalJson}=await reference(['data/principal','host/revocation'],`
const chordMetrics=()=>({counter:()=>({add(){}})});
`);
const revocations=new RevocationKeys(p=>[{account:p.account,product:p.product}]);
const principal={kind:'reader',account:'a',product:'billing'};
const keys=[];
for(const product of ['billing','orders'])for(const account of ['a','b']){
  const revoked=revocations.revokes(principal,canonicalJson({product,account},context),context);
  keys.push({account,product,revoked});
  assert.equal(revoked,account==='a' && product==='billing');
}

// Preserve HostLink's directional dispatch, origin checks and close logic.
// Record the peer role and origin observed by its actual provider dispatch.
const message=source('link/message');
const {HostLink}=await reference(['remote/host-link'],message.slice(message.indexOf('export function originOf('))+`
class Channel {constructor(options){this.calls=options.calls} start(){}}
class ConsumerSide {closed(){}}
class ProviderSide {
  constructor(link,origin){this.link=link;this.origin=origin}
  message(m){this.link.host.received.push([m.kind,this.link.admittedOrigin,this.link.principal.account])}
  closed(){}
}`);
const accepted=[];
for(const account of ['a','b']){
  const host={callWindow:8,received:[],metrics:{upDownCounter:()=>({add(){}}),counter:()=>({add(){}})},
    unlink(){},revoke(){assert.fail('child revocation')}};
  const admittedOrigin='https://'+account+'.invalid';
  const link=new HostLink(host,{}, {role:'child',principal:{...principal,account},admittedOrigin,trusted:false},context);
  for(const kind of ['hold','call','ack','release']){
    assert.throws(()=>link.message({kind,origin:7}),/origin on a child/);
    link.message({kind});
  }
  link.message({kind:'revoke'});
  assert.deepEqual(host.received,['hold','call','ack','release'].map(name=>[name,admittedOrigin,account]));
  accepted.push({account,admittedOrigin});
  link.closed('local');
}

// Bind the real Hold to one public state member. Keep the root replacement
// codec transparent so the V test can compare the actual values and order.
const {Hold,Source,NO_FOLLOW_SET}=await reference(['remote/hold'],`
export const NO_FOLLOW_SET={members:[],n:0};
const NO_FRESH=[],NO_ITEMS=[],NO_RETIRED=[],appended=(items,item)=>[...items,item];
const chordMetrics=()=>({counter:()=>({add(){}})}),oversized=()=>undefined;
const grantedAt=()=>[],grantIndexes=()=>[],grantedMembers=()=>({});
const memberOrder=()=>({state:['page'],events:[]}),versionAt=c=>c;
const encoder=()=>({encode:ops=>ops}),jsonPart=value=>value;
export class Source {
  sinks=new Set();
  subscribe(s){this.sinks.add(s)}
  unsubscribe(s){this.sinks.delete(s)}
  replace(value){this.value=value;for(const s of this.sinks)s.advance({kind:'value',value,ops:[['r',value]],retired:false})}
}`);
let references=0, held=0, touched=0;
const state=new Source();
const page=n=>({product:'billing',id:'00000000-0000-7000-8000-000000000001',
  since:n-1,revision:n,entries:[{revision:n}]});
state.replace(page(1));
const contract={name:'hashish.vroom.watch',fingerprint:'1f2270ae50d2c9df',followed:new Set()};
const instance={served:{contract},memberAt:()=>state};
const object={instance,served:instance.served,stateFor:()=>({kind:'live'}),hydratedFor:()=>true,
  hold(){held++},unhold(){held--}};
const host={published:true,count(name,n){references+=n},place:()=>({kind:'local'}),serving:()=>({object}),
  metrics:{upDownCounter:()=>({add(){}})}};
const provider={link:{host,context,limits:{part:65536},openPart:()=>'{}',part:value=>[0,value]},
  answer(){},touched(){touched++}};
const hold=new Hold(1,provider,{principal},{},NO_FOLLOW_SET);
hold.start({type:contract.name,fingerprint:contract.fingerprint,version:2,params:'{}'});
const binding=hold.boundEntry(context);
assert.equal(hold.bound,true);
const frames=[['b',[[binding.hold,binding.granted,binding.members.map(m=>[m.member,m.value])]]]];
for(let i=2;i<=9;i++){
  state.replace(page(i));
  const entry=hold.entry(context);
  frames.push(['s',[[entry.hold,entry.members.map(m=>[m.member,m.ops])]]]);
}
hold.release();
state.replace(page(10));
assert.deepEqual([references,held,state.sinks.size,touched],[0,0,0,8]);
const file=new URL('../hashish/internal/chord/testdata/pi-remote.json',import.meta.url);
const data=JSON.stringify({revision,windows,routes,keys,accepted,frames:frames.map(f=>JSON.stringify(f))})+'\n';
if(mode==='--write')writeFileSync(file,data);
else assert.equal(readFileSync(file,'utf8'),data);
console.log('Chord remote',windows.length,'schedules,',windows.reduce((a,w)=>a+w.steps.length,0),
  'steps,',routes.length,'admission races,',frames.length,'pages');
