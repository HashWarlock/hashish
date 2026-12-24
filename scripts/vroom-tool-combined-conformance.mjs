// Node 24. Seed a private selection on Pi's AgentDoc, then resolve each
// model offer against the current registry and the actual saved transcript.
// Catalog reads and model input are synthetic. The session, generation,
// search and tool implementations come from pinned Git objects.
import assert from 'node:assert/strict';
import {readFileSync,writeFileSync} from 'node:fs';
import {toolReference,runToolTurns} from './vroom-tool-loop-reference.mjs';

const [repo,mode]=process.argv.slice(2);
if (!repo||!['--check','--write'].includes(mode)||process.argv.length!==4)
  throw Error('Usage: node scripts/vroom-tool-combined-conformance.mjs <pi-repository> --check|--write');
const {pi,revision}=await toolReference(repo,{branches:true});
const context=pi.BACKGROUND_CONTEXT;
const search=pi.createToolSearchTool();
const tool=(name,description)=>({name,description,parameters:{type:'object'},deferred:true});
const catalog=[
  tool('brief','Assemble evidence for a product'),
  tool('find','Search catalog records by literal terms'),
  tool('read','Read a specific component'),
  tool('review_api','Review API standards'),
  tool('review_gateway','Review gateway standards'),
  tool('review_backend','Review backend standards'),
];
const names=catalog.map(t=>t.name);
const ask=(query,limit=1)=>({name:search.name,args:{query,limit}});
const read=name=>({name,args:{}});
const traces=[];
const counts={prompts:0,offers:0,searches:0,misses:0,loaded:0,reads:0,savedReads:0,
  firstReads:0,dormantPrompts:0,orderDifferences:0};

async function trace(name,initial,scenario) {
  const storage=new pi.MemoryStorage();
  const session=new pi.SessionImpl(storage,()=>123);
  const prompts=[];
  try {
    const {id}=await session.commit(tx=>tx.createConversation({ownership:{kind:'ownerless'}}),context);
    await session.commit(async tx=>{
      const agent=await tx.doc(pi.AgentDoc,id);
      agent.modelTools={add:[...initial]};
    },context);
    const snapshot=()=>session.snapshot(pi.AgentDoc,id,context);
    const saved=async()=>(await snapshot()).modelTools.add;
    assert.deepEqual(await saved(),initial);
    await scenario(async(calls,registry=names)=>{
      const prior=await saved();
      const active=prior.filter(name=>registry.includes(name));
      assert.ok(active.length>0);
      if (active.length<prior.length) counts.dormantPrompts++;
      const input=await session.commit(tx=>tx.appendEntry(pi.UserEntry,id,
        {model:[{role:'user',content:'Review '+prompts.length,timestamp:123}]}),context);
      // The task host uses local IDs. Commit the same entries and update
      // the actual AgentDoc on the session's timeline before each offer.
      const branch={
        prefix:'review_'+input.id+'_',
        snapshot,
        view:()=>pi.readContext(session,storage,id,context),
        system:patch=>session.commit(tx=>tx.appendEntry(pi.SystemEntry,id,patch),context),
        commit:(local,write)=>session.commit(tx=>write({
          ...local,
          doc:(token,key)=>token===pi.AgentDoc?tx.doc(token,id):local.doc(token,key),
          async appendEntry(token,key,draft) {
            await tx.appendEntry(token,id,draft);
            return local.appendEntry(token,key,draft);
          },
        }),context),
      };
      const invoked=[];
      const tools=[search,...registry.map(name=>{
        const definition=catalog.find(t=>t.name===name);
        assert.ok(definition);
        return {...definition,replay:'safe',execute(args,api) {
          invoked.push({name,id:api.callId});
          return {output:[{type:'text',text:name+' ran'}]};
        }};
      })];
      const limit=Math.max(2,calls.length);
      assert.ok(limit<=4);
      const {offers,entries,controls}=await runToolTurns(pi,{tools,calls,limit,branch});
      assert.deepEqual(offers[0].offered,[search.name,...active]);
      assert.equal(offers.length,calls.length+1);
      const results=entries.filter(row=>row.kind==='pi.tool-result');
      assert.equal(results.length,calls.length);
      const expected=[];
      const steps=calls.map(({name,args},i)=>{
        const {content,details,isError,toolName,toolCallId}=results[i].model[0];
        assert.equal(isError,false);
        assert.equal(toolName,name);
        assert.equal(toolCallId,branch.prefix+(i+1));
        assert.ok(offers[i].shown.includes(name));
        const step={name,args,id:toolCallId,output:content[0].text};
        const control=controls[i];
        if (name===search.name) {
          assert.ok(details.loaded.every(t=>offers[i].remaining.includes(t)));
          assert.deepEqual(offers[i+1].added,details.loaded);
          assert.deepEqual(control,details.loaded.length?{addTools:details.loaded}:undefined);
          step.result={output:content,details,...(control?{control}:{})};
          counts.searches++;
          counts.loaded+=details.loaded.length;
          if (!details.loaded.length) counts.misses++;
        } else {
          assert.equal(control,undefined);
          assert.equal(step.output,name+' ran');
          expected.push({name,id:toolCallId});
          counts.reads++;
          if (active.includes(name)) counts.savedReads++;
          if (!i) counts.firstReads++;
        }
        return step;
      });
      assert.deepEqual(invoked,expected);
      counts.prompts++;
      counts.offers+=offers.length;
      for (const {offered,shown} of offers) if (offered.some((t,i)=>shown[i]!==t)) counts.orderDifferences++;
      const row={registry,limit,steps,offers,invoked:invoked.map(t=>t.name),saved:await saved()};
      prompts.push(row);
      return row;
    });
    traces.push({name,initial,prompts});
  } finally {
    await session.close(context);
  }
}

