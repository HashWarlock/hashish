// Run the real store mutation and both server projections on a tiny
// in-memory document. Host names are synthetic and never resolved.
import assert from 'node:assert/strict';
import {source,evaluate,save} from './lib-pinned-roam.mjs';

const file=name=>source('plugins/public-address/'+name+'.ts');
const {hostNameOf}=evaluate(source('src/api/v1/shared/host-name.ts'),{},'{hostNameOf}');
const identity=x=>x;
const publicAddressPlugin={thing:(_,v)=>v,document:(_,v)=>v,local:(_,v)=>v,id:identity};
const common={publicAddressPlugin,obj:identity,arr:(of,options)=>({of,...options}),str:identity,
  opt:identity,method:identity,messages:{message:identity},viewer:'viewer'};
const contract=evaluate(file('contract'),common,'{Host,Hosts,HostsChange,HOSTS_MAX,PublicAddressKind}');
assert.equal(contract.PublicAddressKind.ticks.read.atLeast,'viewer');
assert.equal(contract.PublicAddressKind.ticks.edit.atLeast,undefined);
const {serveStore,PublicAddressStore}=evaluate(file('store'),{...common,...contract,hostNameOf,
  invalid:()=>Error('invalid')},'{serveStore,PublicAddressStore}');
const other=['z.example','other.example'];
const Http={},PublicAddresses={};
let current,store,thing,contributions=new Map();
const self={
  get:()=>store,
  document:spec=>{
    current=spec.initial();
    return {read:()=>current,change:async fn=>{
      const draft=structuredClone(current);fn(draft);current=draft;
    }};
  },
  derive:(inputs,fn)=>({read:()=>fn(inputs.map(x=>x.read()))}),
  registry:()=>({read:()=>({hosts:new Set([...other,...current.hosts])})}),
  contribute:(target,derived)=>contributions.set(target,derived)
};
const host={serve:(_,make)=>{store=make({},self);}};
evaluate(file('server'),{...common,...contract,serveStore,PublicAddressStore,Http,PublicAddresses,
  defineFacet:fn=>fn(host),thingServer:(_,kind,{implement})=>{thing=implement({self});},
  contribute:(_,name,fn)=>fn(self)});
const read=()=>{
  const {hosts}=contributions.get(Http).read();
  assert.deepEqual(hosts,thing.hosts().read());
  return {hosts,others:thing.others().read(),origin:contributions.get(PublicAddresses).read()?.origin??''};
};
const steps=[];
async function change(add=[],remove=[]){
  const before=read();
  let refused=false;
  try{
    for(const names of [add,remove]){
      if(names.length>contract.Hosts.max || names.some(x=>x.length>contract.Host.max ||
        !new RegExp(contract.Host.pattern).test(x)))throw Error('invalid');
    }
    assert.deepEqual(await thing.change({add,remove},{}),read().hosts);
  }catch(e){if(e.message!=='invalid')throw e;refused=true;assert.deepEqual(read(),before);}
  steps.push({add,remove,refused,...read()});
}
await change();
await change(['first.example','next.example','other.example','first.example']);
await change(['first.example','third.example'],['missing.example','first.example']);
await change(['bad.example:443','lost.example'],['third.example']);
await change(['ok.example:8443','127.0.0.1:80'],['other.example']);
for(const host of ['host:0001','host:0','host:65535','host:65536','bad:99999','host:',
  'Upper','name.','a..b','a.b','a.b-','a.-b','a_b','bad/x','user@example','*.dev','[::1]',
  '127.1','0x7f.0.0.1','0x7f000001','host.123','01.2.3.4','1.2.3.4','xn--mnchen-3ya.example',
  'xn--a.example','a'.repeat(261)]){
  await change([host]);
}
await change([],read().hosts);
const many=Array.from({length:33},(_,i)=>'many-'+i+'.example');
await change(many);
await change(many.slice(0,32));
await change(['last.example']);
await change(['last.example'],[many[0]]);
await change([],read().hosts);
save('internal/roomplugins/testdata/pi-address.json',{other,steps});
console.log(steps.length,'changes and projections,',steps.filter(x=>x.refused).length,'refusals');
