// A real loopback HTTP relay backed by separate signed-in product processes.
// Keep map and link keys out of assertion messages, diagnostic text and URLs.
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { execFile } from 'node:child_process';
import { resolve } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';

function client(app, secrets) {
  const url = new URL(app.href);
  const secret = url.hash.substring(1);
  let key, sequence = 0;
  const received = [];
  async function step(frames, status = 200, override = {}) {
    const response = await fetch(url.origin + '/link', {
      method:'POST', redirect:'error', signal:AbortSignal.timeout(15000),
      headers:{origin:url.origin,'x-hashish-map':secret,'content-type':'application/json',
        ...(key ? {'x-hashish-link':key} : {}), ...override.headers},
      body:JSON.stringify({sequence:override.sequence ?? sequence,frames})
    });
    const text = await response.text();
    assert.equal(response.status, status, 'Unexpected link status');
    assert.ok(!text.includes(secret) && (!key || !text.includes(key)) && !secrets.test(text));
    assert.equal(response.headers.get('cache-control'),'no-store');
    const result = JSON.parse(text);
    if (status !== 200) {
      assert.deepEqual(Object.keys(result),['error']);
      return;
    }
    assert.equal(result.next,++sequence);
    if (!key) {
      assert.ok(/^[a-f0-9]{64}$/.test(result.link));
      key = result.link;
      assert.equal(result.frames[0][0],'h');
      assert.equal(result.frames[0][1],5);
      assert.equal(result.frames[0][3],8);
    }
    for (const frame of result.frames) {
      if (frame[0] !== 'p') received.push(frame);
    }
    if (result.frames.some(f => f[0] === 'p')) await step([['P']]);
    return result.closed;
  }
  async function until(find) {
    const started = performance.now();
    while (!received.some(find)) {
      if (performance.now()-started > 12000) throw Error('Vroom link timed out');
      await delay(60);
      await step([]);
    }
    return received.find(find);
  }
  return {step,until,received,key:()=>key,origin:url.origin};
}

