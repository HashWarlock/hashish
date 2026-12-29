// Capture Pi's role, deciding row and plugin roles for the original test
// callbacks. Also enumerate three independently absent or ranked rows
// across two parties, two opening paths and four privacy configurations.
import assert from 'node:assert/strict';
import {readFileSync,writeFileSync} from 'node:fs';
import {source,part,compile,revision,mode} from './vroom-people-conformance.mjs';

const suite=source('test/things/thing-rung.test.ts'),rungs=source('src/things/rungs.ts');
const labels=['none','viewer','participant','editor','admin'];
const bindings=Object.fromEntries(labels.map(role=>[role,role]));
const {roleOnN,walkOf}=compile([
  part(rungs,'export const RUNGS =',';')+';',part(rungs,'export function higherRole'),
  part(source('src/things/role-at.ts'),'export const NO_ROLE'),
  part(source('src/things/thing-rung.ts'),'export function homeWalkOf'),
  part(suite,'const KIM:','describe("a thing from above'),
].join('\n'),bindings,'{roleOnN,walkOf}');
function answer({role,extras,decided}){
  return {role,extras,at:decided?.at??'',party:decided?.partyKey??''};
}
const examples=[];
let name;
compile([part(suite,'const CASES:','/** Each place'),part(suite,'describe("a thing from above')].join('\n'),{
  ...bindings,assert,describe:(_,cb)=>cb(),it:(title,cb)=>{name=title;cb();},
  roleOnN(rows,through,privates){
    const result=roleOnN(rows,through,privates);
    examples.push({name,walk:walkOf(through,privates).map(({at,private:p})=>({at,is_private:p})),
      rows:rows.map(([at,party,role,extras=[]])=>({at,party,role,extras})),expected:answer(result)});
    return result;
  },
},'null');
assert.equal(examples.length,(part(suite,'const CASES:','/** Each place').match(/expected: /g)??[]).length+1);
let grid='';
for(const through of ['P','S'])for(const party of ['Kim','G'])for(let mask=0;mask<4;mask++){
  const privates=['P','S'].filter((_,i)=>mask&(1<<i));
  for(let code=0;code<216;code++){
    const rows=[];
    for(const [i,at] of ['N','P','S'].entries()){
      const rank=Math.floor(code/6**i)%6;
      if(rank)rows.push([at,at==='N'?party:'Kim',labels[rank-1],[at]]);
    }
    const {role,at,party:who,extras}=answer(roleOnN(rows,through,privates));
    const tags=['','N','P','PN','NP'].indexOf(extras.join(''));
    assert.ok(tags>=0);
    grid+=String(labels.indexOf(role))+(at||'-')+(who[0]||'-')+tags;
  }
}
assert.equal(grid.length,3456*4);
const out=new URL('../hashish/internal/roomroles/testdata/pi-thing-rung.json',import.meta.url);
const expected=JSON.stringify({revision,examples,grid})+'\n';
if(mode==='--write')writeFileSync(out,expected);
else assert.equal(readFileSync(out,'utf8'),expected,'Pinned item role answers differ');
console.log('Item roles |',examples.length,'original cases and',grid.length/4,'generated decisions');
