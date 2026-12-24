// Node 24. Pi commits the agent and transcript to its in-memory session.
// Task scheduling, installed tools and model replies are synthetic.
import assert from 'node:assert/strict';
import {readFileSync,writeFileSync} from 'node:fs';
import {toolReference,runToolTurns} from './vroom-tool-loop-reference.mjs';

const [repo,mode]=process.argv.slice(2);
if (!repo||!['--check','--write'].includes(mode)||process.argv.length!==4)
  throw Error('Usage: node scripts/vroom-tool-branches-conformance.mjs <pi-repository> --check|--write');
const {pi,revision}=await toolReference(repo,{branches:true});
const context=pi.BACKGROUND_CONTEXT;
const {kind,history,fork}=pi.AgentDoc.definition;
assert.deepEqual([kind,history,fork],['pi.agent','rewindable','asOf']);
class BranchSession extends pi.SessionImpl {
  conversationCreated(tx,record) {return pi.createAgent(tx,record)}
}
const ownerless={ownership:{kind:'ownerless'}};
const search=pi.createToolSearchTool();
const tool=(name,description)=>({name,description,parameters:{type:'object'},deferred:true});
const catalog=[
  tool('github_get_issue','Get a GitHub issue by number'),
  tool('github_list_repos','List the repositories of a user'),
  tool('review_api','Review API standards'),
  tool('review_gateway','Review gateway standards'),
  tool('review_backend','Review backend standards'),
];
const names=catalog.map(tool=>tool.name);
const [issue,repos,api,gateway,backend]=names;
const ask=(query,limit=1)=>({name:search.name,args:{query,limit}});
const traces=[];
const counts={prompts:0,searches:0,misses:0,loaded:0,offers:0,forks:0,resets:0,orderDifferences:0};

async function trace(name,scenario) {
  const steps=[],rooms=new Map(),storage=new pi.MemoryStorage();
  const session=new BranchSession(storage,()=>123);
  const snapshot=room=>session.snapshot(pi.AgentDoc,rooms.get(room),context);
  const saved=async room=>(await snapshot(room)).modelTools?.add??[];
  async function branch(room,source,entry) {
    assert.ok(!rooms.has(room));
    const {id}=await session.commit(tx=>tx.forkConversation(rooms.get(source),entry,ownerless),context);
    rooms.set(room,id);
    const step={room,action:'fork',source,entry,saved:await saved(room)};
    counts.forks++;
    steps.push(step);
    return step;
  }
  async function reset(room) {
    const row=await session.commit(tx=>tx.appendEntry(pi.ResetEntry,rooms.get(room),{head:'self'}),context);
    const step={room,action:'reset',entry:row.id,saved:await saved(room)};
    counts.resets++;
    steps.push(step);
    return step;
  }
  async function prompt(room,calls=[],registry=names) {
    const id=rooms.get(room);
    const {id:input}=await session.commit(tx=>tx.appendEntry(pi.UserEntry,id,
      {model:[{role:'user',content:'Review '+steps.length,timestamp:123}]}),context);
    const tools=[search,...registry.map(name=>{
      const tool=catalog.find(item=>item.name===name);
      assert.ok(tool);
      return {...tool,replay:'safe',execute(){assert.fail('Unexpected invocation of '+name)}};
    })];
    const committed=[];
    // Only AgentDoc and transcript entries cross the session boundary. Map
    // the fixture host's local task/entry IDs to actual session entry IDs.
    const host={
      prefix:'prompt_'+input+'_',
      snapshot:()=>snapshot(room),
      view:()=>pi.readContext(session,storage,id,context),
      system:patch=>session.commit(tx=>tx.appendEntry(pi.SystemEntry,id,patch),context),
      commit:(local,write)=>session.commit(tx=>write({
        ...local,
        doc:(token,key)=>token===pi.AgentDoc?tx.doc(token,id):local.doc(token,key),
        async appendEntry(token,key,draft) {
          const actual=await tx.appendEntry(token,id,draft);
          committed.push(actual);
          return local.appendEntry(token,key,draft);
        },
      }),context),
    };
    const {offers,controls,entries}=await runToolTurns(pi,{tools,calls,limit:Math.max(2,calls.length),branch:host});
    assert.deepEqual(committed.map(row=>row.kind),entries.map(row=>row.kind));
    assert.equal(committed.length,2*calls.length+1);
    const searches=calls.map(({args},i)=>{
      const request=committed[2*i],result=committed[2*i+1];
      assert.equal(request.kind,'pi.assistant');
      assert.equal(result.kind,'pi.tool-result');
      const {content,details,isError,toolName}=result.model[0];
      assert.equal(isError,false);
      assert.equal(toolName,search.name);
      const control=controls[i];
      assert.deepEqual(control,details.loaded.length?{addTools:details.loaded}:undefined);
      assert.deepEqual(offers[i+1].added,details.loaded);
      counts.loaded+=details.loaded.length;
      if (!details.loaded.length) counts.misses++;
      return {...args,request:request.id,entry:result.id,
        result:{output:content,details,...(control?{control}:{})}};
    });
    counts.prompts++;
    counts.searches+=searches.length;
    counts.offers+=offers.length;
    for (const {offered,shown} of offers) if (offered.some((name,i)=>shown[i]!==name)) counts.orderDifferences++;
    const step={room,action:'prompt',registry,input,searches,offers,
      answer:committed.at(-1).id,saved:await saved(room)};
    steps.push(step);
    return step;
  }
  try {
    const {id}=await session.commit(tx=>tx.createConversation(ownerless),context);
    rooms.set('main',id);
    await scenario({prompt,branch,reset});
    traces.push({name,steps});
  } finally {
    await session.close(context);
  }
}