export async function exerciseRemote({start,command,first,peer,mapper,curator,secrets,block}) {
  const id = randomUUID();
  const write = (revision, data) => curator.post('vroom.write',
    {id,requestId:randomUUID(),revision,...data});
  await write(0,{action:'create',title:'Remote review'});
  const greeting = (since = 0) => [['h',5,randomUUID(),1],
    ['H',1,'hashish.vroom.watch',2,'1f2270ae50d2c9df',[0,{since}],['hashish',{product:'dispatch',room:id}]]];
  await client(mapper,secrets).step(greeting(),404);
  const a = await start({...first,HASHISH_VROOM_LINKS:'1'});
  const b = await start({...peer,HASHISH_VROOM_LINKS:'1',HASHISH_VROOM_WORKERS:'1'});
  try {
    const left = client(a,secrets), right = client(a,secrets), other = client(b,secrets);
    const init = greeting();
    await left.step(init,403,{headers:{origin:other.origin}});
    await left.step(init,403,{headers:{'x-hashish-map':new URL(b.href).hash.slice(1)}});
    await left.step([init[0],['@',2,init[1]]],403);
    await left.step([init[0],[...init[1],{kind:'owner'}]],403);
    await left.step([init[0],[...init[1].slice(0,6),['hashish',{product:'absent',room:id}]]],403);
    const startAt = performance.now();
    for (const link of [left,right,other]) await link.step(greeting());
    assert.ok(new Set([left.key(),right.key(),other.key()]).size === 3);
    for (const link of [left,right,other]) {
      const firstPage = await link.until(f=>f[0] === 'b');
      const page = firstPage[1][0][2][0][1][1];
      assert.equal(page.id,id);
      assert.equal(page.product,'dispatch');
      assert.equal(page.revision,1);
      assert.ok(JSON.stringify(page).includes('Remote review'));
    }
    const connectedMs = performance.now()-startAt;
    await left.step([['a']],403,{headers:{'x-hashish-link':other.key()}});
    await left.step([['a']],403,{sequence:0});
    await left.step([['a']],403,{headers:{origin:other.origin}});
    await write(1,{action:'message',message:'Release evidence'});
    const callStart = performance.now();
    const calls = Array.from({length:8},(_,index)=>['c',index+1,1,0]);
    await left.step([...calls,['x',2],['x',1]]);
    await left.until(f=>f[0]==='r' && f[1]===8);
    const callsMs = performance.now()-callStart;
    // Read through a fresh CLI after the two separate writers have finished.
    const events = (await command(first,'activity','--limit','500')).events;
    const trace = events.find(e=>e.action==='chord.call' && e.trace.endsWith(':8'))?.trace;
    assert.match(trace,/^watch:[0-9a-f-]{36}:8$/);
    const select = async account => (await command(account,'activity','--trace',trace)).events.reverse();
    const spans = await select(first);
    assert.deepEqual(spans.map(e=>[e.action,e.outcome]),[
      ['chord.call','started'],['chord.method','started'],
      ['chord.method','success'],['chord.call','success']
    ]);
    assert.ok(spans.every(e=>e.trace===trace && e.user===spans[0].user && e.agent==='mapper'));
    for (const e of spans) {
      const child = e.action==='chord.method';
      assert.equal(e.spanId,child ? trace.replace('watch:','method:') : trace);
      assert.equal(e.parentId,child ? spans[0].spanId : undefined);
    }
    assert.deepEqual(await select(peer),[]);
    assert.ok(![left.key(),right.key(),id,'Release evidence'].some(v=>JSON.stringify(spans).includes(v)));
    assert.ok(!JSON.stringify(left.received).includes(trace));
    assert.ok(!events.some(e=>e.trace===trace.slice(0,-1)+'2'));
    console.log('Vroom trace verified across relay and product with private activity');
    assert.deepEqual(left.received.filter(f=>f[0]==='r'),
      [3,4,5,6,7,8].map(n=>['r',n,[0,2]]));
    assert.ok(!left.received.some(f=>f[0]==='s'));
    await left.step([['a']]);
    const update = await left.until(f=>f[0]==='s');
    assert.ok(JSON.stringify(update).includes('Release evidence'));
    assert.equal(await left.step([['R',1]]),true);
    await left.step([],403);
    await right.step([['a']]);
    await right.until(f=>f[0]==='s');
    await right.step([['a']]);
    await other.step([['R',1]]);
    for (const account of [mapper,curator]) {
      const stats = await account.post('vroom.stats');
      for (const action of ['vroom.link','vroom.route']) {
        assert.ok(stats.operations.some(op => op.action === action && op.success > 0));
      }
      assert.ok(![left.key(),right.key(),other.key(),id,'Release evidence']
        .some(value=>JSON.stringify(stats).includes(value)));
    }
    await write(2,{action:'message',message:'Protected revision'});
    block(true);
    try {
      await right.step([['c',10,1,0]],403);
      await client(a,secrets).step(greeting(2),403);
    } finally { block(false); }
    await right.step([],403);
    assert.ok(!JSON.stringify(right.received).includes('Protected revision'));
    // An HTTP caller may select the method but cannot supply a parent.
    const forged = client(a,secrets);
    await forged.step(greeting(2));
    await forged.until(f=>f[0]==='b');
    await forged.step([['c',8,1,0,null,null,{'pi-sqlite-span':trace,'pi-sqlite-trace':trace}]],403);
    assert.deepEqual(await select(first),spans);
    const resumed = client(a,secrets);
    await resumed.step(greeting(2));
    const replay = await resumed.until(f=>f[0]==='b');
    assert.ok(JSON.stringify(replay).includes('Protected revision'));
    assert.ok(!JSON.stringify(replay).includes('Release evidence'));
    assert.ok(resumed.key() !== right.key());
    if (process.env.HASHISH_VROOM_READER === 'bin/vroom-reader') {
      const output = await new Promise((accept,reject)=>{
        const proc=execFile(resolve('bin/vroom-reader'),['dispatch',id],
          {timeout:45000,env:{PATH:process.env.PATH}},(error,stdout,stderr)=>{
            if (error || stderr) reject(Error('Vroom read-only client failed'));
            else accept(stdout.trim().split(/\r?\n/));
          });
        proc.stdin.end(a.href+'\n');
      });
      assert.deepEqual(output,['First page  |  3 entries','Current revision  |  3','Link released']);
      console.log('Vroom reader',output.join(' / '));
    }
    // A ninth concurrent call is a protocol error. Nothing in a refused
    // turn can return private data, even after the policy is restored.
    await resumed.step([...calls,['c',9,1,0]],403);
    await resumed.step([],403);
    console.log('Vroom remote links',JSON.stringify({clients:3,connectedMs:Math.round(connectedMs),
      callsMs:Math.round(callsMs),requested:8,cancelled:2,replies:6,revoked:1,resumed:1}));
  } finally {
    await Promise.all([a.close(),b.close()]);
  }
}
