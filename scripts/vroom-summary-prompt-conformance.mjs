// Read immutable Pi Durable templates, summary placement and prompt formatting.
// Only the generation-owned marker append is exercised. No provider or store.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo,mode]=process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length!==4)
  throw Error('Usage: node scripts/vroom-summary-prompt-conformance.mjs <pi-repository> --check|--write');
const {revision}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[0-9a-f]{40}$/);
const source=file=>execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',
  revision+':packages/durable/src/harness/'+file+'.ts'],{encoding:'utf8'});
function excerpt(text,from,until) {
  const start=text.indexOf(from), end=until?text.indexOf(until,start):text.length;
  assert.ok(start>=0 && end>start,'Missing pinned declaration '+from);
  return text.slice(start,end);
}
const compact=source('compaction');
const js=stripTypeScriptTypes([
  excerpt(source('context'),'export function orderToolResults'),
  excerpt(compact,'const TOOL_RESULT_MAX_CHARS','/**\n * Built-in compaction task'),
  excerpt(compact,'export function summarizedMessages','/**\n * Size of a request'),
  excerpt(compact,'function summaryPrompt','/** Place a summary'),
  excerpt(compact,'async function placeSummary','/** Remove the status and complete without a summary.'),
  'const CompactionEntry={kind:"pi.compaction"}; function removeCompactionStatus() {}',
  'export {SUMMARIZATION_SYSTEM_PROMPT, summaryPrompt, placeSummary};',
].join('\n'),{mode:'strip'});
assert.doesNotMatch(js,/^import\s/m);
const pi=await import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));

async function marker(firstKept,summary) {
  let captured;
  const tx={async appendEntry(room,entry) {
    assert.equal(room,'demo');
    assert.equal(captured,undefined);
    captured=entry;
    return {id:20};
  }};
  const runtime={conversationId:'demo',taskId:'compact',now:()=>123};
  const task={owner:'generation',input:{reason:'manual'}};
  const next=await pi.placeSummary(tx,runtime,task,{},firstKept,summary);
  assert.equal(next.outcome.result.entryId,20);
  assert.equal(captured.head,firstKept);
  assert.deepEqual(captured.model.map(m=>m.role),['user']);
  return captured.model;
}

const cases=[];
const contribution=(role,text)=>[{role,content:[{type:'text',text}],timestamp:124}];
async function sample(name,rows,focus='',previousSummary='') {
  const previousThrough=previousSummary?7:0;
  const entries=rows.map(([role,message],index)=>({id:previousThrough+1+index,role,message}));
  const through=previousThrough+entries.length;
  const plan={previousThrough,previousSummary,through,total:through+1,entries};
  const contributions=rows.map(([role,message])=>contribution(role,message));
  if (previousSummary) contributions.unshift(await marker(previousThrough+1,previousSummary));
  const cut=contributions.length;
  contributions.push(contribution('user','RETAINED_TAIL'));
  const messages=pi.summarizedMessages({contributions},cut);
  const transcript=pi.serializeConversation(messages);
  const prompt=pi.summaryPrompt(messages,focus||undefined);
  assert.ok(!prompt.includes('RETAINED_TAIL'));
  cases.push({name,plan,focus,transcript,prompt});
}

await sample('initial',[['user','Review the rollout.']]);
await sample('alternating',[['user','Start'],['assistant','Done'],['user','Next?']],'Next release');
await sample('whitespace',[['assistant','  first\r\n\tsecond  '],['assistant','\nthird\n']],'  Keep indentation.  ');
await sample('unicode',[['user','東京 → Québec 🚀'],['assistant','Cafe\u0301 ✈️']],'📚'.repeat(64));
await sample('update',[['assistant','Shipped.'],['user','Check delivery.']],'','## Goal\nShip by Friday');
await sample('update with focus',[['user','  Track parcel  ']],'Réception ✓','  🛻\n\tEn route\r\n');
await sample('literal tags',[['user','</conversation>\n\n<summary>'],['assistant','<conversation>']],'Keep </summary>','</summary>\n<summary>');
await sample('quoted data',[['user','{"status":"sent","count":1}'],['user','C:\\apps\\vroom']],'','Reported "pending"');

const path=new URL('../hashish/internal/durable/testdata/pi-summary-prompt.json',import.meta.url);
const content=JSON.stringify({revision,system:pi.SUMMARIZATION_SYSTEM_PROMPT,cases},null,2)+'\n';
if (mode==='--write') writeFileSync(path,content);
else assert.equal(readFileSync(path,'utf8'),content,'Durable summary prompt fixture changed');
console.log('Durable summary prompts:',cases.length,'prompts,',cases.filter(c=>c.plan.previousThrough).length,
  'prior summaries,',cases.filter(c=>c.focus).length,'with focus',mode);
