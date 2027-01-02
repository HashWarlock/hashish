// Shared Pi store and server on an isolated document, pinned to upstream.json.
import assert from 'node:assert/strict';
import {source,evaluate} from './lib-pinned-roam.mjs';

export const file=name=>source('plugins/public-address/'+name+'.ts');
export const {hostNameOf}=evaluate(source('src/api/v1/shared/host-name.ts'),{},'{hostNameOf}');
const identity=x=>x;
const publicAddressPlugin={thing:(_,v)=>v,document:(_,v)=>v,local:(_,v)=>v,id:identity};
const common={publicAddressPlugin,obj:identity,arr:(of,options)=>({of,...options}),str:identity,
  opt:identity,method:identity,messages:{message:identity},viewer:'viewer'};
export const contract=evaluate(file('contract'),common,'{Host,Hosts,HostsChange,HOSTS_MAX,PublicAddressKind}');
assert.equal(contract.PublicAddressKind.ticks.read.atLeast,'viewer');
assert.equal(contract.PublicAddressKind.ticks.edit.atLeast,undefined);
const {serveStore,PublicAddressStore}=evaluate(file('store'),{...common,...contract,hostNameOf,
  invalid:()=>Error('invalid')},'{serveStore,PublicAddressStore}');
export function referenceAddress(other) {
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
  return {read,thing};
}
