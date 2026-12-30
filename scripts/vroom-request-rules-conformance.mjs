// Compare the public resolver with each original callback and an ordered
// grid. Keep the full small examples and a compact checksum of the grid.
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {readFileSync,writeFileSync} from 'node:fs';
import {source,part,compile,mode,revision} from './vroom-people-conformance.mjs';

export const rules=compile(part(source('src/things/request-rules.ts'),'export function first('),
  {},'{first,quorum,majority,everyone,custom,resolveRequest}');

if(import.meta.main){
  const cases=[],calls=[];
  const test=(title,fn)=>{cases.push(title);fn();};
  compile(part(source('test/things/request-rules.test.ts'),'const alice'),{
    assert,test,...rules,resolveRequest:(rule,tally)=>{
      const value=rules.resolveRequest(rule,tally);
      calls.push({rule:JSON.stringify(rule),tally:JSON.stringify(tally),result:JSON.stringify(value??null)});
      return value;
    },
  },'null');
  assert.equal(cases.length,4);assert.equal(calls.length,11);
  const choices=[undefined,'decline',false,true,null,0,'0',{}];
  const grid=createHash('sha256');
  let probes=0;
  for(let n=0;n<=4;n++){
    const addressees=Array.from({length:n},(_,i)=>String(i));
    for(let code=0;code<choices.length**n;code++){
      const responses=[];
      let x=code;
      for(const person of addressees){
        const vote=choices[x%choices.length];x=Math.floor(x/choices.length);
        if(vote===undefined)continue;
        responses.push(vote==='decline'?{kind:'decline',person}:{kind:'answer',person,answer:{vote}});
      }
      for(let removed=0;removed<=2;removed++){
        for(const rule of [rules.first(),rules.quorum(2),rules.everyone(),rules.majority('vote')]){
          const result=rules.resolveRequest(rule,{addressees,removed,responses,expired:false});
          grid.update(JSON.stringify(result??null)+'\n');probes++;
        }
      }
    }
  }
  const file=new URL('../hashish/testing/testdata/request_rules.json',import.meta.url);
  const expected=JSON.stringify({revision,cases,calls,probes,grid:'sha256:'+grid.digest('hex')},null,2)+'\n';
  if(mode==='--write')writeFileSync(file,expected);else assert.equal(readFileSync(file,'utf8'),expected);
  console.log('Request rules',revision,cases.length,'callbacks',calls.length,'examples',probes,'grid decisions');
}
