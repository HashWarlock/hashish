// Exercise Pi's decision functions and the store's two-phase subtree check.
// The transaction returns paths from a synthetic workspace tree.
import assert from 'node:assert/strict';
import {readFileSync,writeFileSync} from 'node:fs';
import {source,compile,part,mode,revision} from './vroom-people-conformance.mjs';
import {file,forbidden} from './vroom-workspace-rules.mjs';
import {body,policy} from './vroom-creation-rules.mjs';

const path='test/things/policy.test.ts', kind='test.board', thing='kept';
const {protects,keptRefusal}=compile([
  body(file('policy'),'export function protects('),
  body(file('policy'),'export function keptRefusal(')
].join('\n'),{forbidden,messages:{message:(key,by)=>({key,by})}},'{protects,keptRefusal}');
const cases=[];
compile(part(source(path),'describe("protects",','describe("texts",'),{
  ...policy,protects,assert,NOTE:{kind},describe:(_,fn)=>fn(),it:(title,fn)=>cases.push({title,fn}),
},'{}');
assert.equal(cases.length,2);
for(const {title,fn} of cases){await fn();console.log('passed',title);}
const keeps=new Map([[thing,{kind,field:'tools'}]]);
const steps=[];
let current;
for(const state of ['applying','heldClosed','locked','released','absent']){
  for(const value of ['','true','false','null','1','"true"','""','missing']){
    const fields=new Map();
    if(value!=='missing')fields.set('tools',value===''?{kind:'frozen'}:{kind:'value',value:JSON.parse(value)});
    const by=state==='heldClosed'?'organization':state==='released'?'pi':'admin';
    const entry={...policy.lockOf('seed',fields),by};
    const now=policy.now([],{keeps});
    if(state==='locked')now.locked.set(kind,entry);
    if(['applying','heldClosed'].includes(state))now.gates.set(kind,{...entry,kind:state});
    const refusal=what=>keptRefusal(now,thing,what)?.details.message;
    const direct=refusal('thing'), inside=refusal('inside');
    assert.equal(protects(now,'unlisted'),undefined);
    assert.equal(direct?.by,inside?.by);
    steps.push({state,value,by,protects:!!protects(now,thing),direct:direct?.key??'',
      inside:inside?.key??'',layer:direct?.by??''});
    if(state==='locked'&&value==='true')current=now;
  }
}
const KEEPS_CHANGED=new Error('keeps changed');
const tree={placesOf:async(tx,ids)=>[...ids].map(thing=>({thing,path:tx.get(thing)}))};
const snapshot={now:current};
const keptInside=compile(part(file('store'),'const keptInside = async','/** `write`, run again'),{
  policy:snapshot,tree,keptRefusal,KEEPS_CHANGED,
},'keptInside');
const tx=new Map([[thing,['archived','parent','root']]]);
const staged=await keptInside(tx,'parent');
assert.throws(staged,e=>e.code==='forbidden'&&e.details.message.key==='policyKeptInside');
(await keptInside(tx,'sibling'))();
snapshot.now=policy.now([],{keeps});
staged();
snapshot.now={...current,keeps:new Map(keeps)};
assert.throws(staged,e=>e===KEEPS_CHANGED);
const out=new URL('../hashish/testing/testdata/pi-policy-keeps.json',import.meta.url);
const text=JSON.stringify({revision,path,cases:cases.map(c=>c.title),steps},null,2)+'\n';
if(mode==='--write')writeFileSync(out,text);
else assert.equal(readFileSync(out,'utf8'),text);
console.log('Locked keeps',cases.length,'callbacks',steps.length,'decisions, subtree and commit checks');
