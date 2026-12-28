// Run real V adapters in separate signed-in CLI processes. A control point
// holds each loopback reply until the parent process has been terminated.
import assert from 'node:assert/strict';
import {isolatedKeyring} from './keyring.mjs';
import {execFile, spawn} from 'node:child_process';
import {createHash, randomUUID} from 'node:crypto';
import {once} from 'node:events';
import {basename, join} from 'node:path';
import {chmodSync, copyFileSync, cpSync, mkdirSync, readFileSync, writeFileSync} from 'node:fs';
import {createServer} from 'node:http';
import {setTimeout as delay} from 'node:timers/promises';
import {promisify, isDeepStrictEqual} from 'node:util';

const exec = promisify(execFile);
const load = path => JSON.parse(readFileSync(path, 'utf8'));
const { bindings } = load('hashish/internal/durable/testdata/pi-deferred.json');
const providers = ['lake', 'hill'];
const modelId = 'demo.wait';
const expected = (provider, available) =>
  bindings.find(row => row.provider === provider && row.modelId === modelId && row.available === available);
const name = provider => 'ext.model-' + provider;

export async function startPendingRecovery(t, {cli, home, session, user, peer, reviewer, secrets}) {
  const root = join(home, 'pending-recovery');
  cpSync('examples/dispatch', root, {recursive:true, filter:p=>basename(p)!=='.hashstack'});
  const dir = join(home, 'pending-workers');
  mkdirSync(dir, {mode:0o700});
  const first = {...session, HASHSTACK_AGENT:'mapper', HASHISH_EXTENSIONS_DIR:dir};
  const other = {...peer, HASHSTACK_AGENT:'mapper', HASHISH_EXTENSIONS_DIR:dir};
  // Only count object paths on this fixture's disposable Secret Service.
  // Never unlock, fetch or print a stored value.
  const countItems = async () => {
    const {stdout} = await exec('gdbus',['call','--session','--dest','org.freedesktop.secrets',
      '--object-path','/org/freedesktop/secrets','--method','org.freedesktop.Secret.Service.SearchItems','{}'],
      {env:first,timeout:5000});
    return (stdout.match(/\/org\/freedesktop\/secrets\/collection\//g) || []).length;
  };
  const baseline = await countItems();
  assert(baseline>0);
  const calls = [];
  const jobs = new Map();
  let hold;
  const server = createServer(async (req,res) => {
    req.setEncoding('utf8');
    let packet = '';
    for await (const part of req) packet += part;
    const {requestId:key,handle} = JSON.parse(packet);
    const [,worker,action] = req.url.split('/');
    calls.push({worker,action,key});
    if (!providers.map(name).includes(worker) || !/^[0-9a-f-]{36}$/.test(key)) {
      res.writeHead(400).end(); return;
    }
    if (action === 'start' && !jobs.has(key)) {
      const provider = providers.find(p=>name(p)===worker);
      const {api,expiresAt,data} = expected(provider,true);
      // Neither the job ID nor the exact conversion record can be recomputed
      // from the request UUID. Only the provider and keychain hold them.
      const token = {api,modelId,expiresAt,id:'private-job-'+randomUUID(),
        data:JSON.stringify({...data,nonce:'private-data-'+randomUUID()},null,1)};
      jobs.set(key,{worker,token,cancelled:false});
    }
    const job = jobs.get(key);
    if (job?.worker !== worker || !['start','poll','cancel'].includes(action)) {
      res.writeHead(409).end(); return;
    }
    if (action === 'start') {
      if (handle !== undefined) { res.writeHead(409).end(); return; }
      res.end(JSON.stringify(job.token)); return;
    }
    if (!isDeepStrictEqual(handle,job.token)) { res.writeHead(409).end(); return; }
    if (action === 'poll' && job.rotate) {
      job.rotate = false;
      job.token = {...job.token,id:'private-job-'+randomUUID(),
        data:JSON.stringify({...JSON.parse(job.token.data),nonce:'private-data-'+randomUUID()})};
      res.end(JSON.stringify(job.token)); return;
    }
    if (action === 'cancel') job.cancelled = true;
    if (hold?.action === action && hold.worker === worker) {
      const waiting = hold;
      hold = undefined;
      waiting.resolve(res);
    } else res.end('ok');
  });
  server.listen(0,'127.0.0.1');
  await once(server,'listening');
  t.after(()=>{server.closeAllConnections();server.close();});
  const image = join(dir,name('lake'));
  await exec('.tools/v/v',['-cc','gcc','-d','fixture_port='+server.address().port,
    '-o',image,'test/integration/fixtures/deferred'],{timeout:120000});
  chmodSync(image,0o700);
  copyFileSync(image,join(dir,name('hill')));
  const digest = 'sha256:'+createHash('sha256').update(readFileSync(image)).digest('hex');
  const policy = load('examples/harness/dispatch.json');
  const extra = load('examples/vroom/deferred-model.json');
  const template = extra.extensions['ext.model-wait'];
  policy.extensions = {};
  for (const who of [user,reviewer]) policy.principals[who] = {agents:['mapper'],workflowOnly:false,audit:false};
  policy.skills.vroom_generate = extra.skills.vroom_generate;
  policy.productManagement.push('vroom.generate');
  policy.tools.push('vroom.generate');
  policy.toolchains.push('extension-v1');
  policy.agents.mapper.push('vroom_generate');
  for (const provider of providers) {
    const worker = name(provider);
    policy.extensions[worker] = {...template,digest,deferredApi:expected(provider,true).api,input:{...template.input,modelId:'string'},modelIds:[modelId,'demo.backup']};
    policy.skills[provider] = {description:'Review deferred work.',steps:[worker]};
    policy.tools.push(worker);
    policy.agents.mapper.push(provider);
  }
  const file = join(root,'harness.json');
  const save = (path,data) => writeFileSync(path,JSON.stringify(data),{mode:0o600});
  const command = async (env,...args) => {
    const {stdout,stderr} = await exec(cli,[...args,'--root',root],{env,timeout:18000});
    assert.doesNotMatch(stdout+stderr,secrets);
    assert.doesNotMatch(stdout+stderr,/providerTicket|private-job-|private-data-/);
    return JSON.parse(stdout);
  };
  const use = async policy => {
    save(file,policy);
    first.HASHSTACK_POLICY_SHA256 = other.HASHSTACK_POLICY_SHA256 = (await command(first,'review')).approvalDigest;
  };
  await use(policy);
  const run = (...args)=>command(first,'vroom',...args);
  const show = id=>run('show',id);
  const request = join(root,'turn.json');
  const submit = async provider => {
    const {id} = await run('create','Pending review');
    const taskId = randomUUID();
    save(request,{id,revision:1,requestId:taskId,provider,modelId,prompt:'Check the release.'});
    await run('generate',request);
    const turn = await run('run',id,taskId);
    assert.equal(turn.tasks[0].deferred.count,0);
    const {key,worker,action} = calls.at(-1);
    assert.equal(action,'start');
    assert.equal(worker,name(provider));
    assert.notEqual(taskId,key);
    return {id,taskId,key,provider};
  };
  const holdReply = async (job,action,args) => {
    const latch = Promise.withResolvers();
    hold = {...latch,worker:name(job.provider),action};
    const child = spawn(cli,['vroom',...args,'--root',root],{env:first,timeout:20000});
    let diagnostics = '';
    for (const out of [child.stdout,child.stderr]) out.on('data',s=>diagnostics+=s);
    const done = once(child,'close');
    const response = await Promise.race([latch.promise,done.then(()=>{
      assert.doesNotMatch(diagnostics,secrets);
      assert.doesNotMatch(diagnostics,/providerTicket|private-job-|private-data-/);
      throw Error('Adapter exited before '+action+' reached the fixture');
    })]);
    assert.equal(calls.at(-1).key,job.key);
    return async kill => {
      if (kill) child.kill('SIGKILL');
      else response.end('ok');
      const [code,signal] = await done;
      if (kill) {
        response.end('ok');
        assert.equal(signal,'SIGKILL');
      } else assert.equal(code,1);
      assert.doesNotMatch(diagnostics,secrets);
      assert.doesNotMatch(diagnostics,/providerTicket|private-job-|private-data-/);
      assert(!diagnostics.includes(job.key));
    };
  };

  // A separate poll is already in flight when the user aborts. The adapter
  // accepts the cancel but the parent dies before it can read the receipt.
  const stopped = await submit('lake');
  assert.equal(await countItems(),baseline+1);
  const late = await holdReply(stopped,'poll',['run',stopped.id,stopped.taskId]);
  const abort = {id:stopped.id,taskId:stopped.taskId,revision:(await show(stopped.id)).revision,
    requestId:randomUUID(),action:'abort'};
  save(request,abort);
  const interrupt = await holdReply(stopped,'cancel',['write',request]);
  await interrupt(true);
  await late(false);
  assert(jobs.get(stopped.key).cancelled);
  const closed = await show(stopped.id);
  assert.equal(closed.tasks[0].status,'aborted');
  assert.equal(closed.messageCount,1);
  assert.equal(closed.activeTasks,0);
  assert.equal((await run('write',request)).revision,closed.revision);
  assert.equal((await run('drain')).selected,0);

  const pending = [];
  for (const provider of providers) {
    const job = await submit(provider);
    const end = await holdReply(job,'poll',['run',job.id,job.taskId]);
    await end(true);
    const room = await show(job.id);
    assert.equal(room.tasks[0].status,'running');
    pending.push({...job,until:room.tasks[0].leaseUntil,revision:room.revision});
  }
  assert.equal(await countItems(),baseline+3);
  // Other signed-in checks can run while the real 90-second leases expire.
  return async () => {
    await delay(Math.max(0,Math.max(...pending.map(job=>job.until))-Date.now()+10));
    const before = calls.length;
    assert.equal((await command(other,'vroom','drain')).selected,0);
    for (const job of pending) {
      // The other provider still offers demo.wait. As in Pi, no worker may
      // receive this handle. Vroom also preserves the original retry budget.
      const changed = structuredClone(policy);
      changed.extensions[name(job.provider)].modelIds = ['demo.backup'];
      await use(changed);
      assert.equal((await run('drain')).selected,0);
      await assert.rejects(run('run',job.id,job.taskId),e=>e.code===1 && !e.stdout);
      assert.equal((await show(job.id)).revision,job.revision);
      const unavailable = expected(job.provider,false);
      assert.equal(unavailable.reason,'no_model');
      assert.equal(calls.length-before,unavailable.fetches);
    }
    assert.equal(calls.length,before);
    await use(policy);
    const report = await run('drain');
    assert.deepEqual(report,{selected:3,completed:0,failed:0,deferred:2,cancelled:1});
    const retries = [];
    for (const job of pending) {
      const {tasks:[task]} = await show(job.id);
      assert.equal(task.retry.reason,'interrupted');
      retries.push(task.retry.at);
    }
    assert.deepEqual(await show(stopped.id),closed);
    assert.equal(calls.length,before+1);
    assert.deepEqual(calls.filter(x=>x.key===stopped.key).map(x=>x.action),['start','poll','cancel','cancel']);
    await delay(Math.max(0,Math.max(...retries)-Date.now()+10));
    assert.deepEqual(await run('drain'),{selected:2,completed:2,failed:0});
    for (const job of pending) {
      const room = await show(job.id);
      const [task] = room.tasks;
      const resumed = expected(job.provider,true);
      assert.equal(task.attempt,resumed.attempt);
      assert.equal(task.status,resumed.status);
      assert.equal(task.result.model,resumed.modelId);
      assert.equal(calls.slice(before).filter(x=>x.key===job.key && x.action==='poll').length,resumed.fetches);
      assert.equal(task.provider,job.provider);
      assert.equal(room.entries.filter(e=>e.role==='assistant').length,1);
      assert.deepEqual(calls.filter(x=>x.key===job.key).map(x=>x.action),['start','poll','poll']);
      // Show decorates the durable snapshot for the current reader. Replay
      // must retain the original provider, even if a different one is suggested.
      const {suggestedModel,suggestionSource,...committed} = room;
      assert.equal(suggestionSource,'catalog');
      assert.deepEqual(suggestedModel,{provider:'lake',modelId});
      assert.deepEqual(await run('run',job.id,job.taskId),committed);
      assert.deepEqual(await show(job.id),room);
    }
    const stats = await run('stats');
    assert.deepEqual(stats.usage,{responses:2,inputTokens:20,outputTokens:6});
    assert.equal(stats.operations.find(row=>row.action==='vroom.reconcile').success,1);
    assert.equal((await run('drain')).selected,0);
    assert.equal(calls.length,before+3);
    for (const job of [stopped,...pending]) {
      const reports = JSON.stringify([await show(job.id),await run('tasks',job.id),stats]);
      assert(!reports.includes(job.key));
      assert(!readFileSync(join(root,'.hashstack/audit.sqlite'),'latin1').includes(job.key));
    }
    assert.equal(await countItems(),baseline);
    // A replacement has a new token and distinct conversion record. Only
    // the new slot remains live after the waiting checkpoint advances.
    const rotated = await submit('hill');
    const queued = await show(rotated.id);
    const exported = await exec(cli,['vroom','export',rotated.id,String(queued.revision),'--root',root],{env:first});
    assert.match(exported.stdout,/Check the release/);
    assert.doesNotMatch(exported.stdout+exported.stderr,/private-job-|private-data-|providerTicket|providerRequestId/);
    assert(!exported.stdout.includes(rotated.key));
    // Same user, policy, product and worker, but a different OS keystore.
    // The missing secret must stop before counting a poll or opening a pipe.
    const anotherHome = join(home,'other-keystore');
    mkdirSync(anotherHome,{mode:0o700});
    const elsewhere = {...first,HOME:anotherHome,...await isolatedKeyring(t,anotherHome)};
    assert.equal((await command(elsewhere,'login')).user,user);
    const beforeMissing = calls.length;
    await assert.rejects(command(elsewhere,'vroom','run',rotated.id,rotated.taskId),e=>e.code===1 && !e.stdout);
    assert.equal(calls.length,beforeMissing);
    assert.deepEqual(await show(rotated.id),queued);
    jobs.get(rotated.key).rotate = true;
    const waiting = await run('run',rotated.id,rotated.taskId);
    assert.equal(waiting.tasks[0].deferred.count,1);
    assert.equal(await countItems(),baseline+1);
    assert.equal((await run('run',rotated.id,rotated.taskId)).tasks[0].status,'completed');
    assert.equal(await countItems(),baseline);
    assert.deepEqual(calls.filter(x=>x.key===rotated.key).map(x=>x.action),['start','poll','poll']);
    for (const db of ['vroom.sqlite','audit.sqlite']) {
      const bytes = readFileSync(join(root,'.hashstack',db),'latin1');
      assert(!bytes.includes('private-job-') && !bytes.includes('private-data-'));
    }
    console.log('Private API, provider job IDs, expiry and exact conversion records matched on both adapters');
    console.log('Vroom recovered two interrupted provider polls and one lost cancellation acknowledgement');
  };
}
