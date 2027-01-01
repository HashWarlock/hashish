// Run the real store mutation and both server projections on a tiny
// in-memory document. Host names are synthetic and never resolved.
import assert from 'node:assert/strict';
import {save} from './lib-pinned-roam.mjs';
import {contract,referenceAddress} from './lib-pinned-public-address.mjs';

const other=['z.example','other.example'];
const {read,thing}=referenceAddress(other);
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
