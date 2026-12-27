// Node 24. Run Pi's agent document and conversation forks over its real
// in-memory session. No package installation or model access is required.
import assert from 'node:assert/strict';
import {profileCases} from './vroom-profile-reference.mjs';
import {execFileSync} from 'node:child_process';
import {readFileSync, writeFileSync} from 'node:fs';
import {registerHooks, stripTypeScriptTypes} from 'node:module';

const [repo,mode]=process.argv.slice(2);
if(!repo || !['--check','--write'].includes(mode) || process.argv.length!==4)
  throw Error('Usage: node scripts/vroom-provider-settings-conformance.mjs <pi-repository> --check|--write');
const {revision,projects}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[0-9a-f]{40}$/);
const git=(...args)=>execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'},
});
for(const path of ['packages/durable','packages/chord','apps/roam'])
  assert.equal(git('rev-parse','--verify',revision+':'+path).trim(),projects[path].tree);

// Durable persists the requested level. Resolve the effective level with
// Roam's actual picker against one fixed, sparse model offer. Vroom keeps
// both values to recheck a saved choice if its policy later changes.
const plugin=file=>git('cat-file','blob',revision+':apps/roam/plugins/'+file);
const contract=plugin('harness/contract.ts');
const levels=plugin('providers/thinking-levels.ts');
const declarations=[
  contract.match(/^export const THINKING_LEVELS = .+;/m)?.[0],
  ...['offeredLevels','levelRunAt'].map(name=>{
    const start=levels.indexOf('export function '+name+'(');
    const end=levels.indexOf('\n}',start);
    assert.ok(start>=0 && end>start,'Missing Pi declaration '+name);
    return levels.slice(start,end+2);
  }),
];
assert.ok(declarations[0]);
const js=stripTypeScriptTypes(declarations.join('\n'));
const {THINKING_LEVELS,levelRunAt}=await import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));
const offer={model:{thinkingLevels:['off','low','high']}};

// Exercise the shipped V decision for every nonempty subset in rank
// order. The browser uses one-based ranks, with zero reserved for errors.
await import('../hashish/internal/canvas/session.js');
const picker=globalThis.VroomSession;
assert.deepEqual(picker.levels,THINKING_LEVELS);
let comparisons=0;
for(let mask=1;mask<(1<<THINKING_LEVELS.length);mask++) {
  const thinkingLevels=THINKING_LEVELS.filter((_,rank)=>mask&(1<<rank));
  for(const [rank,level] of THINKING_LEVELS.entries()) {
    const effective=levelRunAt(level,{model:{thinkingLevels}});
    const expected=THINKING_LEVELS.indexOf(effective)+1;
    assert.ok(expected>0 && thinkingLevels.includes(effective));
    assert.equal(picker.thinking(rank+1,mask),expected,'Request '+level+' under mask '+mask);
    comparisons++;
  }
}
assert.equal(comparisons,889);

// Resolve only pinned TypeScript modules, as in the idle reset comparison.
const aliases=new Map([
  ['@earendil-works/chord/context','chord/src/context/index.ts'],
  ['@earendil-works/chord/delta','chord/src/delta/index.ts'],
  ['@earendil-works/chord/json','chord/src/json.ts'],
  ['@earendil-works/chord/watch','chord/src/watch.ts'],
  ['@earendil-works/pi-schema','schema/src/index.ts'],
  ['@earendil-works/pi-telemetry','telemetry/src/index.ts'],
]);
async function runtime() {
  const hooks=registerHooks({
    resolve(specifier,{parentURL}) {
      const url=aliases.has(specifier) ? 'settings:/'+aliases.get(specifier) : new URL(specifier,parentURL).href;
      assert.match(url,/^settings:\/(?:durable|chord|telemetry|schema)\/src\/[\w/-]+\.ts$/);
      return {url,shortCircuit:true};
    },
    load(url) {
      const source=git('cat-file','blob',revision+':packages/'+url.slice('settings:/'.length));
      return {format:'module',source:stripTypeScriptTypes(source),shortCircuit:true};
    },
  });
  try {
    const {SessionImpl}=await import('settings:/durable/src/session/session.ts');
    const {MemoryStorage}=await import('settings:/durable/src/storage/memory.ts');
    const agent=await import('settings:/durable/src/harness/agent.ts');
    const {UserEntry,ResetEntry}=await import('settings:/durable/src/entries.ts');
    const {BACKGROUND_CONTEXT}=await import('settings:/chord/src/context/index.ts');
    return {SessionImpl,MemoryStorage,agent,UserEntry,ResetEntry,context:BACKGROUND_CONTEXT};
  } finally {
    hooks.deregister();
  }
}

