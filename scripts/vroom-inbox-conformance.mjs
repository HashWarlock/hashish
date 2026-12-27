// Node 24. Run Pi's actual queue logic against an ordered synthetic transaction.
// All logic comes from the pinned Git objects. No package installation is needed.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { queuedResets } from './vroom-queued-reset-reference.mjs';
import { captureIdleResets } from './vroom-idle-reset-reference.mjs';

const [repo, mode] = process.argv.slice(2);
if (!repo || !['--check', '--write'].includes(mode) || process.argv.length !== 4)
  throw Error('Usage: node scripts/vroom-inbox-conformance.mjs <pi-repository> --check|--write');
const {revision, projects} = JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[0-9a-f]{40}$/);
const git = (...args) => execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'},
});
assert.equal(git('cat-file','-t',revision).trim(),'commit');
function load(project, path, bindings, names, start) {
  const root = revision + ':' + project;
  assert.equal(git('rev-parse','--verify',root).trim(),projects[project].tree);
  const source = git('cat-file','blob',root+'/src/'+path+'.ts');
  if (start) assert(source.includes(start));
  const body = stripTypeScriptTypes(start ? source.slice(source.indexOf(start)) : source,{mode:'strip'})
    .replace(/^import \{[^}]+\} from "[^"]+";/gm,'').replace(/^export /gm,'');
  assert.doesNotMatch(body,/\bimport\s*[(.'"]|^\s*(?:import|export)\s/m);
  return new Function(...Object.keys(bindings),'"use strict";\n'+body+'\nreturn {' + names + '};')(...Object.values(bindings));
}
const durable = 'packages/durable';
const json = load('packages/chord','json',{},'copyJson');
const ids = load(durable,'ids',{},'checkIdentity,idFromNumber');
const docs = load(durable,'documents',{...ids,...json},'defineDoc');
const entries = load(durable,'entries',{},'UserEntry');
const api = load(durable,'harness/inbox',{...json,...docs,...entries},[
  'InboxDoc','appendInput','prepareBoundary','applyBoundary','isStale','isDisplayOnly','pickInputEntry','hasQueuedReset',
  'withdrawnInput','withdrawAbortedInputs','withdrawQueuedInputs','removeInboxItem',
]);
const def = api.InboxDoc.definition;
assert.deepEqual([def.kind,def.version,def.scope,def.history,def.fork],['pi.inbox',1,'conversation','latest','initial']);
assert.deepEqual(def.initial(),{items:[]});
const follow = (id,extra={}) => ({id,mode:'followUp',content:'follow '+id,...extra});
const steer = (id,extra={}) => ({id,mode:'steer',content:'steer '+id,...extra});
const write = (id,draft={}) => ({id,mode:'write',entry:{kind:'note',...draft}});
const reset = id => write(id,{kind:'pi.reset',head:'self'});
const one = 'one-at-a-time';
const boundary = (at='final',steeringMode=one,followUpMode=one) => ({at,steeringMode,followUpMode});
const cases = [];
function appendRecord(conversation,records,entryIds,allocate) {
  return async (...args) => {
    let [id,draft] = args;
    if (args.length === 3) {
      assert.equal(args[0],entries.UserEntry);
      id = args[1]; draft = {kind:args[0].kind,...args[2]};
    }
    assert.equal(id,conversation);
    const record = {...json.copyJson(draft),id:allocate(),conversationId:id};
    entryIds.push(record.id);
    if (draft.head === 'self') record.head = record.id;
    records.push(record); return record;
  };
}
let changes = 0, placements = 0, settlements = 0, withdrawals = 0;
async function replay(name,items,steps,initialHead=0) {
  const conversation = 11 + cases.length;
  const state = {items:structuredClone(items)};
  const trace = {name,conversation,head:initialHead,items,steps:[]};
  let head = initialHead || undefined;
  // Use noncontiguous IDs so the plan cannot infer entry IDs from queue positions.
  let next = 301;
  for (const [turn,step] of steps.entries()) {
    const actions = [], records = [], entryIds = [], reads = [];
    const now = 1780000000000 + turn;
    const tx = {
      async latestHeadMarker(id) {
        assert.equal(id,conversation); assert(!actions.length); reads.push('head');
        return head ? {head} : undefined;
      },
      async doc(doc,id) {
        assert.equal(doc,api.InboxDoc); assert.equal(id,conversation);
        assert(!actions.length); reads.push('queue'); return state;
      },
      appendEntry:appendRecord(conversation,records,entryIds,()=>{const id=next; next+=3; return id;}),
      placeSubmission(id,entry) { actions.push({id,entry}); placements++; },
      settleSubmission(id,fields) { actions.push({id,...fields}); settlements++; },
    };
    const result = {actions,entries:records,users:[],first:0,reset:false,withdrawn:[]};
    if (step.at) {
      const prepared = await api.prepareBoundary(tx,conversation,step);
      assert.deepEqual(reads,['head','queue']);
      const queuedReset = api.hasQueuedReset(state.items);
      const {users,first,reset} = await api.applyBoundary(tx,prepared,step.at,now);
      assert.equal(reset,queuedReset);
      head = prepared.head;
      Object.assign(result,{users,first:first??0,reset});
    } else if (step.remove) {
      await api.removeInboxItem(tx,conversation,step.remove);
    } else {
      const removed = step.abort ? await api.withdrawAbortedInputs(tx,conversation)
        : await api.withdrawQueuedInputs(tx,conversation,step.reason);
      result.withdrawn = removed.map(item=>api.withdrawnInput(item,conversation));
      withdrawals += removed.length;
    }
    Object.assign(result,{
      head:head??0,items:state.items,queuedReset:api.hasQueuedReset(state.items),checkpoint:def.checkpointWhen(state),
    });
    trace.steps.push(structuredClone({step,now,entryIds,result}));
    changes++;
  }
  cases.push(trace);
}
const image = {type:'image',data:'YWI=',mimeType:'image/png'};
const block = {type:'text',text:'Review résumé 🧾'};
const custom = {kind:'review',data:{steps:['read',{approved:false}]}};
const kept = {onAbort:'keep'};
for (const at of ['postTools','final']) for (const steering of [one,'all'])
for (const followMode of [one,'all']) for (const restart of [false,true])
for (const first of ['follow','steer']) {
  const a = first==='follow'?follow:steer, b = first==='follow'?steer:follow;
  const items = [a(1),b(3,{entry:custom}),write(5,{head:7}),a(8,kept),
    restart?reset(9):write(9,{model:[]}),write(12,{head:6}),b(14),write(15,{kind:'status'})];
  await replay([at,steering,followMode,restart,first].join('/'),items,
    [boundary(at,steering,followMode),boundary('final','all','all')],4);
}
await replay('empty',[],[boundary('postTools'),boundary(),{abort:true},{reason:'failure'},{remove:90}]);
await replay('only stale',[write(2,{head:3}),write(4,{head:5})],[boundary()],6);
await replay('equal heads stay active',[write(1,{head:5}),write(2,{head:5}),write(3,{head:4})],[boundary()],5);
await replay('multiple resets',[steer(1),reset(2),write(4,{head:19}),reset(6),write(7,{head:301}),follow(9)],[boundary('postTools')],4);
await replay('handoff before queued input',[follow(3),write(7,{kind:'pi.reset',head:'self',model:[{role:'user',content:'handoff',timestamp:9}]})],[boundary('postTools')]);
await replay('custom and rich input',[steer(1,{entry:{kind:'product',data:null},content:[block,image]}),follow(5,{entry:{kind:'check'},content:[block]}),write(6,{edits:[{target:1,action:'omit'}]})],[boundary()]);
await replay('successive postTools',[follow(1),steer(3),steer(4),follow(7),steer(8)],[boundary('postTools'),boundary('postTools'),boundary(),boundary()]);
const pending = [follow(1),write(2),steer(3,kept),reset(5),steer(8,{entry:custom,content:[block]}),follow(9,kept),follow(12)];
await replay('abort then place',pending,[{abort:true},{abort:true},boundary('postTools')]);
await replay('failure then place',pending,[{reason:'model unavailable'},boundary('postTools')]);
await replay('abort then fail',pending,[{abort:true},{reason:'interrupted'},boundary()]);
await replay('remove by ID',pending,[{remove:100},{remove:5},{remove:1},{remove:1},boundary('postTools'),{abort:true},boundary()]);
await replay('write only',[write(1),reset(7),write(9,{head:8})],[{abort:true},{reason:'failed'},boundary('postTools')]);
const probes = [];
for (const head of [0,3,4,7]) for (const draft of [
  {kind:'note'},{kind:'note',data:{head:'self'}},{kind:'note',model:[]},{kind:'note',edits:[]},
  {kind:'pi.reset',head:'self'},{kind:'note',head:3},{kind:'note',head:4},{kind:'note',head:7},
]) probes.push({head,draft,display:api.isDisplayOnly(draft),stale:api.isStale({head:head||undefined},draft)});
const picks = [{kind:'custom',extra:'ignored'},{...custom,model:[],head:'self',edits:[]},
  {kind:'check',data:null},{kind:'note',data:[1,'summary',true]}].map(input=>({input,output:api.pickInputEntry(input)}));
// Execute the complete pinned admission function. LiveDoc is an opaque
// token here. Capture the startRun arguments without scheduling any work.
const errors = load(durable,'errors',{},'ConversationBusy,ConversationIdle');
const LiveDoc = Symbol('LiveDoc');
const startRun = async (tx,id,live,run) => tx.start(id,live,run);
const {admitSubmission} = load(durable,'harness/submissions',{...json,...api,...errors,LiveDoc,startRun},
  'admitSubmission','function checkInputEntry(');
const admissions = [];
async function admit(draft,items=[],options={}) {
  const {busy=false,failedFirst=0,prior,steeringMode=one,followUpMode=one} = options;
  const conversation = 121, next = 51, now = 1780000000000, head = 5;
  const existing = prior && {id:27,conversationId:conversation,requestId:draft.requestId,...prior};
  const live = busy ? {run:{taskId:1}} : failedFirst ? {runFailure:{first:failedFirst}} : {};
  const state = {items:structuredClone(items)};
  const actions = [], records = [], entryIds = [];
  const result = {created:{},run:{},items:state.items,entries:records,actions};
  const tableRead = () => { assert.equal(result.created.id,undefined); assert(!records.length && !actions.length); };
  const tx = {
    async submissionByRequest(id,key) {
      assert.equal(id,conversation); assert.equal(key,draft.requestId);
      tableRead(); return existing;
    },
    async doc(token,id) {
      assert.equal(id,conversation); assert([LiveDoc,api.InboxDoc].includes(token));
      return token===LiveDoc ? live : state;
    },
    async latestHeadMarker(id) { assert.equal(id,conversation); tableRead(); return {head}; },
    async createSubmission(record) {
      assert(!result.created.id);
      result.created = {...json.copyJson(record,{omitUndefinedProperties:true}),id:next};
      return result.created;
    },
    appendEntry:appendRecord(conversation,records,entryIds,()=>301+3*entryIds.length),
    placeSubmission(id,entry) { actions.push({id,entry}); },
    settleSubmission(id,fields) { actions.push({id,...fields}); },
    start(id,doc,run) {
      assert.equal(id,conversation); assert.equal(live,doc); assert(!result.run.inputs);
      result.run = {inputs:run.inputs,first:run.first??0};
    },
  };
  try {
    result.receipt = await admitSubmission(tx,conversation,draft,now,{steeringMode,followUpMode});
  } catch (error) {
    if (error instanceof errors.ConversationIdle || error instanceof errors.ConversationBusy) result.error = error.name;
    else if (/already identifies a submission/.test(error.message)) result.error = 'Submission type conflict';
    else if (/kind must be a non-empty string/.test(error.message)) result.error = 'Missing inbox input kind';
    else throw error;
    assert.deepEqual(result,{error:result.error,created:{},run:{},items,entries:[],actions:[]});
  }
  admissions.push({draft,items,busy,failedFirst,existing,steeringMode,followUpMode,conversation,next,now,head,entryIds,result});
}
const input = {type:'input',content:'What changed?'};
const again = {type:'continue'};
const note = {type:'write',entry:{kind:'note',data:{tag:'queued'}}};
const backlog = [follow(1),steer(3),write(5,{head:4}),follow(7)];
const restarted = [follow(1),reset(2),steer(4)];
for (const busy of [false,true]) for (const items of [[],backlog,restarted]) {
  for (const draft of [input,
    {...input,whenBusy:'steer',onAbort:'keep',content:[block],entry:{...custom,head:'self'},requestId:'review'},
    {...input,whenBusy:'reject',notify:{taskId:12,key:'notify'}},
    {...input,whenIdle:'reject',whenBusy:'steer'},
    {...input,whenBusy:'followUp',onAbort:'withdraw'},
    note,{type:'write',entry:{kind:'event',model:[]}},
    {type:'write',entry:{kind:'reset',head:'self'}},
    {type:'write',entry:{kind:'summary',head:3}},
    {type:'write',entry:{kind:'summary',head:7}},
    again,
  ]) await admit(draft,items,{busy});
}
for (const items of [[],backlog,restarted]) {
  await admit(again,items,{failedFirst:3,steeringMode:'all',followUpMode:'all'});
  await admit({...input,entry:custom},items,{followUpMode:'all'});
}
for (const status of ['queued','placed','done','unanswered']) {
  await admit({...input,whenBusy:'reject',requestId:'used'},[],{busy:true,prior:{type:'input',status}});
}
await admit({...again,requestId:'other'},[],{prior:{type:'write',status:'done'}});
await admit({...input,entry:{kind:''},requestId:'used'},[],{prior:{type:'input',status:'done'}});
const fixture = JSON.stringify({revision,cases,probes,picks,admissions})+'\n';
const queued = await queuedResets(git,revision,api,appendRecord);
const queuedUrl = new URL('../hashish/internal/durable/testdata/pi-queued-resets.json',import.meta.url);
const expectedQueued = JSON.stringify(queued,null,2)+'\n';
if (mode==='--write') writeFileSync(queuedUrl,expectedQueued);
else assert.equal(readFileSync(queuedUrl,'utf8'),expectedQueued,'Pi queued reset comparison drift');
console.log('Queued resets',queued.cases.length,'boundaries',mode);
const idle = await captureIdleResets(git,revision);
const resetFixture = JSON.stringify(idle,null,2)+'\n';
const resetUrl = new URL('../hashish/internal/durable/testdata/pi-idle-reset.json',import.meta.url);
if (mode==='--write') writeFileSync(resetUrl,resetFixture);
else assert.equal(readFileSync(resetUrl,'utf8')===resetFixture,true,'Pi idle reset comparison drift');
const url = new URL('../hashish/internal/durable/testdata/pi-inbox.json',import.meta.url);
if (mode==='--write') writeFileSync(url,fixture);
else assert.equal(readFileSync(url,'utf8')===fixture,true,'Pi inbox comparison drift');
console.log('Durable inbox:',cases.length,'traces,',changes,'changes,',placements,'placements,',settlements,
  'settlements,',withdrawals,'withdrawals,',probes.length,'entry probes and',picks.length,'projections,',admissions.length,'admissions,',
  idle.scenarios.length,'idle traces,',idle.scenarios.flatMap(s=>s.steps).length,'live and historical views',mode);
