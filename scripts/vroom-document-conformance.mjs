// Compare Vroom with the pinned Roam document decisions. Node 24.
// Read only from a trusted local Pi repository. No package installation.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { readFileSync, writeFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';

const [repo, mode] = process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length !== 4)
  throw Error('Usage: node scripts/vroom-document-conformance.mjs <pi-repository> --check|--write');
const { revision } = JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json', import.meta.url)));
assert.match(revision,/^[0-9a-f]{40}$/);
function source(path) {
  return execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',
    revision+':apps/roam/'+path+'.ts'],{encoding:'utf8'});
}
const text = source('src/things/thing-text');
const mutations = source('src/things/text-mutations');
const anchors = source('src/things/text-anchor');
const contract = source('plugins/markdown-documents/contract');
const sends = source('plugins/markdown-documents/sends');

// Import the original top-level functions, including private helpers. Keep
// their decisions intact. The host, schemas and live document log are not
// needed to compare one caller operating on an exact, unchanging snapshot.
function declarations(file, names) {
  return names.map(name=>{
    const start = file.search(new RegExp('^(?:export )?function '+name+'\\(', 'm'));
    const end = file.indexOf('\n}',start);
    assert.ok(start>=0 && end>start,'Missing Pi declaration '+name);
    return file.slice(start,end+2);
  }).join('\n');
}
function constant(file, name) {
  const line = file.match(new RegExp('^(?:export )?const '+name+'(?:: [\\w]+)? = .+;', 'm'));
  assert.ok(line,'Missing Pi constant '+name);
  return line[0];
}
// Run sent's complete projection from the single quote read through XML
// rendering. Session admission and delivery lie outside this comparison.
const first=sends.indexOf('const quotes = await shared.quote(');
const last=sends.indexOf('const length = codePoints(text);',first);
assert.ok(first>=0 && last>first,'Missing Pi sent projection');
const pinned = [
  constant(contract,'QUOTE_MAX'),
  declarations(mutations,['deleteOf','splitsPair','isHigh','isLow']),
  declarations(anchors,['anchorOf','placeOf']),
  declarations(text,['quoted','replacementsAsMutations','stretchAsMutations','appliedAll','preview','textRefused']),
  constant(sends,'isLowSurrogate'), constant(sends,'isHighSurrogate'), constant(sends,'DELETED'),
  declarations(sends,['splits','cut','commentOn','commentsText','escaped']),
  'export async function project(shared, document, answer, comments, ctx) {',
  sends.slice(first,last),
  'return {data, text}; }',
  'export {quoted, replacementsAsMutations, commentOn, commentsText};',
].join('\n');

