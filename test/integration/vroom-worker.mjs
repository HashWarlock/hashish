import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { once } from 'node:events';
import { createInterface } from 'node:readline';

const fatal = {kind:'fatal', error:{code:'unavailable',message:'Vroom worker unavailable'}};
const frame = command => JSON.stringify({'chord.workers':command}) + '\n';
const shutdown = frame({kind:'shutdown'});

// Real process, private test credentials, real queue. No shared worker
// status file, policy paths, tokens or provider output cross the pipe.
async function session({cli,root,env,id,secrets}, run, {seconds=15, exit=0}={}) {
  const child = spawn(cli, ['vroom','worker',id,String(seconds),'--root',root], {env, timeout:25000});
  const closed = once(child, 'close');
  let diagnostics = '', writeError;
  child.stderr.setEncoding('utf8').on('data', data => { diagnostics += data; });
  child.stdin.on('error', error => { writeError = error; });
  const lines = createInterface({input:child.stdout, crlfDelay:Infinity})[Symbol.asyncIterator]();
  const next = async () => {
    const {done,value} = await lines.next();
    assert.ok(!done, 'Worker stopped before reporting its state');
    assert.ok(!secrets.test(value) && !value.includes(id) && !value.includes(root));
    const envelope = JSON.parse(value);
    assert.deepEqual(Object.keys(envelope), ['chord.workers']);
    return envelope['chord.workers'];
  };
  const ready = async idle => {
    assert.deepEqual(await next(), {kind:'started'});
    assert.deepEqual(await next(), {kind:'ready',idle,runs:{},
      report:{plugins:{added:[],changed:[],removed:[]},failed:[],objects:[]}});
  };
  try {
    await run({next,ready,input:child.stdin});
    assert.equal((await lines.next()).done,true,'Unexpected additional worker output');
    assert.deepEqual(await closed,[exit,null], diagnostics);
    assert.ok(!writeError && !secrets.test(diagnostics) && !diagnostics.includes(root));
    if (exit) assert.match(diagnostics,/Vroom worker unavailable/);
    else assert.equal(diagnostics,'');
  } finally {
    if (child.exitCode === null && child.signalCode === null) child.kill();
    await closed;
  }
}

export { session as withRoomWorker };

export async function exerciseRoomWorker(cli,root,command,first,peer,mapper,model,secrets,block) {
  const create = title => command(first,'vroom','create',title);
  const {id} = await create('Managed worker');
  const {id:other} = await create('Independent queue');
  const options = {cli,root,env:first,id,secrets};
  const read = room => mapper.post('vroom.read',{id:room});
  const enqueue = async (room,prompt) => mapper.post('vroom.generate',{id:room,requestId:randomUUID(),
    provider:'local_reply',prompt,revision:(await read(room)).revision});
  const denied = async ({next}) => assert.deepEqual(await next(),fatal);
  await session({...options,id:randomUUID()},denied,{exit:1});
  await session(options,async ({ready,next,input}) => {
    await ready(true);
    await session(options,denied,{exit:1});
    input.write(frame({kind:'reload',scripts:[]}) + shutdown);
    assert.deepEqual(await next(),{kind:'idle',idle:false});
    assert.deepEqual(await next(),{kind:'reload_failed',runs:{},
      error:{message:'worker: plugins.load was never called'}});
    assert.deepEqual(await next(),{kind:'idle',idle:true});
  });
  await session(options,async ({ready,next,input}) => {
    await ready(true);
    input.write(frame({kind:'reload',scripts:[{source:'untrusted'}]}));
    await denied({next});
  },{exit:1});
  const before = model.calls.length;
  await enqueue(other,'Keep this in another queue.');
  const firstTask = await enqueue(id,'Finish the current claim.');
  const secondTask = await enqueue(id,'Resume after worker shutdown.');
  // A second principal sees the same product, but cannot run our tasks.
  await session({...options,env:peer},async ({ready,input}) => {
    await ready(true);
    input.end();
  });
  assert.equal(model.calls.length,before);
  await session(options,async ({ready,input}) => {
    // Request shutdown while the local provider still holds the response.
    model.next(async () => { input.write(shutdown); });
    await ready(false);
  });
  model.check();
  assert.deepEqual(model.calls.slice(before).map(c=>c.key),[firstTask.taskId]);
  assert.deepEqual((await read(id)).tasks.map(t=>t.status),['completed','pending']);
  assert.equal((await read(other)).tasks[0].status,'pending');
  await session(options,async ({ready,next}) => {
    await ready(false);
    assert.deepEqual(await next(),{kind:'idle',idle:true});
  },{seconds:1});
  assert.deepEqual(model.calls.slice(before).map(c=>c.key),[firstTask.taskId,secondTask.taskId]);
  assert.equal((await read(other)).tasks[0].status,'pending');
  // Start idle, then pick up new work before the final idle scan.
  await session(options,async ({ready,next,input}) => {
    await ready(true);
    await enqueue(id,'Pick up a new turn in this room.');
    assert.deepEqual(await next(),{kind:'idle',idle:false});
    assert.deepEqual(await next(),{kind:'idle',idle:true});
    input.write(shutdown.slice(0,9));
    input.write(shutdown.slice(9).replace('\n','\r\n'));
  });
  assert.ok((await read(id)).tasks.every(t=>t.status==='completed'));
  assert.equal((await read(other)).tasks[0].status,'pending');
  await session({...options,id:other},async ({ready,next,input}) => {
    await ready(false);
    assert.deepEqual(await next(),{kind:'idle',idle:true});
    input.end();
  });
  // An idle worker must recheck the reviewed policy before admitting more work.
  try {
    await session(options,async ({ready,next}) => {
      await ready(true);
      block(true);
      await denied({next});
    },{exit:1});
  } finally { block(false); }
  const {operations} = await command(first,'vroom','stats');
  const worker = operations.find(op=>op.action==='vroom.worker');
  assert.equal(worker.success,5);
  assert.equal(worker.failure,4);
  assert.ok(operations.some(op=>op.action==='vroom.scan' && op.success>0));
  assert.equal((await command(peer,'vroom','stats')).operations.find(op=>op.action==='vroom.worker').success,1);
}