const {SessionImpl,MemoryStorage,agent,UserEntry,ResetEntry,context}=await runtime();
// Install only the harness's agent document hook. No tasks, tools or
// extensions run. Pi requires a model ID. Only legacy provider-only
// examples use this reserved fixture ID, omitted on projection to Vroom.
const implicit='fixture';
class SettingsSession extends SessionImpl {
  conversationCreated(tx,record) { return agent.createAgent(tx,record); }
}
const budgets=await profileCases({revision,git,agent,Session:SettingsSession,MemoryStorage,UserEntry,ResetEntry,context});
const budgetFile=new URL('../hashish/internal/durable/testdata/pi-budget-profiles.json',import.meta.url);
const data=JSON.stringify({...budgets,steps:undefined}).slice(0,-1)+',\n"steps":[\n'+
  budgets.steps.map(step=>'  '+JSON.stringify(step)).join(',\n')+'\n]}\n';
if(mode==='--write') writeFileSync(budgetFile,data);
else assert.equal(readFileSync(budgetFile,'utf8'),data,'Compaction profiles changed');
console.log('Compaction profiles',budgets.steps.length,'revisions and reads',budgets.ids.length,'models',mode);
const steps=[], rooms=new Map(), entries=new Map();
const now=()=>steps.length+1;
const session=new SettingsSession(new MemoryStorage(),now);
const settings=agent.resolveSettings(undefined);
const ownerless={ownership:{kind:'ownerless'}};
async function current(id) {
  const state=await session.snapshot(agent.AgentDoc,id,context);
  const resolved=agent.resolveAgent(state,{installed:()=>[]},settings,error=>{ throw error; });
  assert.deepEqual(resolved.model,state.model);
  assert.equal(Object.hasOwn(resolved,'model'),Object.hasOwn(state,'model'));
  assert.equal(resolved.thinkingLevel,state.thinkingLevel??'off');
  if(!Object.hasOwn(state,'thinkingLevel')) return resolved.model;
  assert.ok(resolved.model && resolved.model.modelId!==implicit);
  return {...resolved.model,thinkingLevel:state.thinkingLevel,
    runThinkingLevel:levelRunAt(resolved.thinkingLevel,offer)};
}

