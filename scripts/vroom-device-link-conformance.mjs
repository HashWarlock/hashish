// Run Pi's sign-in plugin against a private table, synthetic people and a
// deterministic clock. Persist decisions only. No credentials leave memory.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {createHash} from 'node:crypto';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo,mode]=process.argv.slice(2);
assert.ok(repo && process.argv.length===4 && ['--write','--check'].includes(mode));
const revision='24110871cb139a4a4cfb77fcec32cc6ceb147708';
const tree=revision+':apps/roam';
const object=(...args)=>execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'},
});
assert.equal(object('rev-parse','--verify',tree).trim(),'09930b9dc08cb858b6890b412fc852a84f9ed35b');
const source=object('cat-file','blob',tree+'/plugins/sign-in/device-link.ts');
const service=source.slice(source.indexOf('host.serve(DeviceLinks,'),source.indexOf('// A host-lifetime object:'));
const extract=pattern=>source.match(pattern)[0].replace(/^export /,'');
const js=stripTypeScriptTypes([
  extract(/^export const DEVICE_LINK_MS = .+;/m),
  extract(/^function tokenParts\([\s\S]+?^}/m),
  extract(/^export function deviceLinkOrigin\([\s\S]+?^}/m),
  service,
].join('\n'),{mode:'strip'});
assert.doesNotMatch(js,/\bimport\s*[(.'"]|^\s*(?:import|export)\b/m);
let now=0,serial=0,api;
const table=new Map();
const tx={
  put:(_,row)=>table.set(row.person,row),
  get:(_,row)=>table.get(row.person),
  delete:(_,row)=>table.delete(row.person),
  deleteWhere:(_,test)=>{
    for(const person of table.keys()) if(test({person})) table.delete(person);
  },
};
const host={serve:(_,factory)=>{api=factory({},{table:()=>table,tx:run=>run(tx)});}};
const hashToken=value=>createHash('sha256').update(value).digest('hex');
const deps={DeviceLinks:{},DeviceLinksTable:{},host,epochNow:()=>now,epochPlus:(a,b)=>a+b,
  newToken:()=>String(++serial),hashToken,matchesHash:(secret,hash)=>hashToken(secret)===hash,
  inArray:(person,people)=>people.includes(person),isLoopback:url=>url.hostname==='127.0.0.1',
  invalid:()=>new Error('origin'),messages:{message:()=>''}};
const origin=Function(...Object.keys(deps),js+'\nreturn deviceLinkOrigin;')(...Object.values(deps));
const origins=['http://127.0.0.1:12345','https://relay.invalid','file:///tmp','garbage'].map(address=>{
  try {return {address,accepted:origin(address,new Set(),undefined)===address};}
  catch {return {address,accepted:false};}
});
const person='sample.one',other='sample.two';
const rows=[];
for(const scenario of ['valid','wrong','missing','malformed','replaced','forgotten','other','other-removed']) {
  for(const elapsed of [0,599999,600000,600001]) {
    table.clear();
    now=1000;
    const link=await api.mint({person});
    let attempt=link.token,current=link.token;
    if(scenario==='wrong') attempt+='wrong';
    if(scenario==='malformed') attempt='bad';
    if(scenario==='missing') attempt='sample.unknown.1';
    if(scenario==='replaced') current=(await api.mint({person})).token;
    if(scenario==='forgotten') await api.forget({persons:[person]});
    if(scenario==='other') attempt=(await api.mint({person:other})).token;
    if(scenario==='other-removed') await api.forget({persons:[other]});
    now+=elapsed;
    const first=await api.redeem(attempt);
    const remaining=table.has(person);
    const next=await api.redeem(current);
    const replay=await api.redeem(current);
    rows.push({scenario,elapsed,ttl:link.expiresAt-1000,accepted:first===person,remaining,
      retry:next===person,replay:replay===person});
  }
}
const target=new URL('../hashish/internal/canvas/testdata/pi-device-links.json',import.meta.url);
const content=JSON.stringify({revision,origins,rows},null,2)+'\n';
if(mode==='--write') writeFileSync(target,content);
else assert.deepEqual(JSON.parse(readFileSync(target,'utf8')),JSON.parse(content));
console.log('Pinned Pi device links',rows.length,'redemption sequences and',origins.length,'origins');
