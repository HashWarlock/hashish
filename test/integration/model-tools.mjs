import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { createHash, randomUUID } from 'node:crypto';
import { once } from 'node:events';
import { chmodSync, cpSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { createServer } from 'node:http';
import { basename, join } from 'node:path';
import { promisify } from 'node:util';

const run = promisify(execFile);
const read = path => JSON.parse(readFileSync(path,'utf8'));
const model = 'qwen3:0.6b';
const provider = 'local_reply';
const callId = 'call_private_01';
const search = {query:'dEpOt dIrEcToRy',limit:1};
const answer = 'The catalog lists a directory service.';

function call(name,args) {
  return {
    model, usage:{prompt_tokens:11,completion_tokens:2},
    choices:[{finish_reason:'tool_calls',message:{role:'assistant',content:null,
      tool_calls:[{type:'function',id:callId,function:{name,arguments:JSON.stringify(args)}}]}}]
  };
}

function text(content) {
  return {model,usage:{prompt_tokens:24,completion_tokens:7},
    choices:[{finish_reason:'stop',message:{role:'assistant',content}}]};
}

// Compile the nonstreaming worker against a separate loopback endpoint.
// The streaming tests retain their original worker, policy and usage.
export async function exerciseModelTools({cli,home,session,user,secrets,start}) {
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
    const payload = JSON.stringify(next ?? {error:'Unexpected request'});
    res.writeHead(next ? 200 : 500,{'content-type':'application/json','content-length':Buffer.byteLength(payload)});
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
    manifest.maxToolCalls = 1;
    writeFileSync(file,JSON.stringify(policy));
    env.HASHSTACK_POLICY_SHA256 = plainApproval;
    await assert.rejects(command('skills'),denied);
    env.HASHSTACK_POLICY_SHA256 = (await command('review')).approvalDigest;
    assert.notEqual(env.HASHSTACK_POLICY_SHA256,plainApproval);
    const {id} = await command('vroom','create','Catalog lookup');
    app = await start(env,root);
    const {post} = app;
    const load = (revision,query)=>post('vroom.write',
      {id,revision,requestId:randomUUID(),action:'tool_search',query,limit:1});
    const turn = (revision,prompt)=>({id,revision,requestId:randomUUID(),provider,prompt,
      includeTools:true,allowToolCalls:true});
    const execute = (taskId,code=200)=>post('vroom.run',{id,taskId},code);
    const hidden = value=>assert.doesNotMatch(JSON.stringify(value),
      /call_private_01|dEpOt dIrEcToRy|Depot directory|case:round-review|private-case-marker|"find"|"tool_calls"|"toolResult"|"modelTools"|"toolRequestId"|"toolIntent"|"toolOutputDigest"/);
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
      {toolMode:'read'},{maxToolCalls:1},{toolResult:{}},{modelTools:selected}]) {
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
      for(const field of ['toolMode','modelTools','toolResult']) assert.ok(!(field in context));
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
    let revision = done.revision;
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
    hidden(await command('activity','--limit','500'));
    assert.equal(replies.length,0);
    console.log('Signed-in catalog tool call, closed second request, usage and replay passed');
  } finally {
    server.close();
    server.closeAllConnections();
    if(app) await app.close();
  }
}