// Only user messages serve as fork points. Use Vroom revisions to name
// those boundaries, independent of Pi's internal entry and commit IDs.
async function step(room,input) {
  const {action,provider,modelId,message,thinkingLevel}=input;
  if(action==='create' || action==='fork') {
    assert.ok(!rooms.has(room));
    const {id}=await session.commit(tx=>action==='create' ? tx.createConversation(ownerless)
      : tx.forkConversation(rooms.get(input.sourceId).id,entries.get(input.sourceId+'/'+input.sourceRevision),ownerless),context);
    rooms.set(room,{id,revision:0});
  }
  const target=rooms.get(room);
  const {id}=target;
  if(action==='set_provider' || action==='read') {
    // Vroom replaces a whole choice. Clear the independent Pi thinking
    // field when a new choice omits levels. A read leaves both untouched.
    assert.notEqual(modelId,implicit);
    const change=action==='read' ? {model:undefined,thinkingLevel:undefined} :
      {model:provider==='' ? null : {provider,modelId:modelId??implicit},thinkingLevel:thinkingLevel??null};
    await session.commit(tx=>agent.configure(tx,id,change),context);
  } else if(action==='message' || action==='reset') {
    const model=message===undefined ? {} : {model:[{role:'user',content:message,timestamp:now()}]};
    const entry=await session.commit(tx=>action==='message' ? tx.appendEntry(UserEntry,id,model)
      : tx.appendEntry(ResetEntry,id,{head:'self',...model}),context);
    if(action==='message') entries.set(room+'/'+(target.revision+1),entry.id);
  } else assert.ok(action==='create' || action==='fork');
  if(action!=='read') target.revision++;
  const choice=await current(id);
  target.choice=choice;
  const row={room,input,revision:target.revision};
  if(choice!==undefined) {
    row.defaultProvider=choice.provider;
    if(choice.modelId!==implicit) row.defaultModelId=choice.modelId;
    if(choice.thinkingLevel!==undefined) {
      row.defaultThinkingLevel=choice.thinkingLevel;
      row.defaultRunThinkingLevel=choice.runThinkingLevel;
    }
  }
  steps.push(row);
  return target.revision;
}
const set=(room,provider,modelId)=>step(room,{action:'set_provider',provider,modelId});
const mark=(room,message)=>step(room,{action:'message',message});
const unchanged=room=>step(room,{action:'read'});
const fork=(room,sourceId,sourceRevision)=>step(room,{action:'fork',title:room,sourceId,sourceRevision});
try {
  const main='main', first='worker.operations', second='worker.quality-v2_a';
  await step(main,{action:'create',title:main});
  const before=await mark(main,'Before the first choice');
  await set(main,'');
  await set(main,first);
  await set(main,first);
  await unchanged(main);
  const selected=await mark(main,'Operations');
  await set(main,second);
  const replaced=await mark(main,'Quality');
  await set(main,'');
  await unchanged(main);
  const cleared=await mark(main,'No default');
  await set(main,'x');
  await step(main,{action:'reset'});
  await step(main,{action:'reset',message:'Next review'});
  const after=await mark(main,'After reset');
  await set(main,'w'.repeat(64));

  await fork('before',main,before);
  await fork('selected',main,selected);
  await fork('replaced',main,replaced);
  await fork('cleared',main,cleared);
  await fork('after',main,after);
  const inherited=await mark('selected','Inherited choice');
  await set('selected',second);
  const changed=await mark('selected','Child choice');
  await set('selected','');
  await set(main,second);
  await fork('grandchild','selected',inherited);
  await fork('sibling','selected',changed);
  await set('grandchild','worker.architecture');
  await set('sibling','');
  await set('before',first);
  await set('cleared',second);

  // Revisit every room after writes to parents, children and siblings.
  for(const [room,target] of rooms) {
    assert.deepEqual(await current(target.id),target.choice);
    await unchanged(room);
  }

  // Preserve all legacy views above. A choice on the same worker can
  // replace only the model, or drop it to return to worker selection.
  const studio='studio', fast='operations-fast', deep='operations-deep';
  await step(studio,{action:'create',title:studio});
  await set(studio,first,fast);
  const speed=await mark(studio,'Quick review');
  await set(studio,first,deep);
  await unchanged(studio);
  await step(studio,{action:'reset'});
  const detail=await mark(studio,'Detailed review');
  await set(studio,second,deep);
  const transfer=await mark(studio,'Same ID on a different worker');
  await set(studio,first);
  const automatic=await mark(studio,'Let the worker select');
  await set(studio,first,deep);
  await set(studio,'');
  await fork('speed',studio,speed);
  await fork('detail',studio,detail);
  await fork('transfer',studio,transfer);
  await fork('automatic',studio,automatic);
  await set('speed',first,deep);
  await set('detail',first,fast);
  for(const room of [studio,'speed','detail','transfer','automatic']) {
    const target=rooms.get(room);
    assert.deepEqual(await current(target.id),target.choice);
    await unchanged(room);
  }

  // Fork every supported request after the source has been cleared.
  // Explicit off and no saved request must remain distinguishable.
  const effort='effort', boundaries=new Map();
  const choose=(room,thinkingLevel)=>step(room,{action:'set_provider',provider:first,modelId:deep,
    thinkingLevel,runThinkingLevel:levelRunAt(thinkingLevel,offer)});
  await step(effort,{action:'create',title:effort});
  for(const level of THINKING_LEVELS) {
    await choose(effort,level);
    if(level==='medium') await unchanged(effort);
    if(level==='high') await step(effort,{action:'reset'});
    boundaries.set(level,await mark(effort,'Requested '+level));
  }
  await set(effort,first,deep);
  const unspecified=await mark(effort,'No saved effort');
  await set(effort,'');
  for(const [level,boundary] of boundaries) await fork(level,effort,boundary);
  await fork('unspecified',effort,unspecified);
  await choose('max','off');
  await choose('medium','high');
  for(const room of [effort,'max','medium','off','unspecified']) {
    const target=rooms.get(room);
    assert.deepEqual(await current(target.id),target.choice);
    await unchanged(room);
  }
} finally {
  await session.close(context);
}
const fixture=new URL('../hashish/internal/durable/testdata/pi-provider-settings.json',import.meta.url);
const bytes=JSON.stringify({revision,steps},null,2)+'\n';
if(mode==='--write') writeFileSync(fixture,bytes);
else assert.equal(readFileSync(fixture,'utf8'),bytes,'Provider settings fixture changed');
const count=action=>steps.filter(s=>s.input.action===action).length;
console.log('Provider settings:',steps.length,'views,',count('set_provider'),'writes,',
  count('fork'),'historical forks,',count('reset'),'resets,',comparisons,'thinking choices',mode);
