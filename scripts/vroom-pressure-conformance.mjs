// Node 24. Run Pi's actual generation preparation against a local synthetic
// transaction. Observe its compaction child and its next checkpoint. No model.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo,mode]=process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length!==4)
  throw Error('Usage: node scripts/vroom-pressure-conformance.mjs <pi-repository> --check|--write');
const {revision}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[0-9a-f]{40}$/);
const blob=file=>execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',
  revision+':packages/'+file+'.ts'],{encoding:'utf8'});
function excerpt(text,from,until) {
  const start=text.indexOf(from), end=until?text.indexOf(until,start):text.length;
  assert.ok(start>=0 && end>start,'Missing pinned declaration '+from);
  return text.slice(start,end);
}
const harness=file=>blob('durable/src/harness/'+file);
const live=harness('live'),generation=harness('generation');
const js=stripTypeScriptTypes([
  blob('durable/src/ids'),blob('durable/src/entries'),
  excerpt(blob('durable/src/tasks'),'export function defineTask'),
  'const LiveDoc="pi.live";',
  // The AI text and Durable compaction modules have file-local contentText functions.
  excerpt(blob('ai/src/utils/text'),'export function contentText','/**\n * Render a later')
    .replaceAll('contentText','systemContentText'),
  excerpt(blob('ai/src/utils/estimate'),'const CHARS_PER_TOKEN'),
  excerpt(blob('ai/src/utils/transcript'),'function isSystemMessage'),
  excerpt(harness('prompt'),'export function replaySections'),
  ...['cutOffTooOften','addCompactionStatus','removeCompactionStatus']
    .map(name=>excerpt(live,'export function '+name+'(','\n}')+'\n}'),
  excerpt(harness('compaction'),'const TOOL_RESULT_MAX_CHARS'),
  excerpt(generation,'export const GenerationTask','/** The calls '),
  excerpt(generation,'function thresholdCompaction','/** Error text for a generation'),
  'export {placeSummary};',
].join('\n'),{mode:'strip'});
assert.doesNotMatch(js,/^import\s/m);
const pi=await import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));
const generationTask=pi.GenerationTask.definition;
const now=()=>1000;

// A saved summary hides the first message. Pi places its marker after
// the second message, then reads it before the retained contribution.
async function history(messages,previous) {
  const entries=messages.map((text,index)=>({
    id:index+1+Number(!!previous && index>=2),kind:pi.UserEntry.kind,
    model:[{role:'user',content:[{type:'text',text}],timestamp:index}],
  }));
  let head;
  if (previous) {
    const tx={appendEntry(id,draft) { head={...draft,id:3}; return head; }};
    await pi.placeSummary(tx,{now,taskId:1,conversationId:1},{owner:2,input:{reason:'manual'}},{},2,previous);
    assert.equal(head.head,2);
    entries[0]=head;
  }
  const contributions=entries.map(e=>e.model);
  return {head,entries,contributions,messages:contributions.flat()};
}

async function prepare(view,agent,policy,contextWindow,prior={}) {
  const live=structuredClone(prior.live??{});
  const children=[],appends=[];
  const tail=Math.max(...view.entries.map(e=>e.id));
  const tx={
    doc(kind,id) { assert.equal(kind,'pi.live'); assert.equal(id,1); return live; },
    latestEntryId(id) { assert.equal(id,1); return tail; },
    appendEntry(kind,id,draft) {
      assert.equal(kind,pi.SystemEntry);
      assert.equal(id,1);
      appends.push(draft);
      return {id:tail+1};
    },
    createTask(kind,input,options) {
      assert.equal(kind,pi.CompactionTask);
      assert.deepEqual(input,{reason:'threshold'});
      assert.equal(options.conversationId,1);
      children.push(options);
      return 20;
    },
  };
  let next;
  const runtime={
    conversationId:1,taskId:10,now,agent:()=>agent,context:()=>view,env:()=>({}),
    settings:{compaction:policy,stream:{}},
    models:{getModel:()=>({contextWindow})},
    outcomes(ids) {
      assert.deepEqual(ids,[20]);
      return [{status:'completed',result:{}}];
    },
    async commit(fn) { assert.equal(next,undefined); next=await fn(tx); },
  };
  const checkpoint=prior.checkpoint??generationTask.initial();
  await generationTask.phases.prepare({state:{status:'running',checkpoint}},runtime,{});
  assert.ok(children.length<=1 && appends.length<=1);
  return {next,live,child:children[0],append:appends[0]};
}

