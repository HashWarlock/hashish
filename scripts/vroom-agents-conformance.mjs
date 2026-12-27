// Node 24. Run Pi's agent document and conversation forks over its real
// in-memory session. No package installation or model access is required.
import assert from 'node:assert/strict';
import {sessionReference} from './vroom-session-reference.mjs';
import {execFileSync} from 'node:child_process';
import {readFileSync, writeFileSync} from 'node:fs';

const [repo,mode]=process.argv.slice(2);
if(!repo || !['--check','--write'].includes(mode) || process.argv.length!==4)
  throw Error('Usage: node scripts/vroom-agents-conformance.mjs <pi-repository> --check|--write');
const {revision,projects}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[0-9a-f]{40}$/);
const git=(...args)=>execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'},
});
for(const path of ['packages/durable','packages/chord','apps/roam'])
  assert.equal(git('rev-parse','--verify',revision+':'+path).trim(),projects[path].tree);


// Run the two Pi harness methods on Pi's SessionImpl, with the real
// built-in documents. Omit the scheduler, model client and remote tools.
// Only the returned conversation facade is replaced by a holder for its ID.
const source=file=>git('cat-file','blob',revision+':packages/'+file);
const harness=file=>source('durable/src/harness/'+file+'.ts');
function excerpt(file,start,stop) {
  const code=harness(file);
  const at=code.indexOf(start),end=code.indexOf(stop,at);
  assert.ok(at>=0 && end>at,'Missing '+file+' '+start);
  return code.slice(at,end+stop.length);
}
const creationSource=[
  'import {SessionImpl} from "../session/session.ts";',
  'import {ROOT_CONVERSATION_ID} from "../types.ts";',
  'import {defineDoc} from "../documents.ts";',
  'import {configure,createAgent} from "./agent.ts";',
  source('ai/src/utils/uuid.ts'),
  ...['Live','Inbox','Usage','Provider'].map(doc=>excerpt(doc.toLowerCase(),'export const '+doc+'Doc =','\n});')),
  'export const NoteDoc=defineDoc({kind:"vroom.metadata",version:1,scope:"conversation",history:"rewindable",fork:"asOf",initial:()=>({}),checkpointWhen:()=>true});',
  'class ConversationImpl {constructor(id){this.id=id}}',
  'export class CreationSession extends SessionImpl {',
  '#options; #host; constructor(storage,clock,options){super(storage,clock);this.#options=options;}',
  'createFixture(target,options,context){return this.#create(target,options,context)}',
  excerpt('harness','\tasync #create(target:', '\n\t}'),
  excerpt('harness','\tprotected override async conversationCreated(', '\n\t}'),
  '}',
].join('\n');
const {MemoryStorage,agent,context,UserEntry,creation}=await sessionReference(git,revision,creationSource);
const {LiveDoc,InboxDoc,UsageDoc,ProviderDoc,NoteDoc,CreationSession}=creation;
const installed=[
  {name:'review',sections:['product','scope'],tools:[
    {name:'inspect'},{name:'log',callers:['tools']},{name:'find',deferred:true}]},
  {name:'report',sections:['scope','output'],tools:[
    {name:'inspect',deferred:true},{name:'chart',callers:['model']},{name:'list'}]},
  {name:'deploy',sections:['release'],tools:[{name:'publish'},{name:'canary',deferred:true}]},
];
const defaults=['review','report'];
const defs=installed.map(ext=>({...ext,sections:ext.sections.map(key=>({key}))}));
const registry={installed:()=>defs,extension:name=>defs.find(e=>e.name===name)};
const settings=agent.resolveSettings({extensions:defs.filter(e=>defaults.includes(e.name))});
const names=items=>items.map(item=>item.name);
function resolved(state) {
  const a=agent.resolveAgent(state,registry,settings,error=>{throw error});
  return {...a,extensions:names(a.extensions),tools:names(a.tools),callable:names(a.callable),
    deferred:names(a.deferred),sections:a.sections.map(s=>s.key)};
}
const list=items=>items.map(name=>({name}));
function change(patch) {
  const result={...patch};
  for(const key of ['tools','extensions','modelTools']) {
    const value=result[key];
    if(value!=null) result[key]=Array.isArray(value)?list(value):
      Object.fromEntries(Object.entries(value).map(([op,items])=>[op,list(items)]));
  }
  return result;
}
const steps=[], rooms=new Map(), marks=new Map(), providers=new Map();
const copy=x=>JSON.parse(JSON.stringify(x));
let events=[];
const docs=[LiveDoc,InboxDoc,UsageDoc,ProviderDoc,agent.AgentDoc,NoteDoc];
async function documents(id,read) {
  const values={};
  for(const doc of docs) values[doc.definition.kind]=copy(await read(doc));
  const {sessionId}=values['pi.provider'];
  assert.match(sessionId,/^[\da-f]{8}-[\da-f]{4}-7[\da-f]{3}-[89ab][\da-f]{3}-[\da-f]{12}$/);
  if(!providers.has(id)) assert.ok(![...providers.values()].includes(sessionId));
  else assert.equal(providers.get(id),sessionId);
  providers.set(id,sessionId);
  delete values['pi.provider'];
  return values;
}
async function observe(tx,id,event) {
  const values=await documents(id,doc=>tx.doc(doc,id));
  events.push({event,documents:values});
}
const session=new CreationSession(new MemoryStorage(),()=>steps.length+1,{
  async conversationCreated(tx,record) {
    await observe(tx,record.id,'created');
    const note=await tx.doc(NoteDoc,record.id);
    note.text??='created';
    await observe(tx,record.id,'review');
    if(note.text==='created') note.text='reviewed';
  },
});
async function step(room,op,details={}) {
  events=[];
  const {agent:patch={},parent,at,names}=details;
  if(['root','create','fork'].includes(op)) {
    const ownership={kind:'ownerless'};
    const target=op==='root'?{kind:'root'}:op==='create'?{kind:'independent',ownership}:
      {kind:'fork',parentId:rooms.get(parent),at:marks.get(at),ownership};
    const {id}=await session.createFixture(target,{
      agent:change(patch),
      async init(tx,id) {
        await observe(tx,id,'init');
        (await tx.doc(NoteDoc,id)).text=room;
      },
    },context);
    if(rooms.has(room)) {
      assert.equal(rooms.get(room),id);
      assert.deepEqual(events,[]);
    } else assert.deepEqual(events.map(e=>e.event),['created','review','init']);
    rooms.set(room,id);
  } else {
    const id=rooms.get(room);
    if(op==='configure') await session.commit(tx=>agent.configure(tx,id,change(patch)),context);
    else if(op==='load') await session.commit(tx=>agent.addTools(tx,id,names),context);
    else if(op==='append') {
      const entry=await session.commit(tx=>tx.appendEntry(UserEntry,id,
        {model:[{role:'user',content:at,timestamp:steps.length+1}]}),context);
      marks.set(at,entry.id);
    } else assert.equal(op,'reopen');
  }
  const values=await documents(rooms.get(room),doc=>session.snapshot(doc,rooms.get(room),context));
  steps.push(copy({room,op,...details,events,documents:values,resolved:resolved(values['pi.agent'])}));
}
const fields={
  model:{provider:'local',modelId:'billing/v2'},thinkingLevel:'xhigh',
  extensions:{add:['deploy','review','missing'],remove:['report']},
  tools:['find','inspect','log','missing','list','find','chart'],
  modelTools:{remove:['chart'],add:['find','inspect','find','missing']},
  instructions:'Review the product.\nCheck totals.',cwd:'/billing',maxTurns:Number.MAX_SAFE_INTEGER,
  compaction:{enabled:true,reserveTokens:0,keepRecentTokens:120,backgroundTokens:2048,
    modelOverrides:{'local/billing/v2':{enabled:false,reserveTokens:400}}},
};
try {
  await step('billing','root',{agent:fields});
  await step('billing','root',{agent:{cwd:'/ignored'}});
  await step('billing','append',{at:'before'});
  await step('billing','configure',{agent:{cwd:'/current',instructions:'Changed'}});
  await step('branch','fork',{parent:'billing',at:'before',agent:{instructions:'Fork'}});
  await step('branch','reopen');
  await step('nested','fork',{parent:'branch',at:'before'});
  await step('plain','create');
  for(const [key,value] of Object.entries(fields)) {
    await step('plain','configure',{agent:{[key]:value}});
    await step('plain','configure',{agent:{}});
    await step('plain','reopen');
    await step('plain','append',{at:key});
    await step('plain','configure',{agent:{[key]:null}});
    await step('plain','reopen');
    await step(key,'fork',{parent:'plain',at:key});
    await step(key,'reopen');
  }
  for(const level of ['off','minimal','low','medium','high','xhigh','max'])
    await step('plain','configure',{agent:{thinkingLevel:level}});
  for(const patch of [
    {extensions:['report','review','review','unknown'],tools:{remove:['inspect','list','find']},
      modelTools:{add:['list'],remove:['inspect','find']},instructions:'',cwd:'',maxTurns:1},
    {extensions:[],tools:[],modelTools:[]},
    {extensions:null,tools:null,modelTools:null,instructions:null,compaction:{enabled:false}},
  ]) {
    await step('plain','configure',{agent:patch});
    await step('plain','load',{names:['find','find','inspect','missing']});
    await step('plain','reopen');
  }
} finally { await session.close(context); }
const target=new URL('../hashish/internal/durable/testdata/pi-agents.json',import.meta.url);
const data=JSON.stringify({revision,installed,defaults}).slice(0,-1)+',\n"steps":[\n'+
  steps.map(step=>'  '+JSON.stringify(step)).join(',\n')+'\n]}\n';
if(mode==='--write') writeFileSync(target,data);
else assert.equal(readFileSync(target,'utf8'),data,'Conversation settings changed');
console.log('Pi agents',steps.length,'steps',providers.size,'conversations',
  steps.flatMap(step=>step.events).length,'hook observations',mode);
