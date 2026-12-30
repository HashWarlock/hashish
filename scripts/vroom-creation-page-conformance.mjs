// Exercise every pinned override and "+ New" callback. Trace inputs
// and the returned rows before reducing them to stable IDs for V.
import assert from 'node:assert/strict';
import {readFileSync,writeFileSync} from 'node:fs';
import {source,compile,part,mode,revision} from './vroom-people-conformance.mjs';
const state=source('src/things/override-state.ts');
const fold=source('src/things/fold.ts');
const add=source('plugins/things/add-offers.ts');
const api=compile([
  part(fold,'export function foldName(','/**\n * A row a page sorts'),
  part(state,'const applies ='),part(add,'export function offersFrom('),
].join('\n'),{NO_KIND:''},'{inEffectOf,overrideStateOf,offersFrom,offersOf,isFolded,interfaceOffers}');
const identity=x=>x,ids={plugin:identity,thing:identity,workspace:identity,kind:identity};
const cases=[];
let active;
function run(file,begin,hooks){
  const original=source(file);
  const lines=original.split('\n').flatMap((s,i)=>s.trimStart().startsWith('it(')?[i+1]:[]);
  compile(part(original,begin),{ids,assert,...hooks,describe:(_,fn)=>fn(),it:(title,fn)=>{
    const line=lines.shift();
    assert.ok(original.split('\n')[line-1].includes(JSON.stringify(title)),title);
    active={file,line,title,steps:[]};
    fn();
    assert.ok(active.steps.length);
    cases.push(active);
  }},'null');
  assert.deepEqual(lines,[]);
}
const project=rows=>rows.map(({thing,kind,from,letIn,hidden,fixed,places})=>({thing,kind,from:from??'',letIn,hidden,fixed,places}));
const fields=o=>({makes:o.makes,kind:o.kind,plugin:o.plugin,face:o.implements,title:o.title,
  overrides:o.overrides??'',overriding:o.overriding});
const step=(method,args,expected)=>active.steps.push({method,args:JSON.stringify(args),expected:JSON.stringify(expected)});
run('test/things/override-state.test.ts','const DEFAULTS =',{
  inEffectOf(rows,kind){
    const found=api.inEffectOf(rows,kind);
    step('effective',{rows:project(rows),kind},found?.thing??'');return found;
  },
  overrideStateOf(rows,kind,makes,may){
    const s=api.overrideStateOf(rows,kind,makes,may);
    step('settings',{rows:project(rows),kind,makes,...may},{
      effective:s.inEffect?.thing??'',here:s.here,overrides:s.overrides??'',hidden:s.hiddenAbove.map(r=>r.thing),
      change:s.changeHere,mine:s.mine?.thing??'',useAbove:s.useAbove,show:s.show,after:s.after?.thing??''});
    return s;
  },
});
run('plugins/things/test/add-offers.test.ts','const offer =',{
  isFolded:api.isFolded,
  offersFrom(makes,read,wanted,above,titleOf){
    const result=api.offersFrom(makes,read,wanted,above,titleOf);
    const catalog=[...Object.values(read.kinds),...Object.values(read.workspaceKinds)].map(k=>({
      name:k.name,plugin:k.plugin,title:titleOf(k.name),face:k.implements??'',
      workspace:k.name in read.workspaceKinds,single:k.override??false}));
    step('offers',{makes,catalog,wanted:wanted??'',known:above.kind==='rows',rows:project(above.rows??[])},result.map(fields));
    return result;
  },
  offersOf(offers,recommended,folded,query,heading){
    const result=api.offersOf(offers,recommended,folded,query,heading);
    // Check the drill-down function against each group in the full menu.
    if(!query)for(const group of [...result.things,...result.configuration]){
      if(group.kind==='interface')assert.deepEqual(api.interfaceOffers(offers,recommended,group.name),group.offers);
    }
    const headings={};
    if(heading)for(const o of offers)if(o.implements)headings[o.implements]=heading(o.implements);
    const choices=rows=>rows.map(x=>({face:x.name??'',title:x.title??x.offer.title,folded:api.isFolded(x,folded),
      offers:(x.kind==='offer'?[x.offer]:x.offers).map(fields)}));
    step('sections',{offers:offers.map(fields),recommended,folded:[...folded],query,headings},{
      recommended:result.recommended.map(fields),places:result.places.map(fields),
      things:choices(result.things),configuration:choices(result.configuration)});
    return result;
  },
});
const out=new URL('../hashish/testing/testdata/creation_page.json',import.meta.url);
const expected=JSON.stringify({revision,cases},null,2)+'\n';
if(mode==='--write')writeFileSync(out,expected);
else assert.equal(readFileSync(out,'utf8'),expected,'Creation page trace changed');
assert.equal(cases.length,27);
console.log('Creation page',cases.length,'callbacks',cases.flatMap(c=>c.steps).length,'decisions');
