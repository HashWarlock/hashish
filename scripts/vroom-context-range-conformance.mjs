// Node 24. Replay the pinned range reducer on already-visible records.
// The entry-kind predicate is supplied using the pinned SystemEntry name.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';

const [repo,mode] = process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length !== 4)
  throw Error('Usage: node scripts/vroom-context-range-conformance.mjs <pi-repository> --check|--write');
const {revision,projects}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[0-9a-f]{40}$/);
const git=(...args)=>execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'},
});
assert.equal(git('cat-file','-t',revision).trim(),'commit');
function blob(project,file) {
  const root=revision+':'+project;
  assert.equal(git('rev-parse','--verify',root).trim(),projects[project].tree);
  return git('cat-file','blob',root+'/src/'+file);
}
const context = blob('packages/durable','harness/context.ts');
const system = blob('packages/durable','entries.ts').match(/export const SystemEntry = defineEntry\("([^"]+)"\)/)?.[1];
assert.equal(system,'pi.system');
const helpers = context.slice(context.indexOf('const SCAN_PAGE_SIZE'));
const stripped = stripTypeScriptTypes(helpers,{mode:'strip'});
assert.doesNotMatch(stripped,/\bimport\s*[(.'"]|^\s*import\s/m);
const js = stripped.replace(/^export /gm,'');
const oracle = new Function('SystemEntry', js+'\nreturn {deriveRange,advanceRange,rangeEntry};')({is:entry=>entry.kind===system});
const user=content=>({role:'user',content});
const sys=content=>({role:'system',content});
const text=text=>({type:'text',text});
const response=(label,stopReason='stop')=>({role:'assistant',content:[text(label)],stopReason,timestamp:17});
const call=id=>({type:'toolCall',id,name:'review',arguments:{topic:'release'}});
const calls=(...ids)=>({role:'assistant',content:ids.map(call),stopReason:'toolUse',timestamp:29});
const result=(toolCallId,value)=>({role:'toolResult',toolCallId,toolName:'review',content:[text(value)],timestamp:30,isError:false});
const row=(id,...model)=>({id,kind:'entry',model});
const head=(id,start,...model)=>({...row(id,...model),kind:'summary',head:start});
const baseline=(id,content='system')=>({...row(id,sys(content)),kind:system});
const edit=(id,target,...messages)=>({id,kind:'edit',edits:[messages.length?{target,action:'replace',messages}:{target,action:'omit'}]});
const cases=[];
function exercise(name,batches,current=true){
  const initial=batches[0];
  const bounds={head:initial.findLast(e=>'head' in e),tail:initial.at(-1)?.id||0};
  let range=oracle.deriveRange(bounds,initial.filter(e=>e.id>=(bounds.head?.head??0)),current);
  const states=[];
  for(const [index,batch] of batches.entries()){
    if(index)range=oracle.advanceRange(range,batch);
    if(!range){states.push(null);break}
    const {head,entries,contributions,messages}=range.view;
    const ids=range.entries.map(e=>e.id);
    const probes=[0,...ids,ids.at(-1)+1 || 1].map(id=>[id,oracle.rangeEntry(range,id)?.id??0]);
    states.push({view:{head:head??null,entries,contributions,messages},probes});
  }
  assert.equal(states.length,batches.length);
  cases.push({name,current,batches,states});
}
exercise('empty',[[],[row(4,user('begin'))],[]]);
exercise('system-after-user',[[row(1,user('topic')),row(3,user('why?'))],[row(5,sys('rules'))]]);
exercise('baseline',[[row(2,response('old'))],[baseline(4)],[edit(5,4,sys('system'))],[edit(6,4)],[baseline(7)]]);
exercise('blocked-baseline',[[row(1,sys('one')),row(2,response('reply')),edit(3,1)],[baseline(4)]]);
exercise('blocked-by-replaced',[[row(1,user('input')),edit(3,1,sys('gone')),edit(4,1),row(5,response('reply'))],[baseline(6)]]);
exercise('queued-edit',[[edit(3,7,user('new'))],[row(7,user('original'))],[edit(8,7)],[edit(9,7,user('current'))]]);
exercise('reset',[[row(1,user('first')),row(2,response('second'))],[head(5,5)],[row(8,user('after')),baseline(9)]]);
exercise('hidden-head-edits',[[row(1,user('past')),row(2,response('kept'))],[{...head(4,2,user('summary')),edits:edit(4,2,user('changed')).edits}],[head(7,2,user('new summary')),baseline(8)]]);
exercise('compact',[[row(1,user('past')),row(2,response('kept')),head(3,2,user('summary'))],[baseline(5)],[head(8,3,user('again'))],[head(10,2)]]);
exercise('historical',[[row(1,user('pinned'))],[row(9,user('ignored'))]],false);
exercise('exclusions',[[row(1,...['aborted','error','deferred','length','stop'].map(reason=>response(reason,reason)))]]);
exercise('multiple-tools',[[row(1,result('orphan','discard')),row(2,calls('a','b','c'))],[row(3,result('b','first'),user('steer'),result('b','second'))],[row(4,result('a','late'))],[row(6,response('next'),result('c','orphan'))]]);
for(const n of [1,2,3,4,5,6]){
 const ids=Array.from({length:n},(_,i)=>'call-'+i);
 for(const reverse of [true,false]){
   const order=reverse?ids.toReversed():ids;
   exercise('order-'+n+'-'+reverse,[[row(1,calls(...ids))],[row(2,...order.map(id=>result(id,'ok'))),row(4,user('continue'))]]);
 }
}
const fixture={revision,cases};
const output=new URL('../hashish/internal/durable/testdata/pi-context-range.json',import.meta.url);
const encoded=JSON.stringify(fixture)+'\n';
if(mode==='--write')writeFileSync(output,encoded);
else assert.equal(readFileSync(output,'utf8'),encoded);
console.log('Durable context:',cases.length,'traces,',cases.flatMap(c=>c.states).length,'states,',cases.flatMap(c=>c.states).reduce((n,s)=>n+(s?.probes.length??0),0),'lookups',mode);