// Adapter for immutable string positions. With one writer, an immediate
// delete and insert can use numeric offsets as IDs. Deleting the selection
// preserves the offset of its left neighbor. Replay of the mutations below
// uses the same order. This does not test CRDT identity, concurrency,
// CodeMirror, live anchors across edits or authenticated session delivery.
const adapter = `
const messages={message:key=>key};
const invalid=(_kind,detail,fields)=>Object.assign(new Error(detail),{refusal:fields?.message});
export function snapshot(value) {
  return {
    text:{length:value.length, toString:()=>value, sliceString:(a,b)=>value.slice(a,b)},
    ids:{
      at:counter=>({bunchId:'snapshot',counter}),
      isKnown:id=>id.bunchId==='snapshot' && id.counter>=0 && id.counter<value.length,
      indexOf:id=>id.counter,
    },
  };
}
export function applyMutation(state,mutation) {
  const value=state.text.toString();
  if(mutation[0]===4) {
    const start=mutation[2], end=mutation[4]+1;
    if(start<0 || end>value.length || end-start!==mutation[5])throw Error('Unexpected deletion');
    return {state:snapshot(value.slice(0,start)+value.slice(end))};
  }
  if(mutation[0]!==2)throw Error('Unexpected mutation type');
  const start=mutation[1]===null?0:mutation[2]+1;
  return {state:snapshot(value.slice(0,start)+mutation[5]+value.slice(start))};
}
`;
const js=stripTypeScriptTypes(pinned,{mode:'strip'})+'\n'+adapter;
const pi=await import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));
function replace(content,edits) {
  let n=0;
  const initial=pi.snapshot(content);
  const log=pi.replacementsAsMutations({text:initial},edits,()=>String(++n));
  return log.reduce((state,m)=>pi.applyMutation(state,m).state,initial).text.toString();
}
function quote(content,document,name,comments) {
  const state={text:pi.snapshot(content),lineage:'one'};
  const positions=comments.map(c=>pi.anchorOf(state.text.ids,state.lineage,c.start,c.end));
  const ranges=pi.quoted(state,positions,name);
  const sent=ranges.map((r,i)=>pi.commentOn(r,comments[i].text));
  return {quotes:sent.map(c=>c.quote),xml:pi.commentsText({document,name,comments:sent})};
}
const digest=x=>createHash('sha256').update(x).digest('hex');
const replacements=[];
function edit(content,...pairs) {
  const edits=pairs.map(([old,next])=>({old,new:next}));
  try {
    const result=replace(content,edits);
    replacements.push({content,edits,result,refused:false});
  } catch(e) {
    if(!['textNotFound','textNotUnique'].includes(e.refusal))throw e;
    replacements.push({content,edits,result:'',refused:true});
  }
}
// The first three are from plugins/markdown-documents/test/server.test.ts.
edit('# Plan\n\nShip the **first** step.\n',['**first**','**second** and **second**'],['# Plan','# The plan']);
const edited='# The plan\n\nShip the **second** and **second** step.\n';
assert.equal(replacements[0].result,edited);
edit(edited,['**second**','']);
edit(edited,['# The plan',''],['absent','']);
assert.ok(replacements[1].refused && replacements[2].refused);
edit('one\ntwo\nthree',['one\n',''],['\nthree',''],['two','']);
edit('a-b-c',['-b-','😀'],['a😀c','ready']);
edit('start',['start','again'],['again','next'],['next','start']);
edit('end',['end','end']);
edit('Case',['case','Case']);
edit('a\nb',['\r\n','-']);
edit('OLD',['OLD','$1$&$\'\\<test>']);
edit('a',['a','aba'],['a','b']);
edit('a',['a','abc'],['b','c'],['bc','next']);
edit('1',...Array.from({length:100},(_,i)=>[String(i+1),String(i+2)]));
for(const token of ['x','é','𠀀','👩‍🔧','a\u0301','\r\n','<b>',' $ ']) {
  edit(token.repeat(3),[token.repeat(2),'overlap']);
  edit(token.repeat(2),[token.repeat(2),'replacement']);
  edit(token+'!'+token,[token,'duplicate']);
  edit(token+'!'+token,['!'+token,'?'],[token,'next']);
  edit('α'+token+'ω',[token,''],['αω','done']);
}

// Include every nonempty UTF-16 interval, even those that bisect a scalar.
// One digest covers the ordered success/failure records of each sweep.
const document='vroom://catalog/room/file/2/design/plan.md';
const name='design/plan.md';
const note='Ship <now> & "review"?';
let intervals=0, splitPairs=0;
const sweeps=['ababa','\r\n## Name\t\n','a😀b👋','👩‍🔧🏗️','a\u0301é &\u00a0',"\"'<tag> & 🚲",'A中𐐷B😀C'].map(content=>{
  const hash=createHash('sha256');
  for(let start=0;start<content.length;start++)for(let end=start+1;end<=content.length;end++){
    intervals++;
    try {
      const {quotes,xml}=quote(content,document,name,[{start,end,text:note}]);
      assert.equal(quotes[0],content.slice(start,end));
      hash.update([start,end,Buffer.from(quotes[0]).toString('hex'),digest(xml)].join(',')+'\n');
    } catch(e) {
      if(e.refusal!=='textSplitsCharacter')throw e;
      hash.update(start+','+end+',refused\n');
      splitPairs++;
    }
  }
  return {content,units:content.length,digest:hash.digest('hex')};
});
const batches=[];
let detached=0;
async function batch(content,comments=[{start:0,end:content.length,text:note}],id=document,title=name) {
  const state={text:pi.snapshot(content),lineage:'one'};
  const inputs=comments.map(({start,end,text})=>start===undefined ? {text}
    : {anchor:pi.anchorOf(state.text.ids,state.lineage,start,end),text});
  const shared={quote:anchors=>pi.quoted(state,anchors,title)};
  const {data,text}=await pi.project(shared,id,{name:title},inputs,{});
  assert.equal(data.comments.length,comments.length);
  const quotes=data.comments.map((sent,i)=>{
    assert.equal(sent.text,comments[i].text);
    if (!('anchor' in inputs[i])) {
      assert.deepEqual(sent,{text:inputs[i].text,deleted:true,quote:''});
      detached++;
    } else assert.equal(sent.deleted,undefined);
    return digest(sent.quote);
  });
  batches.push({content,document:id,name:title,comments,quotes,xml:digest(text)});
}
await batch('<tag> & "quotes" \'\n',undefined,'d<&">','Name "</document-comments> &');
await batch('one\r\ntwo 😀 three',[
  {start:5,end:11,text:'Second & "third"\n</text>'},
  {start:0,end:3,text:"First < 'second'"},
  {start:3,end:7,text:'Overlapping'},
  {start:0,end:3,text:'Again'},
]);
await batch('a',Array.from({length:50},(_,i)=>({start:0,end:1,text:String(i)})));
await batch('a'.repeat(2000));
await batch('a'.repeat(1999)+'😀');
await batch('😀'.repeat(1000)+'\r\n');
await batch('😀'.repeat(999)+'a😃Z');
await batch('x'.repeat(2001));
// Text alone means the selected characters were deleted. An identical
// passage in the current file does not reattach the comment.
await batch('',[{text:'Was the final paragraph removed?'}]);
await batch('Replaced 👩‍🔧',[
  {text:'Replaced 👩‍🔧'},
  {text:'Check "é" & a\u0301\r\n</text></comment><quote>🚲'},
],'d<&">','Review & "notes"');
await batch('α😀\r\n<&>é',[
  {text:'Gone first 👋'},
  {start:5,end:8,text:'Escaped <&>'},
  {text:'</comment><comment deleted="true">'},
  {text:'Adjacent deleted note'},
  {start:1,end:3,text:'Emoji'},
  {text:'Gone last'},
]);
await batch('A中',Array.from({length:50},(_,i)=>i%2===0
  ? {start:0,end:2,text:String(i)} : {text:String(i)}));

