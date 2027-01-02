// Only the description, grouping and summary callbacks are used. The
// four JSX item renderers are never loaded in this headless comparison.
import assert from 'node:assert/strict';
import {source,evaluate,save} from './lib-pinned-roam.mjs';

const code=source('plugins/control/cards.tsx');
const items= /=> <[A-Z]\w*Item [^>\n]+\/>/g;
const subset=code.slice(0,code.indexOf('\n}',code.indexOf('function failed('))+2);
assert.equal(subset.match(items)?.length,4);
const messages={message:(key,...params)=>({key,params})};
const names=['apply','config','errors','restart','list','switch','sources','install','remove','update','retry','check_updates','new'];
const full=name=>'pi__control__plugins__'+name;
const constants=names.map(name=>name.toUpperCase()+'_CARD');
const cards=evaluate(subset.replace(items,'=> null'),{messages},'{'+constants.join(',')+'}');
const cases=[];
let group,current;
function capture(name,args,status){
  const card=cards[name.toUpperCase()+'_CARD'];
  const call={name:full(name),args,status,session:'s1'};
  const label=card.describe(call);
  return {tool:full(name),status,args,expected:{...label,standalone:card.standalone??false,summary:card.summary(3,'later')}};
}
const observed={};
for(const name of names){
  observed[name.toUpperCase()+'_CARD']={describe(call){
    const item=capture(name,call.args,call.status);
    current.push(item);
    return item.expected;
  }};
}
evaluate(source('plugins/control/test/cards.test.tsx'),{assert,...observed,SWITCH_TOOL:full('switch'),
  describe:(name,f)=>{group=name;f()},
  it:(title,run)=>{current=[];run();cases.push({group,title,items:current})}});
assert.deepEqual(cases.map(c=>c.items.length),[6,8]);
const matrix=[];
for(const name of names)for(const state of ['running','done','error','cancelled','interrupted']){
  matrix.push(capture(name,{kind:'object',value:{}},state));
}
assert.equal(matrix.length,65);
save('internal/roomplugins/testdata/pi-control-cards.json',{cases,matrix});
console.log('Pi control cards 2 callbacks, 14 observations and 65 additional tool states');
