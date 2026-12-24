// Node 24. Use the pinned Markdown plugin's handlers without JSX or a browser.
// Synthetic IDs, a page slot, stable anchors and a controlled action replace
// the host. Vroom's revision consent and receipt evidence are tested separately.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo,mode] = process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length !== 4)
  throw Error('Usage: node scripts/vroom-review-drafts-conformance.mjs <pi-repository> --check|--write');
const {revision,projects} = JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[0-9a-f]{40}$/);
const git = (...args) => execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'},
});
const root = revision+':apps/roam';
assert.equal(git('rev-parse','--verify',root).trim(),projects['apps/roam'].tree);
const source = file => git('cat-file','blob',root+'/plugins/markdown-documents/'+file);
const comments = source('comments.tsx'), view = source('document-view.tsx'), placed = source('placed-comments.ts');
function excerpt(file,start,end='\n}') {
  const at=file.indexOf(start), last=file.indexOf(end,at);
  assert.ok(at>=0 && last>at,'Missing pinned source for '+start);
  return file.slice(at,last+end.length);
}

// Reuse the original add, remove and send closures. A refusal here is an
// explicit failed action. A missing reply leaves the action unresolved.
const code = [
  'let id=0; const uuidv7=()=>String(++id), isChordError=()=>false;',
  excerpt(source('contract.ts'),'export const COMMENTS_MAX =',';'),
  excerpt(source('comment-drafts.ts'),'export function draftsOf('),
  excerpt(comments,'function without('),
  excerpt(placed,'export function textOnce('),
  excerpt(placed,'export function committedAnchorOf('),
  excerpt(comments,'function committedOf('),
  excerpt(comments,'function sameAnchors('),
  excerpt(comments,'function isTextMoved('),
  excerpt(comments,'async function sentComments('),
  'export function handlers(drafts,current,onChange,read) {',
  'const content={}, setWriting=()=>{}, setRefusedAdd=()=>{};',
  'const session={text:"Ship",flush:async()=>{},committedRangeOf:anchor=>({kind:"range",anchor})};',
  'const action={pending:false,run:async call=>{',
  '  try { await call({}); return {kind:"done"} }',
  '  catch (failure) { if(failure!=="refused") throw failure; return {kind:"failed"} }',
  '}};',
  excerpt(view,'const takes =',';'),
  excerpt(view,'const add = ({ anchor, range }','\n\t};'),
  'if (drafts===null) return {add};',
  excerpt(comments,'const frozen =',';'),
  excerpt(comments,'const remove =',';'),
  excerpt(comments,'const send = async () => {','\n\t};'),
  'return {add,remove,send,frozen};',
  '}',
].join('\n');
const js = stripTypeScriptTypes(code,{mode:'strip'});
assert.doesNotMatch(js,/\bimport\s*[(.'"]|^\s*import\s/m);
const pi = await import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));
assert.equal(pi.COMMENTS_MAX,50);

const cases=[];
const note = () => ({anchor:{lineage:'snapshot'},selected:'Ship',text:'Which team?'});
let slot=null;
const current=()=>slot;
const change=fn=>{slot=fn(slot)};
const controls=read=>pi.handlers(slot,current,change,read);
function record(name,prior,{changed=0,sending=0,confirmed=0,refused=0}={}) {
  const count=(sending ? prior : slot)?.comments.length ?? 0;
  const expected=slot===null ? 0 : controls().frozen ? 3 : slot.requestId!==prior?.requestId ? 1 : 2;
  cases.push({name,count,changed,sending,confirmed,refused,expected});
}
function append(name) {
  const prior=slot, {anchor,selected,text}=note();
  controls().add({anchor,range:{selected}},text);
  const changed=Number(prior!==slot);
  record(name,prior,{changed,sending:Number(!!prior?.sending)});
}
async function dispatch() {
  const prior=slot;
  const sent=Promise.withResolvers(), answer=Promise.withResolvers();
  const done=controls({send:payload=>{sent.resolve(payload);return answer.promise}}).send();
  const payload=await Promise.race([sent.promise,done.then(()=>assert.fail('Missing send'))]);
  assert.equal(payload.requestId,prior.requestId);
  assert.deepEqual(payload.comments,prior.comments.map(({anchor,text})=>({anchor,text})));
  assert.equal(slot.sending,true);
  return {prior,payload,done,answer};
}
slot=pi.draftsOf([]);
record('empty',null);
for (const n of [1,2,pi.COMMENTS_MAX]) {
  slot=pi.draftsOf(Array.from({length:n-1},note));
  append('add to '+n);
  assert.equal(slot.comments.length,n);
  if (n===pi.COMMENTS_MAX) {
    append('full batch refuses one more');
    assert.equal(slot.comments.length,n);
  }
  let prior=slot;
  slot=structuredClone(slot);
  record('reopen '+n,prior);
  const first=await dispatch();
  record('send '+n,first.prior,{sending:1});
  prior=slot;
  slot=structuredClone(slot);
  record('reopen sending '+n,prior,{sending:1});
  append('locked add '+n);
  assert.deepEqual(slot,prior);
  const retry=await dispatch();
  assert.deepEqual(retry.payload,first.payload);
  retry.answer.reject('refused');
  await retry.done;
  record('refuse '+n,retry.prior,{sending:1,refused:1});
  const last=await dispatch();
  assert.deepEqual(last.payload,first.payload);
  last.answer.resolve(null);
  await last.done;
  record('confirm '+n,last.prior,{sending:1,confirmed:1});
  assert.equal(slot,null);

  // A late reply must not clear a newer request in the slot.
  slot=pi.draftsOf(Array.from({length:n},note));
  prior=slot;
  first.answer.resolve(null);
  await first.done;
  assert.equal(slot,prior);
  record('superseded reply '+n,prior);
  // Equal-looking comments are separate objects. Remove precisely one.
  controls().remove(prior.comments[0]);
  record('remove from '+n,prior,{changed:1});
  assert.equal(slot?.comments.length ?? 0,n-1);
}
const target=new URL('../hashish/internal/roomfs/testdata/pi-review-drafts.json',import.meta.url);
const bytes='{\n  "revision": "'+revision+'",\n  "cases": [\n'+
  cases.map(row=>'    '+JSON.stringify(row)).join(',\n')+'\n  ]\n}\n';
if (mode==='--write') writeFileSync(target,bytes);
else assert.equal(readFileSync(target,'utf8'),bytes,'Markdown review draft transitions changed');
console.log('Roam Markdown drafts',cases.length,'batch transitions',mode);