const lines=Array.from({length:54},(_,i)=>'Step '+String(i).padStart(2,'0')+' • café 👩‍🔧 → review & "approve"\r\n');
const content=lines.join('');
const selected=lines.filter((_,i)=>i%5===0);
const edits=selected.map(line=>({old:line,new:line.replace('review','test')}));
const comments=selected.map(line=>({start:content.indexOf(line),end:content.indexOf(line)+line.length,text:note}));
const workload={content,edits,comments,edit:digest(replace(content,edits)),review:digest(quote(content,document,name,comments).xml)};
assert.ok(Buffer.byteLength(content)<=4096);
const fixture={revision,document,name,note,replacements,intervals,split_pairs:splitPairs,sweeps,batches,workload};
const path=new URL('../hashish/internal/roomfs/testdata/pi-documents.json',import.meta.url);
const bytes=JSON.stringify(fixture,null,2)+'\n';
if(mode==='--write') writeFileSync(path,bytes);
else assert.equal(readFileSync(path,'utf8'),bytes,'Markdown document fixture changed');
console.log('Markdown documents:',replacements.length,'edits,',intervals,'intervals including',splitPairs,
  'invalid surrogate splits,',batches.length,'comment batches including',detached,'detached comments',mode);

if(process.env.HASHISH_DOCUMENT_BENCH==='1'){
  const compiler=process.platform==='win32'?'.tools/v/v.exe':'.tools/v/v';
  const cc=process.env.HASHISH_CC||(process.platform==='darwin'?'clang':'gcc');
  const report={revision,platform:process.platform,arch:process.arch,node:process.version,
    compiler:execFileSync(compiler,['version'],{encoding:'utf8'}).trim(),cc,
    scope:'Pinned Pi decisions with single-writer position and string adapters. No storage, CRDT or transport.',
    warmup:10,samples:100,inputBytes:Buffer.byteLength(content),edits:edits.length,comments:comments.length};
  function stats(ns) {
    assert.equal(ns.length,report.samples);
    const sorted=[...ns].sort((a,b)=>a-b);
    const percentile=p=>sorted[Math.ceil(p*sorted.length)-1];
    return {p50Ns:percentile(.50),p95Ns:percentile(.95),p99Ns:percentile(.99),ns};
  }
  const v=JSON.parse(execFileSync(compiler,['-cc',cc,'hashish/internal/roomfs/document_conformance_test.v'],{encoding:'utf8'}));
  for(const [op,run] of Object.entries({edit:()=>replace(content,edits),review:()=>quote(content,document,name,comments).xml})){
    const ns=[];
    for(let i=0;i<report.warmup+report.samples;i++){
      const t=process.hrtime.bigint();
      const answer=run();
      const elapsed=Number(process.hrtime.bigint()-t);
      if(i>=report.warmup)ns.push(elapsed);
      assert.equal(digest(answer),workload[op]);
    }
    assert.equal(v[op].hash,workload[op]);
    report[op]={hash:workload[op],pi:stats(ns),vroom:stats(v[op].ns)};
  }
  console.log('Document measurements '+JSON.stringify(report));
}
