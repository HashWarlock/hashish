// Replay the pinned Markdown selectors, size checks, anchor placement and
// session send. Only the DOM, element IDs, host access and queue are adapters.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo,mode]=process.argv.slice(2);
if (!repo || !['--write','--check'].includes(mode) || process.argv.length!==4)
  throw Error('Usage: node scripts/vroom-review-host-conformance.mjs <pi-repository> --check|--write');
const {revision,projects}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[a-f0-9]{40}$/);
const git=(...args)=>execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}
});
const root=revision+':apps/roam';
assert.equal(git('rev-parse','--verify',root).trim(),projects['apps/roam'].tree);
const source=path=>git('cat-file','blob',root+'/'+path+'.ts');
const md=name=>source('plugins/markdown-documents/'+name);
function from(text,needle){
  const offset=text.indexOf(needle);
  assert.ok(offset>=0,needle);
  return text.slice(offset);
}
function declaration(text,name){
  const start=from(text,'function '+name+'(');
  const end=start.indexOf('\n}');
  assert.ok(end>0);
  return start.slice(0,end+2);
}
function constant(text,name){
  const match=text.match(new RegExp('^export const '+name+' = (.+);','m'));
  assert.ok(match,name);
  return match[0];
}
async function load(text){
  const js=stripTypeScriptTypes(text,{mode:'strip'});
  assert.doesNotMatch(js,/\bimport\s*[(.'"]|^\s*import\s/m);
  return import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));
}
const contract=md('contract');
const words=await load(constant(contract,'QUOTE_MAX')+'\n'+from(md('source-range'),'const SEARCH_MAX'));
const selections=[];
function select(source,selected,before='',repeat=1,tail=''){
  const value=source.repeat(repeat)+tail;
  const spaced=words.spaced(selected).trim();
  const occurrence=words.countStarting(words.spaced(before+selected),spaced,words.spaced(before).length);
  const result=words.wordsIn(value,spaced,occurrence);
  const range=result??{start:0,end:value.length};
  selections.push({source,repeat,tail,selected,before,...range,exact:result!==undefined});
}
select('Ship the **first** step.','the first step');
select('a ' + String.fromCharCode(96)+'code'+String.fromCharCode(96)+' b','a code b');
select('- one\n- two\n','one two');
select('1. one\n2. two','one two');
select('# Title\n\nPara','Title\n\nPara');
select('version 2. foo','version 2. foo');
select('version 2. foo','version foo');
select('see [docs](https://example.com) now','see docs now');
select('take a step, then a step','step','take a step, then a ');
select('banana','ana','ban');
select('[go](https://site/a(b)/draft) draft','draft');
select('![draft](x.png) draft','draft');
select('1. item 1','1');
select(String.fromCharCode(96).repeat(3)+'ts\nts here\n'+String.fromCharCode(96).repeat(3),'ts');
select('   ~~~lang\nlang\n~~~','lang');
select('Compare 🌍 **one** and two','🌍 one');
select('A\t\tB **bold** C','A B bold');
select('one  **two**\n\nthree','one two three');
select('[draft]: https://x\nreal draft','draft');
select('*','*z','',18000,'x *z');
const text=source('src/things/thing-text');
const errors='const messages={message:key=>key}, invalid=(_,message)=>new Error(message), forbidden=message=>new Error(message);';
const sizes=await load([
  errors,constant(contract,'DOCUMENT_BYTES_MAX'),declaration(md('server'),'checkSize'),
  declaration(text,'checkLength'),declaration(text,'tooLong'),'export {checkSize,checkLength};'
].join('\n'));
assert.equal(sizes.DOCUMENT_BYTES_MAX,2097152);
const boundaries=[];
for (const [unit,max] of [['x',2097152],['€',699050],['🌍',524288]]) {
  for(const count of [max-1,max,max+1,unit==='🌍'?1048576:2097152,unit==='🌍'?1048577:2097153]) {
    const value=unit.repeat(count);
    const accepted=f=>{try{f();return true}catch(e){assert.match(e.message,/at most/);return false}};
    const state=length=>({text:{text:{length}}});
    boundaries.push({unit,count,
      write:accepted(()=>sizes.checkSize(value)),
      typing:accepted(()=>sizes.checkLength(state(value.length),state(0),sizes.DOCUMENT_BYTES_MAX,'plan'))});
  }
}
const anchors=await load(from(source('src/things/text-anchor'),'export function anchorOf'));
// IDs are distinct even when identical visible characters are reinserted.
// Resolve removed IDs to the surviving neighbor in the requested direction.
let sequence=0;
const fresh=n=>Array.from({length:n},()=>({bunchId:'local',counter:sequence++,live:true}));
let order=fresh(12);
function list(items){
  const live=items.filter(x=>x.live);
  return {at:i=>live[i],isKnown:id=>items.some(r=>r.counter===id.counter),indexOf:(id,bias)=>{
    const i=items.findIndex(r=>r.counter===id.counter);
    return items.slice(0,i).filter(x=>x.live).length-Number(!items[i].live&&bias==='left');
  }};
}
let anchor=anchors.anchorOf(list(order),'one',4,9);
const moves=[];
for(const [start,end,inserted,fold] of [[0,0,3,false],[9,9,1,false],[0,2,0,true],[5,6,0,false],[5,10,0,true],[5,5,5,false]]){
  const live=order.filter(r=>r.live);
  const at=order.indexOf(live[start]);
  for(const row of live.slice(start,end))row.live=false;
  order.splice(at,0,...fresh(inserted));
  const before=list(order);
  if(fold){
    const next=fresh(order.filter(x=>x.live).length);
    if(anchor!=='deleted')anchor=anchors.acrossFold({from:anchor.lineage,into:'next',before,after:list(next)},anchor);
    order=next;
  }
  const range=anchor==='deleted'?'deleted':anchors.placeOf(list(order),anchor);
  if(range==='deleted')anchor='deleted';
  moves.push({start,end,inserted,fold,units:live.length,lo:range.from??0,hi:range.to??0});
}
assert.ok(moves.at(-1).hi===0);

const send=await load([
  constant(contract,'QUOTE_MAX'),constant(source('plugins/sessions/contract'),'SAID_MAX'),errors,
  'const SessionWorkspace={name:"session"},SessionAccess={},SessionControl={},DocumentComments={kind:"comment"};',
  'const sessionOf=x=>x,callerKey=p=>p.person,withAbortSignal=ctx=>ctx;',
  'const until=async (x,pred)=>pred(x)?x:new Promise(()=>{});',
  from(md('sends'),'export async function sent(')
].join('\n'));
const document='018f1234-1234-7000-8000-111111111111';
const requestId='018f1234-1234-7000-8000-222222222222';
const author={kind:'person',person:'reader',name:'Reader'};
const placed=[];
const host={root:async f=>f({get:async()=>({send:async value=>placed.push(value)})})};
const target={host,workspace:'main',document,place:'session',given:{[document]:{depth:0,name:'Plan & "go"'}},
  text:{quote:async()=>[{kind:'text',text:'A & B'}]}};
const input={requestId,comments:[{anchor:{},text:'<approved> & "why"'}]};
const context={principal:author,get:async()=>({answer:{ticks:['send']},release(){}})};
await send.sent(target,input,context);
await assert.rejects(send.sent(target,input,{...context,principal:{kind:'agent'}}),/only a person/);
await assert.rejects(send.sent({...target,place:'place'},input,context),/session/);
await assert.rejects(send.sent(target,input,{...context,get:async()=>({answer:{ticks:[]},release(){}})}),/may not send/);
assert.equal(placed.length,1);
assert.equal(placed[0].requestId,document+':'+requestId);
assert.equal(placed[0].whenBusy,'followUp');
const data=JSON.stringify({revision,selections,boundaries,moves,document,xml:placed[0].text},null,2)+'\n';
const path=new URL('../hashish/internal/roomreviews/pi-review.json',import.meta.url);
if(mode==='--write')writeFileSync(path,data);else assert.equal(readFileSync(path,'utf8'),data);
console.log('Pi live reviews',selections.length,'selections,',boundaries.length,'size pairs,',moves.length,'moves, one delivery and three denials');
