// Run the pinned server holding and admission code, driving its actual
// subscriptions with local name, row and reference-state watchables.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo,mode]=process.argv.slice(2);
assert.ok(repo && process.argv.length===4 && ['--write','--check'].includes(mode));
const {revision}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.equal(revision,'24110871cb139a4a4cfb77fcec32cc6ceb147708');
const s=execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',revision+
  ':apps/roam/plugins/providers/session-models.ts'],{encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}});
function part(a,b){
  const i=s.indexOf(a),j=b?s.indexOf(b,i+1):s.length;
  assert.ok(i>=0 && j>i,a);
  return s.slice(i,j);
}
const code=[part('const EMPTY:', '/**'),part('export async function offeredKind(', '/**'),
  part('const OFFERS =','/**\n * A provider set'),part('function listedOf(')].join('\n');
const js=stripTypeScriptTypes(code.replace(/^export /gm,''));
assert.doesNotMatch(js,/\bimport\s*[('"]|^\s*import\s/m);
const id=x=>x;
const bindings={ModelProvider:{},ModelProviderModels:{},idOf:(_,q)=>q.implements==='model'?q.thing:undefined,
  allow:x=>x.granted.length?'worker':'reader',deny:()=> 'none',constant:id,SessionAccess:{},
  messages:{message:id},PluginError:Error,NOT_OFFERED:'not-offered',callerOfPrincipal:id,callerKey:id,
  sessionOf:id,givesTo:self=>self.present};
const {ProviderHolding,EMPTY,admitAgents,offeredKind,listedOf}=Function(...Object.keys(bindings),
  '"use strict";\n'+js+'\nreturn {ProviderHolding,EMPTY,admitAgents,offeredKind,listedOf};')(...Object.values(bindings));

const grants=[];
for(const caller of ['server','person','worker','other'])for(const agents of ['own','new']){
  for(const visible of [false,true])for(const present of [false,true]){
    const principal={kind:caller==='other'?'worker':caller,session:caller==='worker'?'room':'other'};
    const self={present:present?{room:{}}:{},get:()=>({answer:visible?{}:null}),derive:(args,fn)=>fn(args)};
    const role=admitAgents({workspace:'room',agents},principal,self);
    grants.push({caller,agents,visible,present,role});
  }
}
function channel(){
  let first,update;
  return {
    watch:()=>new Promise(resolve=>{first=resolve}),
    async send(value,failed=false){
      if(update)await update(failed?{kind:'failed'}:{kind:'value',value});
      else{
        assert.ok(!failed && first);
        first({value,start:fn=>{update=fn}});
        await Promise.resolve();
        assert.ok(update);
      }
    }
  };
}
const refs=new Map(),out={value:EMPTY,set(value){this.value=value}},trace=[];
let held=0,released=0;
const holding=new ProviderHolding({hold(_, {provider}){
  held++;
  const ref={providerName:channel(),models:channel(),state:channel(),release(){
    assert.equal(refs.get(provider),ref);
    released++;
    refs.delete(provider);
  }};
  refs.set(provider,ref);return ref;
}},out,{});
const rows=names=>names.map(model=>({model,name:model,thinking_levels:[]}));
const source=(provider,depth,name='')=>({provider,depth,name,enabled:true,face:true,
  brand:'',models:[],ready:false,failed:false});
const box=source('model',0,'Billing'),shared=source('shared',4),other=source('another',4,'Team');
const inputs=[box,shared,other,{...source('hidden',1),enabled:false},{...source('files',2),face:false}];
function sync(){
  holding.sync(Object.fromEntries(inputs.map(r=>[r.provider,{kind:'faux',ticks:r.enabled?['use']:['read'],
    implements:r.face?'model':'other',depth:r.depth,name:r.name}])));
}
async function record(step){
  const view=out.value;
  assert.deepEqual(listedOf(view).map(r=>r.provider),view.providers);
  const expected=view.rows.map(r=>({provider:r.provider,name:r.name,brand:r.providerName,models:r.models}));
  const offered=[];
  for(const id of ['model','shared','another','missing']){
    try{
      assert.equal(await offeredKind(view,id,'faux-1',()=>undefined,{}),'faux');
      offered.push(id);
    }catch(e){if(e.message!=='not-offered')throw e}
  }
  trace.push(structuredClone({step,inputs,complete:view.complete,expected,offered}));
}
async function name(row,brand){
  row.brand=brand;
  await refs.get(row.provider).providerName.send(brand);
}
async function models(row,ids){
  row.models=rows(ids);row.ready=true;row.failed=false;
  await refs.get(row.provider).models.send({rows:row.models});
}
async function state(row,kind){
  if(kind!=='loading')row.failed=kind==='failed';
  await refs.get(row.provider).state.send({kind});
}
other.enabled=false;
sync();await record('initial holds');
await name(box,'Faux');await record('name before rows');
await models(box,['faux-1']);await record('other rows pending');
await models(shared,['faux-1','vision']);await record('rows before name');
await name(shared,'Public');await record('farthest first');
other.enabled=true;sync();await record('new account pending');
box.enabled=false;sync();await record('use removed while pending');
await state(other,'failed');await record('object failed');
await state(other,'loading');await record('retry still hidden');
await state(other,'live');await record('awaiting first rows');
await name(other,'Public');await models(other,[]);await record('empty list with account label');
await models(other,['faux-1']);await record('id tie break');
box.enabled=true;box.ready=false;box.brand='';box.models=[];sync();await record('regrant requires fresh rows');
await name(box,'Faux');await models(box,['faux-1']);await record('regrant published');
box.name='Billing EU';sync();await record('account renamed');
await models(box,['faux-thinking']);await record('chat model removed');
await models(box,['faux-1']);await record('chat model restored');
await refs.get('model').models.send(null,true);box.failed=true;await record('rows failed');
await models(box,['faux-1']);await record('same rows restored');
await refs.get('shared').providerName.send(null,true);shared.failed=true;await record('provider name failed');
await name(shared,'Public');shared.failed=false;await record('provider name restored');
await state(box,'failed');await record('provider object failed');
await state(box,'loading');await record('no stale rows during retry');
await state(box,'live');await record('provider object restored');
shared.depth=0;box.depth=8;sync();await record('moved between scopes');
other.enabled=false;sync();await record('kind removed');
box.enabled=false;shared.enabled=false;sync();await record('all withdrawn');
holding.release();
assert.equal(held,released);
assert.equal(refs.size,0);
assert.equal(grants.length,32);
assert.equal(trace.length,27);
const file=new URL('../hashish/testing/testdata/pi-session-providers.json',import.meta.url);
const expected=JSON.stringify({revision,trace,grants})+'\n';
if(mode==='--write')writeFileSync(file,expected);
else assert.equal(readFileSync(file,'utf8'),expected);
console.log('Pi session providers',trace.length,'snapshots,',grants.length,'admissions,',released,'holds released');