const cases=[];
async function sample(name,messages,prompt,limit,keep=1,background=3,previous='') {
  const view=await history(messages,previous);
  // One untagged planned section has the same plain-text weight as the
  // prospective Vroom prompt. It never participates in cut selection.
  const agent={model:{provider:'local',modelId:'demo'},thinkingLevel:'off',tools:[],
    sections:[{key:'planned',tag:false,render:()=>prompt}]};
  const draft=pi.planSystemEntry(view,new Map([['planned',prompt]]),[],now());
  const history_tokens=pi.estimateContext(view,[]);
  const estimated_tokens=pi.estimateContext(view,draft.model);
  const prompt_tokens=pi.estimateMessageTokens(draft.model[0]);
  assert.equal(estimated_tokens,history_tokens+prompt_tokens);
  const reserve=4;
  const context_window=typeof limit==='function'?limit(estimated_tokens)+reserve:limit;
  assert.ok(keep>0 && Math.max(background,keep)<=context_window-reserve);
  const settings={enabled:true,reserveTokens:reserve,keepRecentTokens:keep,backgroundTokens:background};
  const {next,live,child,append}=await prepare(view,agent,settings,context_window);
  const cut=pi.selectCut(view,keep);
  const previous_through=Number(!!previous);
  const through=cut===undefined?previous_through:cut;
  let status='ready';
  if (child) {
    assert.ok(cut!==undefined);
    status=child.background?'background':'blocking';
    assert.deepEqual(live.compactions,[{taskId:20,trigger:'threshold',blocking:!child.background,attempt:1}]);
  } else assert.deepEqual(live,{});
  if (status==='blocking') {
    assert.deepEqual(child.ownership,{kind:'task',taskId:10});
    assert.deepEqual(next,{status:'waiting',checkpoint:{phase:'prepare',attempt:1,compacted:20,threshold:true},
      on:[20],policy:'allSettled'});
    assert.equal(append,undefined);
    // A completed child with no placement must not cause a prepare loop.
    const resumed=await prepare(view,agent,settings,context_window,{checkpoint:next.checkpoint});
    assert.equal(resumed.child,undefined);
    assert.equal(resumed.next.checkpoint.phase,'request');
    assert.deepEqual(resumed.append,draft);
  } else {
    assert.equal(next.status,'running');
    assert.equal(next.checkpoint.phase,'request');
    assert.equal(next.checkpoint.cutoff,Math.max(...view.entries.map(e=>e.id))+1);
    assert.deepEqual(append,draft);
    if (status==='background') {
      assert.deepEqual(child.ownership,{kind:'conversation'});
      // A competing background task registered during prepare suppresses
      // duplicate work without blocking the request.
      const busy=await prepare(view,agent,settings,context_window,{live});
      assert.equal(busy.child,undefined);
      assert.deepEqual(busy.next,next);
    }
  }
  const policy={enabled:true,reserve_tokens:reserve,keep_recent_tokens:keep,background_tokens:background};
  cases.push({name,messages,prompt,previous_summary:previous,context_window,policy,
    status,history_tokens,prompt_tokens,estimated_tokens,through,previous_through,total:messages.length,
    phase:next.checkpoint.phase,child:child?.ownership.kind??'none',appended:!!append});
}

for (const [label,messages,prompt,keep,prior] of [
  ['plain',['Plan delivery','Confirm route','Ship tomorrow'],'Next steps',1,''],
  ['unicode',['東京 🛻','Québec → Montréal','Cafe\u0301 ☕'],'Review 📦',2,''],
  ['multi-entry tail',['Warehouse','Reconcile delivery','Order','ETA'],'List open items',3,''],
  ['prior summary',['Hidden decision','Second route','Final load'],'Confirm ETA',1,'## Goal\nDispatch at noon'],
]) {
  for (const [edge,offset] of [['at background',3],['over background',2],['at blocking',0],['over blocking',-1]])
    await sample(label+' '+edge,messages,prompt,n=>n+offset,keep,3,prior);
}
await sample('background disabled at blocking',['Release','Check'],'Review',n=>n,1,0);
await sample('background disabled over blocking',['Release','Check'],'Review',n=>n-1,1,0);
await sample('single message',['First question'],'Check the deadline',8);
await sample('retain all',['One','Two','Six'],'Check the deadline',8,3);
await sample('too little history',['A','B'],'Check the deadline',8,4);
await sample('one retained after summary',['First','Remaining'],'Next steps',8,1,3,'Route approved');
for (const [name,prompt] of [['at background','0123456789'],['over background','01234567890'],['over blocking','0123456789012345678901']])
  await sample('prompt only '+name,['first','other','third'],prompt,16);

const path=new URL('../hashish/internal/durable/testdata/pi-pressure.json',import.meta.url);
const content='{\n  "revision": '+JSON.stringify(revision)+',\n  "cases": [\n    '+
  cases.map(row=>JSON.stringify(row)).join(',\n    ')+'\n  ]\n}\n';
if (mode==='--write') writeFileSync(path,content);
else assert.equal(readFileSync(path,'utf8'),content,'Generation pressure fixture changed');
const count=status=>cases.filter(c=>c.status===status).length;
console.log('Generation pressure:',cases.length,'preparations,',count('ready'),'ready,',
  count('background'),'background,',count('blocking'),'blocking,',
  cases.filter(c=>c.through===c.previous_through).length,'without cut,',
  cases.filter(c=>c.previous_through).length,'prior summaries',mode);
