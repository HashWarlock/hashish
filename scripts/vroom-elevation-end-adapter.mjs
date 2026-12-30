// Execute the pinned grant writer, expiry scan, end ledger and delivery
// callback. Tables and the scheduler are per-test and use a logical clock.
import assert from 'node:assert/strict';
import {compile,part,source,tables} from './vroom-people-conformance.mjs';
import {api as pi,file,invalid} from './vroom-workspace-rules.mjs';
import {serve} from './vroom-session-delivery-adapter.mjs';

const stub=(s,from)=>part(s,from,'\n}\n')+'\n}';
const identity=x=>x;
const agentNames=source('src/api/v1/shared/agent-names.ts');
const columns=new Proxy({},{get:(_,key)=>key});
const query=()=>{
  const q={matches:()=>true,compare:()=>0,
    where(fn){this.matches=fn(columns);return this;},
    orderBy(fn){const key=fn(columns);this.compare=(a,b)=>a[key]-b[key];return this;}};
  return q;
};

export function elevationTables(f,now){
  const {tx,rows}=f;
  const map=new Map();
  const jobs=new Map(),link={value:undefined};
  let run,serial=0;
  const see=(name,key)=>name==='ends'?map.get(key.id):tx.get(name,key);
  const put=(name,row)=>name==='ends'?map.set(row.id,row):tx.put(name,name==='elevations'?{archivedAt:0,...row}:row);
  const db={
    get:see,put,
    update:(name,key,change)=>{const row=see(name,key);assert.ok(row);put(name,{...row,...change});},
    delete:(name,key)=>name==='ends'?map.delete(key.id):tx.delete(name,key),
    rows:(name,q)=>(name==='ends'?[...map.values()]:rows(name)).filter(q.matches).sort(q.compare),
    start:(_,args,{key})=>jobs.set(key,args),
  };
  const {ElevationWrites,ElevationEndWrites}=compile([
    stub(file('role-rows'),'export async function closeOutside('),
    part(file('elevations'),'export class ElevationWrites'),
    part(file('elevation-ends'),'const TOLD:'),
    stub(agentNames,'export function agentKind('),stub(agentNames,'export function agentTool('),
  ].join('\n'),{
    epochNow:now,partyKey:pi.partyKey,NOT_ARCHIVED:0,NO_TIME:0,query,
    eq:(k,v)=>r=>r[k]===v,gt:(k,v)=>r=>r[k]>v,lte:(k,v)=>r=>r[k]<=v,and:(...fs)=>r=>fs.every(fn=>fn(r)),
    Elevations:'elevations',ElevationEnds:'ends',Workspace:{name:'pi.things.workspace'},invalid,
    uuidv7:()=>'end-'+(++serial),
  },'{ElevationWrites,ElevationEndWrites}');
  const names={...tables,elevationEnds:'ends'};
  const ops=new ElevationWrites(names);
  const ends=new ElevationEndWrites(names,()=>scheduler);
  const scheduler=serve({registry:()=>link,job:(_,spec)=>{run=spec.run;return {};}},
    {incarnation:()=>'',available:({delivery})=>ends.pending(db,delivery.id),
      chosen:id=>ends.chosen(db,id),choose:(id,conv)=>ends.conversation(db,id,conv),
      resolve:({delivery})=>ends.notice(db,delivery.id,{c:{persons:{get:q=>tx.get('persons',q)}}}),
      acknowledge:({delivery})=>ends.told(db,delivery.id)});
  const grants={elevations:{put:(_,args)=>ops.put(db,args)},checks:{put:(_,check)=>checks.push(check)}};
  const checks=[];
  async function expire(){
    const deleted=await ops.expire(db,now(),{archivedUnder:new Set()});
    await ends.tell(db,deleted,{kind:'expired'},true);
    return deleted.length;
  }
  async function burn(workspace){
    const taken=await ops.at(db,workspace);
    ops.removeRows(db,taken);
    await ends.tell(db,taken,{kind:'removed'},true);
  }
  async function back(args){
    const {workspace,party,caller}=args;
    const gone=await ops.remove(db,workspace,party);
    if(gone&&!(caller?.kind==='agent'&&party.kind==='agent'&&caller.session===party.session)){
      await ends.tell(db,[gone],{kind:'taken-back',...(caller?.kind==='person'?{by:caller.person}:{})},true);
    }
  }
  let bridge;
  async function connect(facets){
    bridge=undefined;
    for(const {facet} of facets)await facet({},{contribute:(_,value)=>{bridge=value;}});
    await ends.startAll(db);
  }
  async function flush(){
    if(!bridge)return;
    for(const [key,args] of [...jobs]){
      let payload,main,failed=false;
      const session=args.session;
      link.value={
        main:async(...a)=>main=await bridge.main(...a),
        deliver:async(s,d,c)=>{payload=d;try{return await bridge.deliver(s,d,c);}catch(e){failed=true;throw e;}},
      };
      try{await run(args,{});jobs.delete(key);}catch(e){if(!failed)throw e;}
      if(payload||main)f.record('endRoute',{session,main,failed},payload??null);
    }
  }
  return {ops,checks,grants,db,map,connect,expire,burn,back,flush,ElevationWrites};
}
