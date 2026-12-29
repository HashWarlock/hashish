// Committed synthetic Pi records only. Never load a user's conversation.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo,mode]=process.argv.slice(2);
assert.ok(repo && process.argv.length===4 && ['--write','--check'].includes(mode));
const revision='24110871cb139a4a4cfb77fcec32cc6ceb147708';
const source=path=>execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',
  revision+':apps/roam/plugins/'+path+'.ts'],{encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}});
const harness=source('harness/contract'),context=source('context/history-excerpts');
assert.ok(harness.includes('export const INPUT_ENTRY = harnessPlugin.id("input")'));
const block=harness.slice(harness.indexOf('export function inputAuthor('),
  harness.indexOf('[];',harness.indexOf('const NO_MENTIONS:'))+3);
const lib=block+'\n'+context.slice(context.indexOf('export const READ_BUDGET'));
const {excerptPage,READ_BUDGET}=Function('INPUT_ENTRY','"use strict";\n'+
  stripTypeScriptTypes(lib.replace(/^export /gm,''))+'\nreturn {excerptPage,READ_BUDGET}')('pi.harness.input');
assert.equal(READ_BUDGET,50000);
const text=text=>({type:'text',text});
const hidden=text('private sentinel');
const user=content=>({kind:'pi.user',model:[{role:'user',content}]});
const agent=(...content)=>({kind:'pi.assistant',model:[{role:'assistant',content}]});
const call=id=>({type:'toolCall',id,name:'read',arguments:{file:'private sentinel'}});
const result=(id,isError)=>({kind:'pi.tool-result',model:[{role:'toolResult',toolCallId:id,isError,content:[hidden]}]});
const sender=(kind,main=false)=>({
  ...user([hidden,hidden,text('Review @brief'),hidden,hidden]),kind:'pi.harness.input',
  data:{author:{kind,name:'Ann',main},chat:{messages:1},mentions:[{blocks:1},{blocks:1}]}
});
const records=[
  [sender('person'),user([{type:'image',data:'private sentinel'}])],
  [agent({type:'thinking',thinking:'private sentinel'},text('Looking.'),call('a')),result('a',false),
    {...user('private sentinel'),kind:'pi.compaction'},{...user('Continue.'),kind:'pi.reset'},{kind:'pi.reset'}],
  [agent(call('a'),call('b')),result('a',true),agent(),user('出荷 🟢')],
  [sender('agent'),sender('subagent'),sender('plugin'),sender('conversation'),sender('conversation',true)],
  [{...user([hidden,text('Hello')]),kind:'custom',data:{harness:'drawn',author:{kind:'person',name:'Q'.repeat(320)}}}],
  [user('x'.repeat(30000)),user('x'.repeat(30000)),user('short')],
  [user('x'.repeat(50200))],[user('x'.repeat(49990))],[user('x'.repeat(49991)),user('after')],
  [],[result('hidden',true)]
];
const cases=records.map(items=>{
  const rows=items.map((r,i)=>({conversationId:1,id:i+1,...r}));
  const expected=excerptPage(rows);
  assert.ok(!JSON.stringify(expected).includes('private sentinel'));
  return {rows,expected};
});
// Keep long runs compact in source control without changing the replay.
const body=JSON.stringify({revision,cases},(_key,value)=>
  typeof value==='string' && /^x{1000,}$/.test(value)?{repeat:value.length}:value,2)+'\n';
const out=new URL('../hashish/internal/durable/testdata/pi-history-quotes.json',import.meta.url);
if(mode==='--write')writeFileSync(out,body);
else assert.equal(readFileSync(out,'utf8'),body);
console.log('Vroom quoted history',cases.length,'pages,',records.flat().length,'input records,',READ_BUDGET,'unit limit');
