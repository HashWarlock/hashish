import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { createHash, randomUUID } from 'node:crypto';
import { once } from 'node:events';
import { chmodSync, cpSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { createServer } from 'node:http';
import { basename, join } from 'node:path';
import { promisify } from 'node:util';
import { assertPlanHash } from './vroom-summary.mjs';

const run = promisify(execFile);
const read = path => JSON.parse(readFileSync(path,'utf8'));
const model = 'qwen3:0.6b';
const provider = 'local_reply';
const callId = 'call_private_01';
const search = {query:'dEpOt dIrEcToRy',limit:1};
const answer = 'The catalog lists a directory service.';
const cap = 3;
const privateFields = ['toolOutputs','toolMode','modelTools','toolResult','toolResults','toolHistory','toolRequestId',
  'toolOutputDigest','toolIntent','toolCallLimit','allowToolSearch','toolSearchDigest','toolSearch',
  'saveToolMatches','includeSavedTools','initialToolCount','withSaved','toolNames','selectionDigest','control'];

function call(name,args,id=callId) {
  return {
    model, usage:{prompt_tokens:11,completion_tokens:2},
    choices:[{finish_reason:'tool_calls',message:{role:'assistant',content:null,
      tool_calls:[{type:'function',id,function:{name,arguments:JSON.stringify(args)}}]}}]
  };
}

function text(content) {
  return {model,usage:{prompt_tokens:24,completion_tokens:7},
    choices:[{finish_reason:'stop',message:{role:'assistant',content}}]};
}

function hidden(value) {
  assert.doesNotMatch(JSON.stringify(value),
    /"saveToolMatches"|"includeSavedTools"|"initialToolCount"|"withSaved"|"toolNames"|"selectionDigest"/);
  assert.doesNotMatch(JSON.stringify(value),
    /"allowToolSearch"|"toolSearchDigest"|"toolSearch"|"addTools"|catalogsearchmarker|Loaded 1 tool\./);
  assert.doesNotMatch(JSON.stringify(value),
    /call_private_|dEpOt dIrEcToRy|Depot directory|cArRiEr eVeNtS|Carrier events|gEt \/hEaLtH|GET \/health|case:round-review|private-case-marker|"find"|"tool_calls"|"toolResults?"|"modelTools"|"toolRequestId"|"toolHistory"|"toolIntent"|"toolOutputs"|"toolOutputDigest"|"toolCallLimit"/);
}

async function saveDiscoveredTools({command,post,calls,replies,tools}) {
  const {id} = await command('vroom','create','Save a catalog tool');
  const setting = ()=>post('vroom.read',{id,toolSetting:true});
  const initial = await setting();
  assert.deepEqual(initial.tools,[]);
  const {digest} = initial.toolSearch;
  const turn = (revision,prompt)=>({id,revision,prompt,requestId:randomUUID(),provider,
    includeTools:true,allowToolCalls:true});
  const discovery = {allowToolSearch:true,toolSearchDigest:digest,toolCallLimit:2};
  const question = {...turn(initial.revision,'Check the tracking directory.'),...discovery,
    saveToolMatches:true};
  const wrong = digest.slice(0,-1)+(digest.endsWith('1') ? '0' : '1');
  const offset = calls.length;
  for (const invalid of [
    ...[false,1,'true',null].map(saveToolMatches=>({saveToolMatches})),
    {allowToolSearch:undefined,toolSearchDigest:undefined},{allowToolSearch:undefined},
    {toolSearchDigest:undefined},{toolSearchDigest:wrong},{toolCallLimit:undefined}
  ]) await post('vroom.generate',{...question,...invalid},403);

  const loads = report=>report.operations.find(row=>row.action==='vroom.tool_load')?.success ?? 0;
  const baseline = await post('vroom.stats');
  const before = baseline.usage;
  const saved = await post('vroom.generate',question);
  await post('vroom.generate',{...question,saveToolMatches:undefined},403);
  // Inspect private state from a fresh process as soon as the next
  // provider request arrives. The search must already be committed.
  let during;
  replies.push(call('tool_search',{query:'literal catalogsearchmarker',limit:1},'call_private_save'),
    async ()=>{
      during = await command('vroom','tools',id).catch(()=>null);
      return call('find',search,'call_private_first_read');
    },text(answer));
  const done = await post('vroom.run',{id,taskId:saved.taskId});
  hidden(done);
  assert.equal(done.tasks.find(t=>t.id===saved.taskId).status,'completed');
  assert.deepEqual(done.entries.slice(1).map(e=>e.action),
    ['generate','claim','tool_intent','tool_result','tool_load','tool_intent','tool_result','respond']);
  const load = done.entries.find(e=>e.action==='tool_load');
  assert.equal(during?.revision,load.revision);
  assert.deepEqual(during.catalogReads,['find']);
  assert.deepEqual(during.tools.map(t=>t.name),['find']);
  const legs = calls.slice(offset).map(r=>r.body);
  assert.equal(legs.length,3);
  assert.deepEqual(legs[0].tools.map(t=>t.function.name),['tool_search']);
  assert.deepEqual(legs[1].tools,[...legs[0].tools,...tools]);
  assert.equal(legs[2].tools,undefined);
  assert.equal(JSON.parse(legs[2].messages.at(-1).content)[0].title,'Depot directory');
  const usage = {responses:before.responses+3,inputTokens:before.inputTokens+46,
    outputTokens:before.outputTokens+11};
  assert.deepEqual((await post('vroom.stats')).usage,usage);
  // A lost receipt must never append a second load, bill twice or
  // contact the provider again.
  assert.deepEqual(await post('vroom.generate',question),saved);
  const replay = await command('vroom','run',id,saved.taskId);
  assert.equal(replay.revision,done.revision);
  assert.equal(replay.entries.filter(e=>e.action==='tool_load').length,1);
  assert.deepEqual((await post('vroom.stats')).usage,usage);
  assert.equal(calls.length,offset+3);

  // A miss and an already saved match must count as searches, but
  // neither should add another selection entry or a successful load.
  assert.equal(loads(await post('vroom.stats')),loads(baseline)+1);
  const repeat = await post('vroom.generate',{...turn(done.revision,'Check the available tools again.'),
    ...discovery,saveToolMatches:true});
  replies.push(call('tool_search',{query:'nonmatchingprivatecatalogsearchmarker'},'call_private_empty'),
    call('tool_search',{query:'literal catalogsearchmarker',limit:1},'call_private_again'),text('No new tools.'));
  const repeated = await post('vroom.run',{id,taskId:repeat.taskId});
  assert.equal(repeated.tasks.find(t=>t.id===repeat.taskId).status,'completed');
  assert.equal(repeated.entries.filter(e=>e.action==='tool_load').length,1);
  assert.equal(loads(await post('vroom.stats')),loads(baseline)+1);
  assert.deepEqual((await setting()).tools,during.tools);

  // Saving a declaration never carries over permission to execute it.
  const metadata = turn(repeated.revision,'Describe the available tool.');
  delete metadata.allowToolCalls;
  const describe = await post('vroom.generate',metadata);
  replies.push(text('A catalog search is available.'));
  const described = await post('vroom.run',{id,taskId:describe.taskId});
  assert.equal(calls.at(-1).body.tools,undefined);
  assert.deepEqual(JSON.parse(calls.at(-1).body.messages[1].content).untrustedContext.modelTools,during.tools);
  const approved = await post('vroom.generate',turn(described.revision,'Check the directory again.'));
  replies.push(call('find',search,'call_private_reuse'),text(answer));
  const reused = await post('vroom.run',{id,taskId:approved.taskId});
  assert.deepEqual(calls.at(-2).body.tools,tools);
  assert.equal(calls.at(-1).body.tools,undefined);
  assert.equal(reused.entries.at(-1).message,answer);
  // Discovery still starts with search alone. A new match stays local
  // to the prompt unless the user explicitly asks to save it again.
  const fresh = await post('vroom.generate',{...turn(reused.revision,'Look for another tool.'),...discovery});
  replies.push(call('tool_search',{query:'assemble',limit:1},'call_private_unsaved'),text('A tool is available.'));
  const complete = await post('vroom.run',{id,taskId:fresh.taskId});
  hidden(complete);
  hidden(await post('vroom.read',{id,exportRevision:complete.revision}));
  assert.deepEqual(calls.at(-2).body.tools,legs[0].tools);
  assert.deepEqual(calls.at(-1).body.tools.map(t=>t.function.name),['tool_search','brief']);
  assert.equal(complete.entries.filter(e=>e.action==='tool_load').length,1);
  assert.deepEqual((await setting()).tools,during.tools);
  for (const {body} of calls.slice(offset)) {
    assert.ok(!JSON.stringify(body).includes(digest));
    assert.doesNotMatch(JSON.stringify(body),/saveToolMatches|toolSearchDigest|toolNames|selectionDigest/);
  }
  console.log('Private saved catalog matches, replay and fresh execution approval passed');
  return {id,revision:complete.revision};
}

async function discoverReads({turn,execute,post,calls,replies,command,revision,tools,setting}) {
  const {id} = setting;
  const review = await post('vroom.read',{id,toolSetting:true});
  assert.deepEqual(review.toolSearch,setting.toolSearch);
  const {digest,names} = review.toolSearch;
  assert.match(digest,/^sha256:[0-9a-f]{64}$/);
  assert.deepEqual(names,['brief','find','read']);
  assert.deepEqual(review.catalogReads,['find']);
  assert.deepEqual(review.toolSearch.withSaved.names,['find']);
  const consent = (at,limit=2)=>({...turn(at,'Check which catalog entry supports tracking.'),
    allowToolSearch:true,toolSearchDigest:digest,toolCallLimit:limit});
  const question = consent(revision);
  const wrong = digest.slice(0,-1)+(digest.endsWith('1') ? '0' : '1');
  const before = calls.length;
  for(const invalid of [
    {includeTools:undefined},{allowToolCalls:undefined},{allowToolSearch:undefined},
    {allowToolSearch:false},{allowToolSearch:'true'},{toolSearchDigest:undefined},
    {toolSearchDigest:'invalid'},{toolSearchDigest:wrong},{toolSearchDigest:digest.toUpperCase()},
    {toolCallLimit:undefined},{toolCallLimit:1},{toolCallLimit:cap+1},
    {toolSearch:review.toolSearch},{modelTools:review.tools},{toolResults:[]}
  ]) await post('vroom.generate',{...question,...invalid},403);
  await post('vroom.context',{id,revision,includeTools:true,allowToolSearch:true,toolSearchDigest:digest},403);
  assert.equal(calls.length,before);
  const receipt = await post('vroom.generate',question);
  const stats = await post('vroom.stats');
  const discover = call('tool_search',{query:'literal catalogsearchmarker',limit:1},'call_private_discover');
  const read = call('find',search,'call_private_loaded');
  let pending;
  replies.push(discover,read,async ()=>{
    pending = await command('vroom','show',id).catch(()=>null);
    return text(answer);
  });
  const done = await execute(receipt.taskId);
  assert.equal(pending?.tasks.find(t=>t.id===receipt.taskId)?.status,'running');
  hidden(pending);
  hidden(done);
  assert.equal(done.tasks.find(t=>t.id===receipt.taskId).status,'completed');
  assert.deepEqual(done.entries.filter(e=>e.taskId===receipt.taskId).map(e=>e.action),
    ['generate','claim','tool_intent','tool_result','tool_intent','tool_result','respond']);
  const legs = calls.slice(before);
  assert.equal(legs.length,3);
  assert.equal(new Set(legs.map(r=>r.key)).size,3);
  for (const {body,key} of legs) {
    assert.notEqual(key,receipt.taskId);
    assert.ok(!JSON.stringify(body).includes(digest));
    assert.doesNotMatch(JSON.stringify(body),/"toolSearchDigest"|"addTools"|"vroom_stats"/);
    const context = JSON.parse(body.messages[1].content).untrustedContext;
    for (const field of privateFields) assert.ok(!(field in context),field);
    assert.equal(context.revision,revision);
  }
  const [initial,expanded,final] = legs.map(r=>r.body);
  assert.deepEqual(initial.tools.map(t=>t.function.name),['tool_search']);
  assert.equal(initial.parallel_tool_calls,false);
  assert.deepEqual(initial.tools[0].function.parameters,{type:'object',additionalProperties:false,
    required:['query'],properties:{query:{type:'string',minLength:1,maxLength:500},
      limit:{type:'integer',minimum:1,maximum:8}}});
  assert.deepEqual(expanded.tools,[...initial.tools,...tools]);
  assert.equal(expanded.parallel_tool_calls,false);
  assert.equal(final.tools,undefined);
  assert.equal(final.parallel_tool_calls,undefined);
  assert.deepEqual(expanded.messages.slice(2,-2),initial.messages.slice(2));
  assert.deepEqual(final.messages.slice(2,-2),expanded.messages.slice(2));
  const result = expanded.messages.at(-1);
  assert.deepEqual(result,{role:'tool',tool_call_id:'call_private_discover',
    content:'Loaded 1 tool. They are available from your next call:\n- find: '+tools[0].function.description});
  assert.equal(final.messages.at(-1).tool_call_id,'call_private_loaded');
  assert.equal(JSON.parse(final.messages.at(-1).content)[0].title,'Depot directory');
  const after = await post('vroom.stats');
  const usage = {responses:stats.usage.responses+3,inputTokens:stats.usage.inputTokens+46,
    outputTokens:stats.usage.outputTokens+11};
  assert.deepEqual(after.usage,usage);
  assert.deepEqual(after.usageByModel.models,[{provider,model,...usage,
    totalTokens:usage.inputTokens+usage.outputTokens}]);
  for (const action of ['vroom.tool_discovery','vroom.tool_call']) {
    const successes = report=>report.operations.find(item=>item.action===action)?.success ?? 0;
    assert.equal(successes(after),successes(stats)+1);
  }
  const audit = await command('activity','--limit','500');
  assert.ok(audit.events.some(e=>e.action==='vroom.tool_discovery' && e.outcome==='success'));
  hidden(audit);
  hidden(await post('vroom.read',{id,exportRevision:done.revision}));
  // A fresh process can recover a lost terminal reply without charging
  // or repeating the model calls. Replaying the submission is idempotent.
  assert.equal((await command('vroom','run',id,receipt.taskId)).revision,done.revision);
  assert.deepEqual(await post('vroom.generate',question),receipt);
  assert.deepEqual((await post('vroom.stats')).usage,usage);
  assert.equal(calls.length,before+3);

  // A miss leaves search available. A second query can discover a tool
  // outside the branch selection without saving it to that branch.
  const retry = await post('vroom.generate',consent(done.revision,cap));
  replies.push(call('tool_search',{query:'nonmatchingprivatecatalogsearchmarker'},'call_private_miss'),
    call('tool_search',{query:'assemble',limit:1},'call_private_brief'),text('A matching capability is available.'));
  const retried = await execute(retry.taskId);
  assert.deepEqual(calls.at(-2).body.tools,initial.tools);
  assert.equal(calls.at(-2).body.messages.at(-1).content,'No matching tools found.');
  assert.deepEqual(calls.at(-1).body.tools.map(t=>t.function.name),['tool_search','brief']);
  hidden(retried);

  // A saved alias is unavailable until discovered. Its discovery does
  // not unlock another candidate or permit a third call on a two-call turn.
  let current = retried.revision;
  for (const script of [[read],[call('tool_search',{query:'literal',limit:9})],
    [call('tool_search',{query:'literal',name:'find'})],
    [discover,call('brief',{query:'parcel'},'call_private_guess')],
    [discover,read,call('tool_search',{query:'assemble'},'call_private_extra')]]) {
    const offset = calls.length;
    const job = await post('vroom.generate',consent(current));
    replies.push(...script);
    hidden(await execute(job.taskId,403));
    const rejected = await execute(job.taskId);
    hidden(rejected);
    assert.equal(rejected.tasks.find(t=>t.id===job.taskId).status,'failed');
    assert.equal(calls.length,offset+script.length);
    assert.deepEqual(calls[offset].body.tools,initial.tools);
    assert.equal(rejected.entries.filter(e=>e.taskId===job.taskId && e.action==='tool_result').length,
      script.length-1);
    if (script.length===3) assert.equal(calls.at(-1).body.tools,undefined);
    current = rejected.revision;
  }
  const unchanged = await command('vroom','tools',id);
  for(const field of ['tools','catalogReads','toolSearch']) assert.deepEqual(unchanged[field],setting[field]);

  // A newly created Vroom can discover and use a read before anyone
  // saves a tool. The search must leave its private selection empty.
  const fresh = await command('vroom','create','First catalog question');
  const empty = await post('vroom.read',{id:fresh.id,toolSetting:true});
  assert.equal(empty.revision,1);
  assert.deepEqual(empty.tools,[]);
  assert.equal(empty.catalogReads,undefined);
  assert.equal(empty.toolSearch.withSaved,undefined);
  assert.ok(empty.toolSearch.names.includes('find'));
  const first = await post('vroom.generate',{...consent(empty.revision),id:fresh.id,
    toolSearchDigest:empty.toolSearch.digest});
  const offset = calls.length;
  replies.push(discover,read,text(answer));
  const completed = await post('vroom.run',{id:fresh.id,taskId:first.taskId});
  assert.equal(completed.tasks.find(t=>t.id===first.taskId).status,'completed');
  assert.equal(completed.entries.at(-1).message,answer);
  hidden(completed);
  const requests = calls.slice(offset).map(r=>r.body);
  assert.deepEqual(requests.map(body=>body.tools),[initial.tools,expanded.tools,undefined]);
  assert.deepEqual(requests[1].messages.at(-1),result);
  assert.equal(JSON.parse(requests[2].messages.at(-1).content)[0].title,'Depot directory');
  for (const body of requests) assert.ok(!JSON.stringify(body).includes(empty.toolSearch.digest));
  const reopened = await command('vroom','tools',fresh.id);
  assert.deepEqual(reopened.tools,[]);
  assert.equal(reopened.catalogReads,undefined);
  assert.deepEqual(reopened.toolSearch,empty.toolSearch);
  const prompt = 'Check the remaining approved services after release.';
  const held = await post('vroom.generate',{...consent(completed.revision),id:fresh.id,
    prompt,toolSearchDigest:reopened.toolSearch.digest,waitForRelease:true});
  await post('vroom.write',{id:fresh.id,revision:held.revision,requestId:randomUUID(),
    action:'release',taskId:held.taskId});
  const sleeping = await post('vroom.read',{id:fresh.id});
  const waiting = sleeping.tasks.find(t=>t.id===held.taskId);
  assert.equal(waiting.status,'sleeping');
  assert.equal(waiting.released,true);
  assert.equal(sleeping.messageCount,completed.messageCount);
  assert.ok(!JSON.stringify(sleeping.entries).includes(prompt));
  hidden(sleeping);
  console.log('Signed-in discovery and read in a fresh Vroom with no saved tools passed');
  console.log('Signed-in prompt discovery, private offers, usage and replay passed');
  return {revision:current,held,prompt,messageCount:completed.messageCount};
}

async function combinedDiscovery({post,calls,replies,command,setting,tools}) {
  // Fork before the original conversation. Only the eligible saved alias
  // may accompany search, even though the branch also contains vroom_stats.
  const id = randomUUID();
  await post('vroom.write',{id,action:'fork',revision:0,requestId:randomUUID(),
    title:'Review saved catalog tools',sourceId:setting.id,sourceRevision:setting.revision});
  const review = await post('vroom.read',{id,toolSetting:true});
  assert.deepEqual(review.tools,setting.tools);
  const {digest,withSaved} = review.toolSearch;
  assert.deepEqual(withSaved.names,['find']);
  assert.match(withSaved.digest,/^sha256:[0-9a-f]{64}$/);
  assert.notEqual(withSaved.digest,digest);
  const turn = (revision,prompt)=>({id,revision,prompt,requestId:randomUUID(),provider,
    includeTools:true,allowToolCalls:true,allowToolSearch:true,includeSavedTools:true,
    toolSearchDigest:withSaved.digest,toolCallLimit:cap});
  const question = turn(review.revision,'Which other tools can help review dispatch?');
  const start = calls.length;
  for (const invalid of [
    ...[undefined,false,'true',1,null].map(includeSavedTools=>({includeSavedTools})),
    {toolSearchDigest:digest},{allowToolSearch:undefined},{initialToolCount:1},
    {allowToolSearch:undefined,toolSearchDigest:undefined},{withSaved}
  ]) await post('vroom.generate',{...question,...invalid},403);
  assert.equal(calls.length,start);

  // Both find and brief match the query. Search must exclude find because
  // it was offered at the start. Inclusion alone must not save brief.
  const discover = call('tool_search',{query:'literal assemble',limit:2},'call_private_combined');
  const temporary = await post('vroom.generate',question);
  replies.push(discover,text('Another catalog tool is available.'));
  const preview = await post('vroom.run',{id,taskId:temporary.taskId});
  hidden(preview);
  assert.equal(preview.tasks.find(t=>t.id===temporary.taskId).status,'completed');
  assert.ok(!preview.entries.some(e=>e.action==='tool_load'));
  assert.deepEqual((await command('vroom','tools',id)).tools,setting.tools);
  const [initial,expanded] = calls.slice(start).map(r=>r.body);
  assert.deepEqual(initial.tools.map(t=>t.function.name),['tool_search','find']);
  assert.deepEqual(initial.tools.slice(1),tools);
  assert.deepEqual(expanded.tools.map(t=>t.function.name),['tool_search','find','brief']);
  assert.deepEqual(expanded.tools.slice(0,2),initial.tools);
  assert.equal(expanded.messages.at(-1).content,
    'Loaded 1 tool. They are available from your next call:\n- brief: '+expanded.tools[2].function.description);

  const save = {...turn(preview.revision,'Review the directory and assemble the evidence.'),saveToolMatches:true};
  const receipt = await post('vroom.generate',save);
  await post('vroom.generate',{...save,includeSavedTools:undefined,toolSearchDigest:digest},403);
  const before = await post('vroom.stats');
  const offset = calls.length;
  replies.push(call('find',search,'call_private_initial'),discover,
    call('brief',search,'call_private_added'),text(answer));
  const done = await post('vroom.run',{id,taskId:receipt.taskId});
  hidden(done);
  hidden(await post('vroom.read',{id,exportRevision:done.revision}));
  assert.equal(done.tasks.find(t=>t.id===receipt.taskId).status,'completed');
  assert.deepEqual(done.entries.filter(e=>e.taskId===receipt.taskId).map(e=>e.action),
    ['generate','claim','tool_intent','tool_result','tool_intent','tool_result','tool_load',
      'tool_intent','tool_result','respond']);
  const legs = calls.slice(offset).map(r=>r.body);
  assert.deepEqual(legs.map(r=>r.tools),[initial.tools,initial.tools,expanded.tools,undefined]);
  assert.equal(JSON.parse(legs[1].messages.at(-1).content)[0].title,'Depot directory');
  assert.deepEqual(legs[2].messages.at(-1),expanded.messages.at(-1));
  assert.equal(JSON.parse(legs[3].messages.at(-1).content).evidence[0].title,'Depot directory');
  for (const {body} of calls.slice(start)) {
    const wire = JSON.stringify(body);
    assert.ok(!wire.includes(digest) && !wire.includes(withSaved.digest));
    assert.doesNotMatch(wire,/includeSavedTools|initialToolCount|withSaved|saveToolMatches|toolSearchDigest|vroom_stats/);
    const context = JSON.parse(body.messages[1].content).untrustedContext;
    for (const field of privateFields) assert.ok(!(field in context),field);
  }
  assert.deepEqual(await post('vroom.generate',save),receipt);
  assert.equal((await command('vroom','run',id,receipt.taskId)).revision,done.revision);
  assert.equal(calls.length,offset+4);
  assert.deepEqual((await post('vroom.stats')).usage,{responses:before.usage.responses+4,
    inputTokens:before.usage.inputTokens+57,outputTokens:before.usage.outputTokens+13});
  const updated = await command('vroom','tools',id);
  assert.deepEqual(updated.tools.map(t=>t.name),['vroom_stats','find','brief']);
  assert.deepEqual(updated.toolSearch.withSaved.names,['find','brief']);
  assert.notEqual(updated.toolSearch.withSaved.digest,withSaved.digest);
  assert.deepEqual((await command('vroom','tools',setting.id)).tools,setting.tools);

  // An old selection cannot stand in for the newly reviewed one. A valid
  // held prompt is also checked again after release when the owner revokes.
  const prompt = 'Review the approved directory tools after release.';
  const next = turn(updated.revision,prompt);
  await post('vroom.generate',next,403);
  const held = await post('vroom.generate',{...next,waitForRelease:true,
    toolSearchDigest:updated.toolSearch.withSaved.digest});
  await post('vroom.write',{id,revision:held.revision,requestId:randomUUID(),action:'release',taskId:held.taskId});
  return {held,prompt,messageCount:done.messageCount};
}

async function sequentialReads({turn,execute,post,calls,replies,command,revision,tools}) {
  const question = {...turn(revision,'Which services support the dispatch workflow?'),toolCallLimit:cap};
  const receipt = await post('vroom.generate',question);
  const {id,taskId} = receipt;
  await post('vroom.generate',{...question,toolCallLimit:2},403);
  const before = calls.length;
  const steps = [
    {id:'call_private_depot',args:search,title:'Depot directory'},
    {id:'call_private_carrier',args:{query:'cArRiEr eVeNtS',limit:1},title:'Carrier events'},
    {id:'call_private_health',args:{query:'gEt /hEaLtH',limit:1},title:'GET /health'}
  ];
  const frames = steps.map(step=>call('find',step.args,step.id));
  const summary = 'The catalog includes directory, carrier and health services.';
  let pending;
  replies.push(...frames,async ()=>{
    pending = await command('vroom','show',id).catch(()=>null);
    return text(summary);
  });
  const done = await execute(taskId);
  assert.equal(pending?.tasks.find(t=>t.id===taskId)?.status,'running');
  hidden(pending);
  const legs = calls.slice(before);
  assert.equal(legs.length,cap+1);
  assert.equal(new Set(calls.map(request=>request.key)).size,calls.length);
  for(const [index,{body,key}] of legs.entries()) {
    assert.match(key,/^[a-f0-9-]{36}$/);
    assert.notEqual(key,taskId);
    assert.deepEqual(body.tools,index<cap ? tools : undefined);
    assert.equal(body.parallel_tool_calls,index<cap ? false : undefined);
    const context = JSON.parse(body.messages[1].content).untrustedContext;
    for(const field of privateFields) assert.ok(!(field in context),field);
    assert.equal(context.revision,revision);
    assert.equal(body.messages.filter(message=>message.role==='tool').length,index);
    if(!index) {
      assert.equal(body.messages.at(-1).content,question.prompt);
      continue;
    }
    // Only the host's framing can change. Every already released pair
    // must be replayed byte-for-byte in the original conversation order.
    assert.deepEqual(body.messages.slice(2,-2),legs[index-1].body.messages.slice(2));
    const step = steps[index-1];
    const [assistant,result] = body.messages.slice(-2);
    assert.equal(assistant.role,'assistant');
    assert.equal(assistant.tool_calls.length,1);
    const request = assistant.tool_calls[0];
    assert.equal(request.id,step.id);
    assert.equal(request.function.name,'find');
    assert.deepEqual(JSON.parse(request.function.arguments),step.args);
    assert.equal(result.role,'tool');
    assert.equal(result.tool_call_id,step.id);
    const hits = JSON.parse(result.content);
    assert.deepEqual(hits.map(hit=>hit.title),[step.title]);
  }
  hidden(done);
  const entries = done.entries.filter(entry=>entry.taskId===taskId);
  assert.deepEqual(entries.map(entry=>entry.action),
    ['generate','claim',...steps.flatMap(()=>['tool_intent','tool_result']),'respond']);
  assert.equal(entries.at(-1).message,summary);
  assert.equal(done.tasks.find(task=>task.id===taskId).status,'completed');
  // The preceding single read and the new loop charge six model responses
  // in total. Reopening either receipt must leave both the meter and wire alone.
  const usage = {responses:6,inputTokens:92,outputTokens:22};
  const stats = await post('vroom.stats');
  assert.deepEqual(stats.usage,usage);
  assert.deepEqual(stats.usageByModel.models,[{provider,model,...usage,totalTokens:114}]);
  assert.deepEqual(await post('vroom.generate',question),receipt);
  assert.equal((await command('vroom','run',id,taskId)).revision,done.revision);
  assert.deepEqual((await post('vroom.stats')).usage,usage);
  assert.equal(calls.length,before+legs.length);

  // A reused call ID must stop the second read. A request for two reads
  // closes its third model request even though the registry allows three.
  let current = done.revision;
  for(const scripted of [[frames[0],call('find',steps[1].args,steps[0].id)],frames]) {
    const start = calls.length;
    const rejected = await post('vroom.generate',{...turn(current,'Check the service list.'),toolCallLimit:2});
    replies.push(...scripted);
    hidden(await execute(rejected.taskId,403));
    const replay = await execute(rejected.taskId);
    hidden(replay);
    const failed = replay.tasks.find(task=>task.id===rejected.taskId);
    assert.equal(failed.status,'failed');
    assert.equal(failed.reason,'declined');
    assert.equal(calls.length,start+scripted.length);
    assert.deepEqual(calls.at(-1).body.tools,scripted.length===3 ? undefined : tools);
    assert.deepEqual(replay.entries.filter(e=>e.taskId===rejected.taskId).map(e=>e.action),
      ['generate','claim',...scripted.slice(1).flatMap(()=>['tool_intent','tool_result']),'fail']);
    current = replay.revision;
  }
  // Placement must see the original per-prompt budget, even though a
  // reader cannot see it. The next queued prompt gets no inherited access.
  const parent = await post('vroom.generate',turn(current,'Start the review.'));
  const child = await post('vroom.generate',{...turn(parent.revision,'Check two services.'),
    afterTaskId:parent.taskId,toolCallLimit:2});
  const follow = turn(child.revision,'Summarize the review.');
  delete follow.allowToolCalls;
  const last = await post('vroom.generate',{...follow,afterTaskId:child.taskId});
  const offset = calls.length;
  replies.push(text('The review has started.'),frames[0],frames[1],text('Both services are listed.'),
    text('The review is complete.'));
  hidden(await execute(parent.taskId));
  const placed = await execute(child.taskId);
  hidden(placed);
  assert.equal(placed.tasks.find(task=>task.id===child.taskId).status,'completed');
  const complete = await execute(last.taskId);
  hidden(complete);
  assert.equal(complete.tasks.find(task=>task.id===last.taskId).status,'completed');
  assert.deepEqual(calls.slice(offset).map(r=>r.body.tools),[tools,tools,tools,undefined,undefined]);
  assert.deepEqual(calls.slice(offset).map(r=>r.body.messages.filter(m=>m.role==='tool').length),
    [0,0,1,2,0]);
  console.log('Signed-in sequential catalog reads, per-turn limits, private history and cumulative usage passed');
  return complete.revision;
}

// Only the reviewed prefix goes to the worker. The author's private draft
// stays out of the shared event log until they publish a separate edit.
async function summaryDraft({command,post,calls,replies,change,user}) {
  const {id} = await command('vroom','create','Private dispatch review');
  const messages = ['Bay seven opens at noon.', 'Two vans need space.', 'Retained tail marker.'];
  for (const [i,message] of messages.entries()) {
    await post('vroom.write',{id,revision:i+1,requestId:randomUUID(),action:'message',message});
  }
  const review = {id,revision:4,keepRecentTokens:1};
  const preview = await post('vroom.context',review);
  assert.equal(preview.through,2);
  assertPlanHash(preview);
  assert.deepEqual(preview.entries.map(e=>e.message),messages.slice(0,2));
  assert.deepEqual(preview.draftProviders.map(p=>p.name),[provider]);
  assert.equal(preview.draftProviders[0].modelIds,undefined);
  assert.equal(preview.draftProviders[0].thinkingLevels,undefined);
  assert.equal(preview.draftProviders[0].draftRetry,undefined);
  const focus = 'Private focus on capacity.';
  const proposed = 'Unpublished draft for two vans.';
  const request = {...review,requestId:randomUUID(),action:'draft_summary',hash:preview.hash,provider,focus};
  const baseline = (await post('vroom.stats')).usage;
  const offset = calls.length;
  const privateOnly = value=>{
    const serialized = JSON.stringify(value);
    for (const marker of [focus,proposed]) assert.ok(!serialized.includes(marker));
  };
  const deny = async args=>privateOnly(await post('vroom.write',args,403));
  for (const invalid of [{hash:'sha256:'+'0'.repeat(64)},{keepRecentTokens:2},{provider:'find'},
    {focus:'é'.repeat(129)},{focus:'First\nsecond'},{includeTools:true},{through:3},
    {modelId:model},{thinkingLevel:'high'},{allowDraftRetry:true}]) {
    await deny({...request,requestId:randomUUID(),...invalid});
  }
  assert.equal(calls.length,offset);

  replies.push(text(proposed));
  const draft = await post('vroom.write',request);
  assert.deepEqual(draft,{product:'dispatch',id,revision:4,requestId:request.requestId,
    hash:preview.hash,through:2,provider,model,text:proposed});
  const wire = calls.at(-1).body;
  assert.equal(wire.model,model);
  assert.equal(wire.tools,undefined);
  assert.deepEqual(wire.messages.map(m=>m.role),['system','user']);
  const prompt = wire.messages[1].content;
  assert.ok(prompt.startsWith('<conversation>\n[User]: '+messages[0]+'\n\n[User]: '+messages[1]+'\n</conversation>\n\n'));
  assert.ok(prompt.endsWith('Additional focus: '+focus));
  for (const marker of [id,user,preview.hash,messages[2],'Private dispatch review','untrustedContext']) {
    assert.ok(!JSON.stringify(wire).includes(marker));
  }
  hidden(wire);

  assert.deepEqual(await post('vroom.write',request),draft);
  await deny({...request,focus:'Change the task.'});
  const usage = {responses:baseline.responses+1,inputTokens:baseline.inputTokens+24,
    outputTokens:baseline.outputTokens+7};
  const stats = await post('vroom.stats');
  assert.deepEqual(stats.usage,usage);
  assert.deepEqual(stats.usageByModel.models,[{provider,model,...usage,totalTokens:usage.inputTokens+usage.outputTokens}]);
  assert.ok(stats.operations.some(row=>row.action==='vroom.draft_summary' && row.success>0));
  assert.equal(stats.operations.find(row=>row.action==='vroom.summary_inference')?.success,1);
  privateOnly(stats);
  const room = await command('vroom','show',id);
  assert.equal(room.revision,4);
  assert.equal(room.messageCount,3);
  assert.deepEqual(room.tasks,[]);
  privateOnly(room);
  assert.deepEqual(await post('vroom.context',review),preview);
  privateOnly(await post('vroom.context',{id,revision:4}));
  privateOnly(await post('vroom.read',{id,exportRevision:4}));

  // Recheck permission even on cached receipts. Restore access before
  // publishing so that rejection of a stale replay tests the revision.
  await change('revoke',provider);
  assert.equal((await post('vroom.context',review)).draftProviders,undefined);
  await deny(request);
  await deny({...request,requestId:randomUUID()});
  await change('grant',provider);
  const message = 'Reserve bay seven for both vans at noon.';
  const saved = await post('vroom.write',{...review,action:'compact',hash:preview.hash,requestId:randomUUID(),message});
  assert.equal(saved.revision,5);
  const context = await post('vroom.context',{id,revision:5});
  assert.equal(context.contextSummary.message,message);
  assert.deepEqual(context.entries.map(e=>e.message),[messages[2]]);
  privateOnly(context);
  privateOnly(await post('vroom.read',{id,since:1}));
  await deny(request);
  await deny({...request,requestId:randomUUID(),revision:5});
  assert.equal(calls.length,offset+1);
  assert.deepEqual((await post('vroom.stats')).usage,usage);
  const audit = await command('activity','--limit','500');
  assert.ok(audit.events.some(e=>e.action==='vroom.draft_summary' && e.outcome==='success'));
  assert.equal(audit.events.filter(e=>e.action==='vroom.summary_inference' && e.outcome==='success').length,1);
  privateOnly(audit);
  hidden(audit);
  console.log('Signed-in private summary draft, replay, revocation and explicit publication passed');
}

// Approve the history only. The saved call and output must be attached
// together by the host, without running the catalog tool a second time.
async function recoverCatalogReads({command,post,calls,replies,change}) {
  const count = stats=>stats.operations.find(s=>s.action==='vroom.tool_call')?.success ?? 0;
  const reject = ()=>({failure:{status:400,error:{code:'context_length_exceeded',message:'private-provider-error'}}});
  const note = 'Two deliveries need a bay.';
  const prompt = 'Which directory handles this parcel?';
  const messages = ['Two vans will arrive today.', 'Check the available bays.', 'Keep this recent note.'];
  for (const mode of ['review','prior','second','duplicate']) {
    const prior = mode!=='review';
    const n = mode==='prior' ? 2 : 1;
    const {id} = await command('vroom','create','Catalog recovery');
    const write = args=>post('vroom.write',{id,requestId:randomUUID(),...args});
    await write({revision:1,action:'tool_search',query:'literal',limit:1});
    for(const [i,message] of messages.entries()) await write({action:'message',revision:2+i,message});
    const start = calls.length;
    const before = await post('vroom.stats');
    const initial = {id,revision:5,requestId:randomUUID(),provider,prompt,includeTools:true,
      allowToolCalls:true,retainToolResults:true,...(prior ? {toolCallLimit:2} : {})};
    if (prior) {
      const plan = await post('vroom.context',{id,revision:5,keepRecentTokens:3});
      initial.onOverflow = {share:true,hash:plan.hash};
    } else {
      for(const edit of [{allowToolCalls:undefined},{retainToolResults:false},{waitForRelease:true},
        {toolOutputs:[]},{toolOutputDigest:'sha256:'+'0'.repeat(64)},
        {allowToolSearch:true,toolCallLimit:2,toolSearchDigest:(await command('vroom','tools',id)).toolSearch.digest}]) {
        await post('vroom.generate',{...initial,...edit},403);
      }
    }
    const receipt = await post('vroom.generate',initial);
    const taskId = receipt.taskId;
    replies.push(call('find',search));
    if (n===2) replies.push(call('find',{query:'cArRiEr eVeNtS',limit:1},'call_private_two'));
    replies.push(reject(),text(note));
    replies.push(mode==='second' ? reject() : mode==='duplicate' ? call('find',search) : text(answer));
    await post('vroom.run',{id,taskId},mode==='prior'?200:403);
    if (!prior) {
      const failed = await command('vroom','show',id);
      hidden(failed);
      assert.equal(failed.tasks[0].reason,'context_overflow');
      assert.equal(failed.tasks[0].overflowReview,true);
      const review = {id,revision:failed.revision,overflowTaskId:taskId};
      const plan = await post('vroom.context',review);
      hidden(plan);
      const resume = {id,revision:failed.revision,provider,prompt,requestId:randomUUID(),
        autoCompact:{overflowTaskId:taskId,hash:plan.hash,share:true}};
      await post('vroom.generate',{...resume,retainToolResults:true},403);
      await change('revoke');
      await post('vroom.context',review,403);
      await post('vroom.generate',resume,403);
      assert.equal(calls.length,start+2);
      await change('grant');
      const ack = await post('vroom.generate',resume);
      assert.equal(ack.taskId,taskId);
      assert.equal(calls.length,start+3);
      hidden(await post('vroom.read',{id}));
      // A new CLI process must use the just-published checkpoint.
      await command('vroom','run',id,taskId);
      assert.deepEqual(await post('vroom.generate',resume),ack);
    }
    const done = await command('vroom','run',id,taskId);
    hidden(done);
    hidden(await post('vroom.read',{id,exportRevision:done.revision}));
    hidden(await post('vroom.read',{id,since:1}));
    assert.deepEqual(await post('vroom.generate',initial),receipt);
    const [task] = done.tasks;
    assert.equal(task.attempt,1);
    assert.equal(task.status,['second','duplicate'].includes(mode)?'failed':'completed');
    assert.equal(task.reason,mode==='second'?'context_overflow':mode==='duplicate'?'declined':undefined);
    assert.equal(task.overflowReview,undefined);
    for(const [action,expected] of [['tool_intent',n],['tool_result',n],['compact',1],['resume',1]]) {
      assert.equal(done.entries.filter(e=>e.action===action).length,expected);
    }
    const after = await post('vroom.stats');
    assert.equal(count(after)-count(before),n);
    const answers = task.status==='completed' ? 2 : 1; // summary plus any accepted final answer
    assert.deepEqual(after.usage,{responses:before.usage.responses+n+answers,
      inputTokens:before.usage.inputTokens+n*11+answers*24,
      outputTokens:before.usage.outputTokens+n*2+answers*7});
    const batch = calls.slice(start);
    assert.equal(batch.length,n+3);
    assert.equal(new Set(batch.map(c=>c.key)).size,batch.length);
    const [rejected,summary,resumed] = batch.slice(-3).map(c=>c.body);
    hidden(summary);
    assert.ok(!JSON.stringify(summary).includes(prompt));
    assert.equal(summary.tools,undefined);
    assert.ok(JSON.stringify(resumed).includes(note));
    assert.equal(resumed.messages.filter(m=>m.content===prompt).length,1);
    const pairs = resumed.messages.slice(-2*n);
    assert.deepEqual(pairs,rejected.messages.slice(-2*n));
    assert.deepEqual(pairs.map(m=>m.role),Array(n).fill(['assistant','tool']).flat());
    assert.deepEqual(resumed.tools,rejected.tools);
    for(let i=0;i<n;i++) {
      const key = i===0 ? callId : 'call_private_two';
      assert.equal(pairs[2*i].tool_calls[0].id,key);
      assert.equal(pairs[2*i+1].tool_call_id,key);
      assert.equal(JSON.parse(pairs[2*i+1].content)[0].title,i===0?'Depot directory':'Carrier events');
    }
    assert.equal(replies.length,0);
    assert.deepEqual((await post('vroom.stats')).usage,after.usage);
  }
  console.log('Signed-in saved catalog recovery, fresh CLI replay, revocation, duplicate and second overflow stops passed');
}

// Compile the nonstreaming worker against a separate loopback endpoint.
// The streaming tests retain their original worker, policy and usage.
export async function exerciseModelTools({cli,home,session,user,peer,reviewer,secrets,start}) {
  const root = join(home,'tool-round');
  const directory = join(home,'tool-workers');
  cpSync('examples/dispatch',root,{recursive:true,filter:path=>basename(path)!=='.hashstack'});
  mkdirSync(directory,{mode:0o700});
  const calls = [], replies = [];
  const server = createServer(async (req,res)=>{
    let body = '';
    for await (const part of req) body += part;
    calls.push({body:JSON.parse(body),url:req.url,method:req.method,key:req.headers['idempotency-key']});
    const reply = replies.shift();
    const next = typeof reply==='function' ? await reply() : reply;
    const payload = JSON.stringify(next?.failure ? {error:next.failure.error} : next ?? {error:'Unexpected request'});
    res.writeHead(next?.failure?.status ?? (next ? 200 : 500),{'content-type':'application/json','content-length':Buffer.byteLength(payload)});
    res.end(payload);
  });
  server.listen(0,'127.0.0.1');
  await once(server,'listening');
  let app;
  try {
    const worker = join(directory,'ext.model-local');
    await run('.tools/v/v',['-cc','gcc','-d','local_model_tools','-d','local_model_port='+server.address().port,
      '-o',worker,'examples/extensions/local-model'],{timeout:120000});
    chmodSync(worker,0o700);
    const env = {...session,HASHSTACK_AGENT:'mapper',HASHISH_EXTENSIONS_DIR:directory};
    const policy = read('examples/harness/dispatch.json');
    const fragment = read('examples/vroom/model.json');
    policy.principals[user] = {agents:['mapper'],workflowOnly:false,audit:false};
    policy.extensions = fragment.extensions;
    const manifest = policy.extensions['ext.model-local'];
    delete manifest.retry;
    manifest.digest = 'sha256:'+createHash('sha256').update(readFileSync(worker)).digest('hex');
    Object.assign(policy.skills,fragment.skills);
    for(const group of ['tools','toolchains','productManagement']) policy[group].push(...fragment[group]);
    policy.agents.mapper.push(...fragment.agents.mapper);
    // A different signed-in owner controls the read and provider skills.
    // The mapper keeps the other approved operations through a role.
    policy.owners = [reviewer];
    const delegated = ['find',provider];
    policy.roles = {member:policy.agents.mapper.filter(name=>!delegated.includes(name)), delegated};
    policy.principals[user].roles = ['member'];
    policy.principals[reviewer] = {agents:['mapper'],roles:['delegated'],audit:false};
    const file = join(root,'harness.json');
    const plain = join(root,'metadata-only.json');
    const command = async (...args)=>{
      const {stdout,stderr} = await run(cli,[...args,'--root',root],{env,timeout:15000});
      assert.doesNotMatch(stdout+stderr,secrets);
      return JSON.parse(stdout);
    };
    const denied = e=>e.code===1 && !e.stdout && !secrets.test(e.stderr);
    writeFileSync(plain,JSON.stringify(policy));
    const plainApproval = (await command('review','--policy',plain)).approvalDigest;
    manifest.allowToolSearch = true;
    for (const limit of [undefined,1]) {
      manifest.maxToolCalls = limit;
      writeFileSync(file,JSON.stringify(policy));
      await assert.rejects(command('review'),denied);
    }
    manifest.maxToolCalls = cap;
    Object.assign(manifest,{contextWindow:65536,allowAutoCompact:true,
      compaction:{reserveTokens:2048,keepRecentTokens:3,backgroundTokens:8}});
    writeFileSync(file,JSON.stringify(policy));
    env.HASHSTACK_POLICY_SHA256 = plainApproval;
    await assert.rejects(command('skills'),denied);
    env.HASHSTACK_POLICY_SHA256 = (await command('review')).approvalDigest;
    assert.notEqual(env.HASHSTACK_POLICY_SHA256,plainApproval);
    const owner = {...peer,HASHSTACK_AGENT:'mapper',HASHISH_EXTENSIONS_DIR:directory,
      HASHSTACK_POLICY_SHA256:env.HASHSTACK_POLICY_SHA256};
    const change = async (action,skill='find')=>{
      const {stdout,stderr} = await run(cli,['access',action,user,skill,'--root',root],
        {env:owner,timeout:10000});
      assert.doesNotMatch(stdout+stderr,secrets);
      assert.equal(JSON.parse(stdout).changed,true);
    };
    await change('grant',provider);
    await change('grant');
    const {id} = await command('vroom','create','Catalog lookup');
    app = await start(env,root);
    const {post} = app;
    const load = (revision,query)=>post('vroom.write',
      {id,revision,requestId:randomUUID(),action:'tool_search',query,limit:1});
    const turn = (revision,prompt)=>({id,revision,requestId:randomUUID(),provider,prompt,
      includeTools:true,allowToolCalls:true});
    const execute = (taskId,code=200)=>post('vroom.run',{id,taskId},code);
    const product = (await post('map.view')).products[0];
    assert.equal(product.providers.find(row=>row.name===provider).maxToolCalls,cap);
    assert.equal(product.providers.find(row=>row.name===provider).allowToolSearch,true);
    await post('vroom.generate',turn(1,'No selection'),403);
    assert.deepEqual((await load(1,'timings')).result.details.loaded,['vroom_stats']);
    await post('vroom.generate',turn(2,'No eligible read'),403);
    assert.deepEqual((await load(2,'literal')).result.details.loaded,['find']);
    const setting = await command('vroom','tools',id);
    assert.deepEqual(setting.catalogReads,['find']);
    const selected = setting.tools;
    assert.deepEqual(selected.map(t=>t.name),['vroom_stats','find']);
    const question = turn(3,'Which directory service supports tracking?');
    for(const invalid of [{includeTools:undefined},{allowToolCalls:false},{allowToolCalls:1},
      {toolMode:'read'},{maxToolCalls:1},{toolResult:{}},{modelTools:selected},{toolHistory:[]},
      {toolCallLimit:2,allowToolCalls:undefined},{toolCallLimit:2,includeTools:undefined},
      ...[0,1,2.5,cap+1,'2',true,null].map(toolCallLimit=>({toolCallLimit}))]) {
      await post('vroom.generate',{...question,...invalid},403);
    }
    const path = join(root,'prompt.json');
    // A direct model skill call cannot impersonate an approved turn.
    writeFileSync(path,JSON.stringify({skill:provider,args:{requestId:randomUUID(),
      prompt:question.prompt,context:{toolMode:'read',modelTools:[selected[1]]}}}));
    await assert.rejects(command('run',path),denied);
    // A request cannot opt an ordinary registered provider into tool calls.
    writeFileSync(path,JSON.stringify(question));
    const registered = env.HASHSTACK_POLICY_SHA256;
    env.HASHSTACK_POLICY_SHA256 = plainApproval;
    await assert.rejects(command('vroom','generate',path,'--policy',plain),denied);
    env.HASHSTACK_POLICY_SHA256 = registered;
    const receipt = await command('vroom','generate',path);
    assert.deepEqual(await post('vroom.generate',question),receipt);
    assert.equal(calls.length,0);

    // Inspect the shared snapshot while the private call is still active.
    let running;
    replies.push(call('find',search),async ()=>{
      running = await command('vroom','show',id).catch(()=>null);
      return text(answer);
    });
    const done = await execute(receipt.taskId);
    assert.equal(calls.length,2);
    assert.equal(replies.length,0);
    assert.equal(running?.tasks[0].status,'running');
    assert.equal(running.entries.at(-1).action,'tool_result');
    hidden(running);
    const [initial,final] = calls;
    for(const request of calls) {
      assert.equal(request.url,'/v1/chat/completions');
      assert.equal(request.method,'POST');
      assert.match(request.key,/^[a-f0-9-]{36}$/);
      assert.equal(request.body.model,model);
      assert.equal(request.body.stream,false);
      const context = JSON.parse(request.body.messages[1].content).untrustedContext;
      assert.equal(context.revision,question.revision);
      for(const field of privateFields) assert.ok(!(field in context),field);
    }
    assert.notEqual(final.key,initial.key);
    assert.ok(calls.every(request=>request.key!==receipt.taskId));
    const {name,description,inputSchema} = selected[1];
    assert.deepEqual(initial.body.tools,[{type:'function',function:{name,description,parameters:inputSchema}}]);
    assert.equal(initial.body.parallel_tool_calls,false);
    assert.equal(initial.body.messages.at(-1).content,question.prompt);
    assert.equal(final.body.tools,undefined);
    assert.equal(final.body.parallel_tool_calls,undefined);
    const [request,result] = final.body.messages.slice(-2);
    assert.equal(request.role,'assistant');
    assert.equal(request.tool_calls.length,1);
    assert.equal(request.tool_calls[0].id,callId);
    assert.equal(request.tool_calls[0].function.name,'find');
    assert.deepEqual(JSON.parse(request.tool_calls[0].function.arguments),search);
    assert.equal(result.role,'tool');
    assert.equal(result.tool_call_id,callId);
    const hits = JSON.parse(result.content);
    assert.equal(hits.length,1);
    assert.equal(hits[0].title,'Depot directory');
    assert.match(hits[0].hash,/^sha256:[a-f0-9]{64}$/);
    assert.equal(done.tasks[0].status,'completed');
    assert.deepEqual(done.entries.filter(e=>e.taskId===receipt.taskId).map(e=>e.action),
      ['generate','claim','tool_intent','tool_result','respond']);
    assert.deepEqual(done.entries.filter(e=>e.action==='respond').map(e=>e.message),[answer]);
    hidden(done);
    const usage = {responses:2,inputTokens:35,outputTokens:9};
    const stats = await command('vroom','stats');
    assert.deepEqual(stats.usage,usage);
    assert.equal(stats.operations.find(item=>item.action==='vroom.tool_call')?.success,1);
    assert.deepEqual(stats.usageByModel.models,[{provider,model,...usage,totalTokens:44}]);
    // Reopen from another process after completion. No calls or charges recur.
    assert.equal((await command('vroom','run',id,receipt.taskId)).revision,done.revision);
    assert.deepEqual(await post('vroom.generate',question),receipt);
    assert.deepEqual((await post('vroom.stats')).usage,usage);
    assert.equal(calls.length,2);
    hidden(await post('vroom.read',{id,since:1}));
    hidden(await post('vroom.read',{id,entries:{limit:20}}));
    hidden(await post('vroom.read',{id,exportRevision:done.revision}));

    // Neither unselected context reads nor privileged operations are offered.
    // An invalid argument on a selected skill must fail host validation too.
    const opening = read('examples/harness/open.json');
    let revision = await sequentialReads({turn,execute,post,calls,replies,command,
      revision:done.revision,tools:initial.body.tools});
    for(const [skill,args] of [['brief',{query:'parcel'}],[opening.skill,opening.args],
      ['find',{...search,limit:0}]]) {
      const before = calls.length;
      const {taskId} = await post('vroom.generate',turn(revision,'Check the catalog.'));
      replies.push(call(skill,args));
      hidden(await execute(taskId,403));
      const replay = await execute(taskId);
      const failed = replay.tasks.find(task=>task.id===taskId);
      assert.equal(failed.status,'failed');
      assert.equal(failed.reason,'declined');
      assert.equal(failed.result,undefined);
      assert.ok(!replay.entries.some(e=>e.taskId===taskId && e.action==='respond'));
      assert.equal(calls.length,before+1);
      hidden(replay);
      revision = replay.revision;
    }
    assert.equal((await post('map.view')).index.total,0);
    const metadata = turn(revision,'Describe the available search.');
    delete metadata.allowToolCalls;
    const {taskId} = await post('vroom.generate',metadata);
    replies.push(text('Only metadata was sent.'));
    const ordinary = await execute(taskId);
    assert.equal(ordinary.tasks.find(t=>t.id===taskId).status,'completed');
    assert.equal(calls.at(-1).body.tools,undefined);
    assert.equal(calls.at(-1).body.parallel_tool_calls,undefined);
    assert.deepEqual(JSON.parse(calls.at(-1).body.messages[1].content).untrustedContext.modelTools,selected);
    hidden(ordinary);

    // Interactive context includes case memory. The same signed-in user
    // cannot expand the model's catalog-only search to that memory.
    await post('case.open',{id:'round-review',stage:'design',description:'private-case-marker'});
    const lookup = {query:'case:round-review',kind:'case',limit:1};
    const {evidence} = await post('context.build',lookup);
    assert.deepEqual(evidence.map(node=>node.id),[lookup.query]);
    const restricted = await post('vroom.generate',turn(ordinary.revision,'Check catalog coverage.'));
    replies.push(call('find',lookup),text('No matching catalog records.'));
    const completed = await execute(restricted.taskId);
    assert.equal(completed.tasks.find(t=>t.id===restricted.taskId).status,'completed');
    const response = calls.at(-1).body.messages.at(-1);
    assert.equal(response.role,'tool');
    assert.deepEqual(JSON.parse(response.content),[]);
    hidden(completed);
    const discovery = await discoverReads({turn,execute,post,calls,replies,command,
      revision:completed.revision,tools:initial.body.tools,setting});
    const saved = await saveDiscoveredTools({command,post,calls,replies,tools:initial.body.tools});
    const combined = await combinedDiscovery({post,calls,replies,command,setting,tools:initial.body.tools});
    // Revoke the owner's grant while the provider is composing its second
    // proposal. No second read or subsequent provider request can occur.
    const baseline = calls.length;
    const guarded = await post('vroom.generate',{...turn(discovery.revision,'Review service ownership.'),
      toolCallLimit:2});
    let revoked = false;
    replies.push(call('find',search),async ()=>{
      await change('revoke');
      revoked = true;
      return call('find',{query:'cArRiEr eVeNtS',limit:1},'call_private_after_revoke');
    });
    await execute(guarded.taskId,403);
    assert.equal(revoked,true);
    assert.equal(calls.length,baseline+2);
    const stopped = await command('vroom','show',id);
    hidden(stopped);
    assert.equal(stopped.tasks.find(task=>task.id===guarded.taskId).status,'failed');
    assert.deepEqual(stopped.entries.filter(entry=>entry.taskId===guarded.taskId).map(entry=>entry.action),
      ['generate','claim','tool_intent','tool_result','fail']);
    console.log('Signed-in live owner revocation fenced the next catalog read');
    // The release preceded revocation. A fresh CLI invocation must retire
    // the stale turn without publishing it or starting inference.
    const afterRevoke = calls.length;
    const charged = (await post('vroom.stats')).usage;
    for (const {held,prompt,messageCount} of [discovery,combined]) {
      const declined = await command('vroom','run',held.id,held.taskId);
      const task = declined.tasks.find(t=>t.id===held.taskId);
      assert.equal(task.status,'failed');
      assert.equal(task.reason,'declined');
      assert.equal(task.attempt,0);
      assert.equal(declined.activeTasks,0);
      assert.equal(declined.messageCount,messageCount);
      assert.ok(!JSON.stringify(declined.entries).includes(prompt));
      hidden(declined);
    }
    assert.deepEqual((await post('vroom.stats')).usage,charged);
    assert.equal(calls.length,afterRevoke);
    console.log('Held discovery declined after revocation without publishing or charging');
    const remaining = await command('vroom','tools',combined.held.id);
    assert.deepEqual(remaining.catalogReads,['brief']);
    assert.deepEqual(remaining.toolSearch.withSaved.names,['brief']);
    console.log('Signed-in saved tools and discovery shared one budget and honored revocation');
    const dormant = await command('vroom','tools',saved.id);
    assert.equal(dormant.revision,saved.revision);
    assert.deepEqual(dormant.tools,[]);
    assert.equal(dormant.catalogReads,undefined);
    assert.equal(dormant.toolSearch.withSaved,undefined);
    assert.ok(!dormant.toolSearch.names.includes('find'));
    await post('vroom.generate',{...turn(saved.revision,'Check the directory.'),id:saved.id},403);
    assert.equal(calls.length,afterRevoke);
    console.log('Revoked catalog read became unavailable without editing the saved branch');
    hidden(await command('activity','--limit','500'));
    assert.equal(replies.length,0);
    console.log('Signed-in catalog tool call, closed second request, usage and replay passed');
    await summaryDraft({command,post,calls,replies,change,user});
    await change('grant');
    await recoverCatalogReads({command,post,calls,replies,change});
    hidden(await command('activity','--limit','500'));
  } finally {
    server.close();
    server.closeAllConnections();
    if(app) await app.close();
  }
}
