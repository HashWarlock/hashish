import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { once } from 'node:events';
import { createInterface } from 'node:readline';

// Exercise the signed-in CLI and the real children it owns. Check every line,
// including transitions from another room while a command is outstanding.
async function supervise({cli,root,env,secrets,rooms,automatic=false}, run, eof=false) {
  const child = spawn(cli,['vroom','supervise','1',...(automatic?['recover']:[]),'--root',root],{env,timeout:45000});
  const closed = once(child,'close');
  let diagnostics = false, writeError = false;
  child.stderr.on('data', () => { diagnostics = true; });
  child.stdin.on('error', () => { writeError = true; });
  const lines = createInterface({input:child.stdout,crlfDelay:Infinity})[Symbol.asyncIterator]();
  const send = (kind,id) => child.stdin.write(JSON.stringify({kind,id}) + '\n');
  const next = async () => {
    const {value,done} = await lines.next();
    if (done) return;
    assert.ok(value.length < 512 && !secrets.test(value) && !value.includes(root));
    let event;
    try { event = JSON.parse(value); } catch { assert.fail('Malformed supervisor output'); }
    assert.ok(event && typeof event === 'object');
    const fields = Object.keys(event).sort().join(',');
    if (event.kind === 'ready') {
      assert.ok(fields === 'kind');
    } else if (event.kind === 'denied') {
      assert.ok(fields === 'id,kind' && rooms.includes(event.id));
    } else {
      assert.ok(fields === 'generation,holds,id,idle,kind,status' && event.kind === 'state');
      assert.ok(rooms.includes(event.id) && typeof event.idle === 'boolean');
      assert.ok(['starting','running','stopping','stopped','failed'].includes(event.status));
      assert.ok(Number.isSafeInteger(event.holds) && event.holds >= 0);
      assert.ok(Number.isSafeInteger(event.generation) && event.generation >= 0);
    }
    return event;
  };
  const state = async (kind,id,status,holds,idle) => {
    if (kind) send(kind,id);
    const timer = setTimeout(() => child.kill(),12000);
    try {
      for (;;) {
        const event = await next();
        assert.ok(event,'Supervisor exited while waiting for ' + status);
        if (event.kind === 'denied') {
          assert.ok(status === 'denied' && event.id === id,'Unexpected supervisor denial');
          return event;
        }
        assert.equal(event.kind,'state');
        if (event.id !== id) continue;
        assert.notEqual(status,'denied','Unauthorized hold returned a state');
        if (event.status === status && event.holds === holds &&
            (idle === undefined || event.idle === idle)) return event;
      }
    } finally { clearTimeout(timer); }
  };
  try {
    assert.equal((await next())?.kind,'ready');
    await run(state);
    if (eof) child.stdin.end();
    else send('shutdown');
    for (let event; (event = await next());) {
      assert.ok(event.kind === 'state' && ['stopping','stopped'].includes(event.status));
    }
    assert.deepEqual(await closed,[0,null]);
    assert.ok(!writeError && !diagnostics,'Unexpected supervisor pipe error or diagnostics');
  } finally {
    if (child.exitCode === null && child.signalCode === null) child.kill();
    await closed;
  }
}

export async function exerciseRoomSupervisor(cli,root,command,first,mapper,model,secrets,block) {
  const {id} = await command(first,'vroom','create','Supervised queue');
  const {id:other} = await command(first,'vroom','create','Separate supervised queue');
  const unknown = randomUUID();
  const options = {cli,root,env:first,secrets,rooms:[id,other,unknown]};
  const read = id => mapper.post('vroom.read',{id});
  const enqueue = async (id,prompt) => mapper.post('vroom.generate',{id,prompt,provider:'local_reply',
    revision:(await read(id)).revision,requestId:randomUUID()});
  const before = model.calls.length;
  await supervise(options,async state => {
    await state('hold',unknown,'denied');
    const start = await state('hold',id,'running',1,true);
    assert.ok(start.generation > 0);
    assert.equal((await state('hold',id,'running',2,true)).generation,start.generation);
    assert.equal((await state('release',id,'running',1,true)).generation,start.generation);

    // A queued turn in an unheld room must wait for its own worker.
    const waiting = await enqueue(other,'Review the second room.');
    const active = await enqueue(id,'Review the first room.');
    await state(null,id,'running',1,false);
    assert.equal((await state(null,id,'running',1,true)).generation,start.generation);
    assert.deepEqual((await read(id)).tasks.map(t=>t.status),['completed']);
    assert.deepEqual((await read(other)).tasks.map(t=>t.status),['pending']);
    assert.deepEqual(model.calls.slice(before).map(c=>c.key),[active.taskId]);
    const second = await state('hold',other,'running',1,true);
    assert.deepEqual((await read(other)).tasks.map(t=>t.status),['completed']);

    // A held room stays suspended until retry or release of the last hold.
    await state('stop',other,'stopped',1);
    await state('status',other,'stopped',1);
    const retry = await state('retry',other,'running',1,true);
    assert.ok(retry.generation > second.generation);
    await state('stop',other,'stopped',1);
    await state('release',other,'stopped',0);
    const resumed = await state('hold',other,'running',1,true);
    assert.ok(resumed.generation > retry.generation);

    // A competing child fails to acquire the first room. The owner's last
    // release starts its idle deadline. The other held room survives it.
    let lastTurn;
    await supervise(options,async contender => {
      const failed = await contender('hold',id,'failed',1);
      // The worker may be in its five-second poll backoff. A one-second
      // idle timeout must not strand a task queued before the last release.
      lastTurn = await enqueue(id,'Review the final handoff.');
      const released = performance.now();
      await state('release',id,'running',0,true);
      await state(null,id,'stopped',0);
      assert.ok(performance.now() - released >= 900,'Room stopped before its idle deadline');
      assert.deepEqual((await read(id)).tasks.map(t=>t.status),['completed','completed']);
      assert.equal((await state('status',other,'running',1,true)).generation,resumed.generation);
      assert.equal((await contender('status',id,'failed',1)).generation,failed.generation);
      assert.ok((await contender('retry',id,'running',1,true)).generation > failed.generation);
    },true);

    // Revocation affects an existing hold on the next scan. A fresh hold
    // must be denied, even though this supervisor already knows the room.
    try {
      block(true);
      await state(null,other,'failed',1);
      await state('hold',other,'denied');
    } finally { block(false); }
    await state('retry',other,'running',1,true);
    // Reacquire the lock released by the other supervisor on EOF.
    await state('hold',id,'running',1,true);
    // The optional timed runner must wait for a settled, authorized
    // replacement. The competing owner keeps the first generation out.
    await supervise({...options,automatic:true},async timed => {
      const failed = await timed('hold',id,'failed',1);
      const since = performance.now();
      await state('stop',id,'stopped',1);
      const recovered = await timed(null,id,'running',1,true);
      assert.ok(recovered.generation > failed.generation);
      assert.ok(performance.now()-since >= 850,'Retry ran before the backoff');
      await timed('stop',id,'stopped',1);
      await timed('status',id,'stopped',1);
    });
    assert.deepEqual(model.calls.slice(before).map(c=>c.key),[active.taskId,waiting.taskId,lastTurn.taskId]);
  });
}
