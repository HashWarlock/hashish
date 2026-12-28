// File mentions only. Use the actual pinned transcript declarations with
// minimal adapters for Elanor chips, key bindings and an opaque file handle.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo,mode]=process.argv.slice(2);
if (!repo || !['--write','--check'].includes(mode) || process.argv.length!==4)
  throw Error('Usage: node scripts/vroom-prompt-conformance.mjs <pi-repository> --check|--write');
const {revision,projects}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[a-f0-9]{40}$/);
const git=(...args)=>execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}
});
const root=revision+':apps/roam';
assert.equal(git('rev-parse','--verify',root).trim(),projects['apps/roam'].tree);
const source=name=>git('cat-file','blob',root+'/plugins/transcript/'+name);
function declaration(text,name) {
  const start=text.indexOf('function '+name+'('), end=text.indexOf('\n}',start);
  assert.ok(start>=0 && end>start,name);
  return text.slice(start,end+2);
}
async function load(text) {
  const js=stripTypeScriptTypes(text,{mode:'strip'});
  assert.doesNotMatch(js,/\bimport\s*[(.'"]|^\s*import\s/m);
  return import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));
}
const chips=source('chips.tsx'), uploads=source('uploads.ts');
const deletion=chips.match(/^export const chipDeletion = .*;$/m)?.[0];
assert.ok(deletion);
const pi=await load([
  'const Composer={isChip:item=>typeof item!=="string"};',
  declaration(source('named-mention.ts'),'withChipAt'),
  ...['toParts','mentionPart','saidText'].map(name=>declaration(chips,name)),
  ...['pendingOf','withMentions'].map(name=>declaration(uploads,name)),
  deletion,'export {withChipAt,toParts,saidText,pendingOf,withMentions};'
].join('\n'));
const chip=label=>({kind:'mention',type:'file',id:'local-'+label,subject:{path:label},label});
const goal=chip('plan/goal.md'), flow=chip('design/flow.txt');
const text=list=>pi.saidText(pi.toParts(list));
const edits=[];
for(const [before,trigger,after] of [
  [[], '@flow', []],
  [['🖊 Compare '], '@flow', [' next.']],
  [[goal,'\nRead '], '@design/fl', [' afterwards.']],
  [['Compare ',goal,' to '], '@flow', []],
  [['See '], '@flow', [' plus ',goal]],
  [[goal], '@flow', ['\n']]
]){
  const join=parts=>parts.reduce((out,p)=>{
    if(typeof p==='string' && typeof out.at(-1)==='string') out[out.length-1]+=p;
    else out.push(p);
    return out;
  },[]);
  const start=before.reduce((n,p)=>n+(typeof p==='string'?p.length:1),0);
  const value=join([...before,trigger,...after]);
  const at={start,end:start+trigger.length,text:trigger};
  const result=pi.withChipAt(value,at,flow);
  assert.ok(result);
  edits.push({value,at,chip:flow,result,text:text(result),deletion:pi.chipDeletion(flow)});
}
const job={chip:{kind:'upload',id:'transient',label:'Flow.txt'},file:{size:170}};
const draft=['Review ',goal,' and ',job.chip];
const held=pi.withMentions(draft,new Map());
const landed=pi.withMentions(held,new Map([[job.chip.id,flow]]));
const upload={pending:pi.pendingOf(job),held,landed,text:text(landed)};

// Exercise the field's actual handler without a chat target. The input
// method, popup and default binding matches are supplied by the test.
const composer=source('composer.tsx'), keys=source('composer-keys.ts');
const start=composer.indexOf('const native = event.nativeEvent;',composer.indexOf('const onPromptKey'));
const end=composer.indexOf('\n\t\t},',start);
assert.ok(start>0 && end>start);
for(const [name,key] of [['Send','enter'],['Queue','alt+enter']]) {
  const binding=keys.split('export const '+name+': Command = {')[1]?.split('};')[0];
  assert.ok(binding?.includes('keys: ["'+key+'"]'));
}
const {handle}=await load('export function handle(event,touch,isSend,isQueue,sendAs){'+
  'const latest={current:{props:{}}};\n'+composer.slice(start,end)+'\n}');
const enter=[];
for(const touch of [false,true]) for(const input of ['plain','shift','ctrl','meta','ime','229','handled','popup','queue']){
  const nativeEvent={key:'Enter',isComposing:input==='ime',keyCode:input==='229'?229:13,
    ctrlKey:input==='ctrl',metaKey:input==='meta',shiftKey:input==='shift',altKey:input==='queue'};
  let action='editor';
  handle({nativeEvent,defaultPrevented:input==='handled',currentTarget:{hasAttribute:()=>input==='popup'},
    preventDefault(){action='held'}},touch,()=>['plain','ime','229','handled','popup'].includes(input),
    ()=>input==='queue',mode=>{action=mode});
  enter.push({touch,input,action});
}
const data=JSON.stringify({revision,edits,upload,enter},null,2)+'\n';
const path=new URL('../test/integration/pi-prompt.json',import.meta.url);
if (mode==='--write') writeFileSync(path,data);
else assert.equal(readFileSync(path,'utf8'),data);
console.log('Pi prompt',edits.length,'mentions,',enter.length,'key events and a pending upload through landing');
