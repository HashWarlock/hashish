import assert from 'node:assert/strict';
import { execFile, spawn } from 'node:child_process';
import { createHash, randomUUID } from 'node:crypto';
import { once } from 'node:events';
import { chmodSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { createServer } from 'node:http';
import { join } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import { promisify } from 'node:util';

const run = promisify(execFile);
const answer = 'Parcel Support owns the missed handoff. Confirm the cutoff with the Delivery team.';

// Drive the real V worker through a deterministic local HTTP server. No
// provider keys, external service or model weights are involved.
export async function modelFixture(home, policy, first, streaming = false) {
  const calls = [];
  let intercept, afterPrefix, fixtureError;
  const server = createServer(async (req,res) => {
    let raw = '';
    for await (const part of req) raw += part;
    const body = JSON.parse(raw);
    calls.push({ path:req.url, method:req.method, key:req.headers['idempotency-key'], body });
    const next = intercept;
    intercept = undefined;
    if (next) {
      try { await next(); }
      catch (e) { fixtureError = e; res.writeHead(500); res.end(); return; }
    }
    const prompt = body.messages.at(-1).content;
    const content = prompt === 'Decline this response' ? 'Bearer abcdefghijklmnopqrstuvwxyz0123456789' : answer;
    const model = 'qwen3:0.6b', usage = {prompt_tokens:103,completion_tokens:17};
    const attempt = calls.filter(c => c.key === req.headers['idempotency-key']).length;
    const status = prompt === 'Retry a model turn' && attempt === 1 ? 503 : 200;
    if (streaming && status === 200) {
      const hold = afterPrefix;
      afterPrefix = undefined;
      const event = data => 'data: ' + JSON.stringify({model,...data}) + '\n\n';
      const part = (delta,finish_reason = null) => event({choices:[{index:0,delta,finish_reason}]});
      const cut = content === answer ? content.indexOf(' ', 10) : content.length - 1;
      res.writeHead(200, {'content-type':'text/event-stream'});
      res.write(part({role:'assistant',content:content.slice(0,cut)}));
      // The browser/CLI must see a durable prefix before the provider
      // sends any additional text, the usage report or the stop marker.
      if (hold) {
        try { await hold(content.slice(0,cut)); }
        catch (e) { fixtureError = e; res.end(); return; }
      }
      if (['Revoke during inference','Decline this response'].includes(prompt)) await delay(450);
      res.write(part({content:content.slice(cut)}));
      if (prompt.startsWith('Cancel during ')) await delay(450);
      res.end(part({},'stop') +
        event({choices:[],usage}) + 'data: [DONE]\n\n');
      return;
    }
    const payload = JSON.stringify({ model, choices:[{finish_reason:'stop',message:{role:'assistant',content}}], usage });
    res.writeHead(status,
      {'content-type':'application/json','content-length':Buffer.byteLength(payload)});
    res.end(payload);
  });
  server.listen(0,'127.0.0.1');
  await once(server,'listening');
  try {
    const dir = join(home,'model-workers');
    mkdirSync(dir,{mode:0o700});
    const worker = join(dir,'ext.model-local');
    await run('.tools/v/v',['-cc','gcc',...(streaming ? ['-d','local_model_stream'] : []),'-d','local_model_port=' + server.address().port,
      '-o',worker,'examples/extensions/local-model'],{timeout:120000});
    chmodSync(worker,0o700);
    const fragment = JSON.parse(readFileSync('examples/vroom/model.json','utf8'));
    fragment.extensions['ext.model-local'].digest = 'sha256:' + createHash('sha256').update(readFileSync(worker)).digest('hex');
    policy.extensions = fragment.extensions;
    Object.assign(policy.skills,fragment.skills);
    for (const key of ['tools','productManagement','toolchains']) policy[key].push(...fragment[key]);
    policy.agents.mapper.push(...fragment.agents.mapper);
    first.HASHISH_EXTENSIONS_DIR = dir;
    return { calls, streaming, afterPrefix(fn) { afterPrefix=fn; }, next(fn) { intercept=fn; }, check() { if (fixtureError) throw fixtureError; },
      close() { server.close(); server.closeAllConnections(); } };
  } catch (e) { server.close(); throw e; }
}

export async function exerciseGeneration(cli, root, command, first, peer, mapper, curator, fixture, file, policy, user) {
  const { calls } = fixture;
  const start = calls.length;
  const before = (await command(first,'vroom','stats')).usage;
  const product = (await mapper.post('map.view')).products[0];
  assert.deepEqual(product.providers.map(p => p.name), ['local_reply']);
  assert.ok(product.permissions.includes('vroom.generate'));
  assert.equal((await curator.post('map.view')).products[0].providers, undefined);
  const { id } = await command(first,'vroom','create','Product owner handoff');
  const read = () => mapper.post('vroom.read',{id});
  const turn = (revision, prompt) => ({id,revision,requestId:randomUUID(),provider:'local_reply',prompt});
  const input = turn(1,'Who owns our new dispatch handoff?');
  const submit = args => mapper.post('vroom.generate',args);
  const execute = (taskId, code=200) => mapper.post('vroom.run',{id,taskId},code);
  await curator.post('vroom.generate',input,403);
  for (const bad of [{provider:'brief'},{provider:'unapproved'},{model:'other'},{role:'assistant'},
      {prompt:'  '},{prompt:'GH_TOKEN=synthetic'},{prompt:'mongodb://demo:example@db.invalid'},
      {context:{}},{revision:0},{actor:'mapper'}]) {
    await mapper.post('vroom.generate',{...input,...bad},403);
  }
  const path = join(root,'generation.json');
  writeFileSync(path,JSON.stringify(input));
  const ack = await command(first,'vroom','generate',path);
  assert.equal(ack.taskId,input.requestId);
  assert.deepEqual(await submit(input),ack);
  assert.equal(calls.length,start);
  await curator.post('vroom.run',{id,taskId:ack.taskId},403);
  assert.equal((await command(peer,'vroom','drain')).selected,0);
  // A later append must never silently enter a previously submitted turn.
  const later = 'This text belongs to the next turn.';
  await curator.post('vroom.write',{id,action:'message',revision:2,requestId:randomUUID(),message:later});
  assert.deepEqual(await command(first,'vroom','drain'),{selected:1,completed:1,failed:0});
  assert.equal(calls.length,start+1);
  const request = calls.at(-1);
  assert.equal(request.path,'/v1/chat/completions');
  assert.equal(request.method,'POST');
  assert.equal(request.key,input.requestId);
  assert.equal(request.body.model,'qwen3:0.6b');
  assert.equal(request.body.stream,fixture.streaming);
  if (fixture.streaming) assert.deepEqual(request.body.stream_options,{include_usage:true});
  assert.equal(request.body.messages.at(-1).content,input.prompt);
  const frame = JSON.parse(request.body.messages[1].content).untrustedContext;
  assert.equal(frame.revision,1);
  assert.ok(frame.evidence.some(e => e.id==='product:dispatch'));
  assert.ok(!JSON.stringify(request).includes(later));
  const room = await execute(ack.taskId);
  assert.equal(calls.length,start+1);
  assert.equal(room.tasks[0].status,'completed');
  assert.equal(room.tasks[0].result.outputTokens,17);
  assert.equal(room.entries.at(-1).action,'respond');
  assert.equal(room.entries.at(-1).message,answer);
  assert.equal(room.tasks[0].lease,undefined);
  const search = await curator.post('vroom.read',{id,query:'handoff'});
  assert.deepEqual(search.hits.map(h=>[h.role,h.snippet]).sort(),[
    ['assistant',answer],['user',input.prompt]
  ]);
  assert.equal(search.indexedThrough,room.revision);
  assert.equal(calls.length,start+1);
  const packet = await mapper.post('vroom.context',{id,revision:room.revision});
  assert.deepEqual(packet.entries.map(e=>e.role),['user','user','assistant']);
  assert.ok(packet.entries.every(e=>e.trust==='untrusted'));
  const retry = await submit(turn(room.revision,'Retry a model turn'));
  await execute(retry.taskId,403);
  assert.equal((await read()).tasks.at(-1).status,'pending');
  const resumed = await execute(retry.taskId);
  assert.equal(resumed.tasks.at(-1).attempt,2);
  assert.equal(resumed.tasks.at(-1).status,'completed');
  assert.deepEqual(calls.slice(-2).map(c=>c.key),[retry.taskId,retry.taskId]);
  assert.ok(calls.at(-1).body.messages.some(m=>m.role==='assistant'&&m.content.includes(answer)));
  // Real foreground scheduler picks up new work with its own identity checks.
  const scheduled = await submit(turn(resumed.revision,'Continue after the client closes'));
  const worker = spawn(cli,['vroom','worker','--root',root],{env:first,timeout:20000});
  const finished = once(worker,'close');
  try {
    for (let i=0;i<20;i++) {
      if ((await read()).tasks.at(-1).status==='completed') break;
      await new Promise(done=>setTimeout(done,150));
    }
    assert.equal((await read()).tasks.at(-1).status,'completed');
    assert.equal(calls.at(-1).key,scheduled.taskId);
  } finally { worker.kill(); await finished; }

  // Cancel while the provider holds the response. A stale completion must
  // never appear in the product transcript, even when the process succeeds.
  const cancel = await submit(turn((await read()).revision,'Cancel during inference'));
  const cancelRunning = async prefix => {
    let value = await command(first,'vroom','show',id);
    if (prefix) {
      for (let i=0; i<20 && !value.tasks.at(-1).preview; i++) {
        await delay(60);
        value = await command(first,'vroom','show',id);
      }
      assert.deepEqual(value.tasks.at(-1).preview,{model:'qwen3:0.6b',text:prefix});
      assert.equal(value.tasks.at(-1).status, 'running');
      assert.equal(value.entries.at(-1).action, 'preview');
      assert.equal(value.entries.at(-1).message, undefined);
      assert.equal(value.tasks.at(-1).lease, undefined);
    }
    writeFileSync(path,JSON.stringify({action:'abort',taskId:cancel.taskId,id,
      revision:prefix ? value.revision - 1 : value.revision,requestId:randomUUID()}));
    await command(first,'vroom','write',path);
  };
  if (fixture.streaming) fixture.afterPrefix(cancelRunning);
  else fixture.next(cancelRunning);
  await execute(cancel.taskId,403);
  fixture.check();
  const cancelled = await read();
  assert.equal(cancelled.tasks.at(-1).status,'aborted');
  assert.equal(cancelled.tasks.at(-1).preview,undefined);
  if (fixture.streaming) {
    assert.equal(cancelled.entries.at(-1).interrupted.text,'Parcel Support');
    const nextPacket = await mapper.post('vroom.context',{id,revision:cancelled.revision});
    assert.ok(!nextPacket.entries.some(e=>e.message==='Parcel Support'));
    const hits = (await curator.post('vroom.read',{id,query:'Parcel'})).hits;
    assert.equal(hits.filter(hit=>hit.role==='assistant').length,3);
  }
  const revoke = await submit(turn((await read()).revision,'Revoke during inference'));
  fixture.next(async () => {
    const changed = structuredClone(policy);
    changed.principals[user].workflowOnly = true;
    writeFileSync(file,JSON.stringify(changed));
  });
  try { await execute(revoke.taskId,403); }
  finally { writeFileSync(file,JSON.stringify(policy)); }
  fixture.check();
  const after = await read();
  assert.equal(after.tasks.at(-1).status,'failed');
  assert.ok(!after.entries.some(e=>e.taskId===revoke.taskId && (e.action==='preview' || e.interrupted)));
  assert.equal(after.entries.filter(e=>e.action==='respond').length,3);
  const rejected = await submit(turn(after.revision,'Decline this response'));
  await execute(rejected.taskId,403);
  const withheld = await read();
  assert.equal(withheld.tasks.at(-1).status,'failed');
  assert.equal(withheld.tasks.at(-1).attempt,1);
  assert.ok(!JSON.stringify(withheld).includes('abcdefghijklmnopqrstuvwxyz'));
  assert.deepEqual((await mapper.post('vroom.read',{query:'abcdefghijklmnopqrstuvwxyz0123456789'})).hits,[]);
  const stats = await command(first,'vroom','stats');
  assert.deepEqual(stats.usage, {responses:before.responses+3, inputTokens:before.inputTokens+309,
    outputTokens:before.outputTokens+51});
  assert.deepEqual((await command(peer,'vroom','stats')).usage, {responses:0,inputTokens:0,outputTokens:0});
  const inference = stats.operations.find(op=>op.action==='vroom.inference');
  // The 503 is retryable. Revocation denies publication. Cancellation
  // and secret rejection can race the last timed preview or final reply.
  assert.ok(inference.success>=3 && inference.failure>=1 && inference.denied>=1);
  assert.ok(inference.failure + inference.denied >= 4);
  if (fixture.streaming) {
    const progress = stats.operations.find(op=>op.action==='vroom.preview');
    assert.ok(progress.success>=1 && progress.denied>=1 && progress.failure>=1);
    assert.equal(progress.completed,progress.success + progress.failure + progress.denied);
    assert.ok(progress.p99Ms>=progress.p50Ms);
    assert.ok(!(await command(peer,'vroom','stats')).operations.some(op=>op.action==='vroom.preview'));
  }
  const audit = readFileSync(join(root,'.hashstack/audit.sqlite'),'latin1');
  assert.ok(!audit.includes(input.prompt) && !audit.includes(answer));
}