await trace('load order across prompts',async({prompt})=>{
  await prompt('main',[ask('repositories')]);
  const next=await prompt('main',[ask('repositories'),ask('issue')]);
  assert.deepEqual(next.offers[0].added,[]);
  assert.deepEqual(next.saved,[repos,issue]);
  assert.deepEqual((await prompt('main')).offers[0].offered,[search.name,repos,issue]);
});

await trace('result and answer fork points',async({prompt,branch})=>{
  const first=await prompt('main',[ask('issue')]);
  await prompt('main',[ask('repositories')]);
  const rows=[first.input,first.searches[0].request,first.searches[0].entry,first.answer];
  for (const [i,entry] of rows.entries()) {
    const room='child'+i;
    const child=await branch(room,'main',entry);
    assert.deepEqual(child.saved,i===3?[issue]:[]);
    await prompt(room,[ask('issue')]);
  }
  assert.deepEqual((await prompt('main')).saved,[issue,repos]);
});

await trace('multi-round forks and independent descendants',async({prompt,branch})=>{
  const first=await prompt('main',[ask('gateway'),ask('issue'),ask('weather')]);
  const [,second,third]=first.searches;
  assert.deepEqual((await branch('mid','main',second.entry)).saved,[gateway]);
  assert.deepEqual((await branch('late','main',third.request)).saved,[gateway,issue]);
  const child=await prompt('mid',[ask('repositories')]);
  await prompt('late',[ask('backend')]);
  await prompt('main',[ask('api')]);
  await branch('grandchild','mid',child.answer);
  await branch('ancestor','mid',first.input);
  assert.deepEqual((await prompt('ancestor')).saved,[]);
  assert.deepEqual((await prompt('grandchild')).saved,[gateway,repos]);
  assert.deepEqual((await prompt('main')).saved,[gateway,issue,api]);
});

await trace('reset baselines retain the agent',async({prompt,reset,branch})=>{
  await prompt('main',[ask('weather')]);
  await reset('main');
  const first=await prompt('main',[ask('repositories'),ask('issue')]);
  const marker=await reset('main');
  await reset('main');
  const next=await prompt('main',[ask('github')]);
  assert.deepEqual(next.offers[0].added,[search.name,repos,issue]);
  await branch('before','main',first.input);
  await branch('after','main',marker.entry);
  assert.deepEqual((await prompt('before')).saved,[]);
  assert.deepEqual((await prompt('after')).offers[0].added,[search.name,repos,issue]);
});

await trace('registry removal and return',async({prompt,reset})=>{
  await prompt('main',[ask('issue'),ask('repositories')]);
  const absent=await prompt('main',[ask('issue')],names.filter(name=>name!==issue));
  assert.deepEqual(absent.saved,[issue,repos]);
  assert.deepEqual(absent.offers[0].removed,[issue]);
  const restored=await prompt('main',[],names.toReversed());
  // The agent resolves in saved order. A minimal system patch appends a
  // returning declaration until the next reset writes a full baseline.
  assert.deepEqual(restored.offers[0].offered,[search.name,issue,repos]);
  assert.deepEqual(restored.offers[0].shown,[search.name,repos,issue]);
  await reset('main');
  assert.deepEqual((await prompt('main')).offers[0].shown,[search.name,issue,repos]);
});

await trace('tie order and dormant names',async({prompt,branch})=>{
  const start=await prompt('main',[ask('review',2)],names.toReversed());
  assert.deepEqual(start.saved,[backend,gateway]);
  const dormant=await prompt('main',[],[]);
  assert.deepEqual(dormant.offers[0].offered,[search.name]);
  await branch('away','main',dormant.answer);
  await prompt('away',[ask('review')],[api]);
  await prompt('main',[ask('review')]);
  assert.deepEqual((await prompt('away')).saved,[backend,gateway,api]);
  assert.deepEqual((await prompt('main',[ask('review')])).saved,[backend,gateway,api]);
});

const encoded='{"revision":'+JSON.stringify(revision)+',\n "catalog":'+JSON.stringify(catalog)+
  ',\n "traces":[\n'+traces.map(({name,steps})=>'  {"name":'+JSON.stringify(name)+',\n   "steps":[\n'+
    steps.map(step=>'    '+JSON.stringify(step)).join(',\n')+'\n   ]}').join(',\n')+'\n ]\n}\n';
const path=new URL('../hashish/internal/toolsearch/testdata/pi-tool-branches.json',import.meta.url);
if (mode==='--write') writeFileSync(path,encoded);
else assert.equal(readFileSync(path,'utf8'),encoded,'Pi branch discovery changed');
console.log('Durable branch discovery',traces.length,'traces',JSON.stringify(counts),mode);