await trace('saved read before a new match',['find'],async prompt=>{
  const first=await prompt([read('find'),ask('literal assemble',2),read('brief')]);
  assert.deepEqual(first.saved,['find','brief']);
  await prompt([read('brief'),ask('literal'),ask('component'),read('read')]);
  await prompt([read('read'),read('find')]);
});

await trace('miss then shared catalog',['brief','find'],async prompt=>{
  await prompt([ask('missing'),read('find'),ask('component'),read('read')]);
  const next=await prompt([ask('component'),ask('component'),read('brief')]);
  assert.deepEqual(next.saved,['brief','find','read']);
});

await trace('registration ties and repeated search',['review_gateway'],async prompt=>{
  const first=await prompt([ask('review'),read('review_backend'),ask('review'),read('review_api')],names.toReversed());
  assert.deepEqual(first.saved,['review_gateway','review_backend','review_api']);
  await prompt([read('review_gateway'),ask('review',3)]);
});

await trace('withdrawn alias returns to its original position',['read','brief'],async prompt=>{
  await prompt([read('read')]);
  const limited=await prompt([read('brief'),ask('component'),ask('literal')],['brief','find']);
  assert.deepEqual(limited.saved,['read','brief','find']);
  const restored=await prompt([read('read'),ask('component'),read('find')]);
  assert.deepEqual(restored.offers[0].offered,[search.name,'read','brief','find']);
  assert.deepEqual(restored.offers[0].shown,[search.name,'brief','find','read']);
});

await trace('empty deferred list and restored candidates',['find','brief','read'],async prompt=>{
  await prompt([read('read'),ask('literal',8),ask('review',8)],['read','find','brief']);
  const expanded=await prompt([ask('review',3),read('review_gateway'),ask('review',8)]);
  assert.equal(expanded.saved.length,names.length);
  await prompt([read('review_backend'),ask('review')]);
});

const encoded='{"revision":'+JSON.stringify(revision)+',\n "catalog":'+JSON.stringify(catalog)+
  ',\n "traces":[\n'+traces.map(({name,initial,prompts})=>'  {"name":'+JSON.stringify(name)+
    ',"initial":'+JSON.stringify(initial)+',\n   "prompts":[\n'+
    prompts.map(p=>'    '+JSON.stringify(p)).join(',\n')+'\n   ]}').join(',\n')+'\n ]\n}\n';
const path=new URL('../hashish/internal/toolsearch/testdata/pi-tool-combined.json',import.meta.url);
if (mode==='--write') writeFileSync(path,encoded);
else assert.equal(readFileSync(path,'utf8'),encoded,'Pi combined discovery changed');
console.log('Durable combined discovery',traces.length,'traces',JSON.stringify(counts),mode);
