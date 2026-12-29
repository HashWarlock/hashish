import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { cpSync, readFileSync, readdirSync, realpathSync, statSync, writeFileSync } from 'node:fs';
import { exerciseApply } from './vroom-apply.mjs';
import { withRoomWorker } from './vroom-worker.mjs';
import { createServer } from 'node:net';
import { basename, join } from 'node:path';
import { setTimeout as sleep } from 'node:timers/promises';
import { promisify } from 'node:util';

const run = promisify(execFile);

// Only the private Linux issuer fixture calls this. Never signal an ID
// read from a status file. Verify the child executable, exact argument
// vector and unique test root before suspending a test-owned listener.
function signal(cli,root,pid,name) {
  assert.ok(pid > 1 && pid !== process.pid);
  const path = '/proc/' + pid;
  assert.equal(realpathSync(path+'/exe'),realpathSync(cli));
  assert.deepEqual(readFileSync(path+'/cmdline','utf8').split('\0').slice(1),
    ['vroom','server','--root='+root,'']);
  process.kill(pid,name);
}

async function released(port) {
  const check = createServer();
  try {
    await new Promise((resolve,reject) =>
      check.once('error',reject).listen(port,'127.0.0.1',resolve));
  } finally { check.close(); }
}

export async function exerciseService({cli,home,session,user,secrets,setRevoked}) {
  const root = join(home,'service product');
  cpSync('examples/dispatch',root,{recursive:true,filter:p=>basename(p)!=='.hashstack'});
  const env = {...session,HASHSTACK_AGENT:'mapper',SERVICE_UNUSED:'private-fixture-value'};
  const policy = JSON.parse(readFileSync('examples/harness/dispatch.json','utf8'));
  policy.principals[user] = {agents:['mapper'],workflowOnly:false,audit:false};
  const file = join(root,'harness.json');
  writeFileSync(file,JSON.stringify(policy));
  let executable = cli;
  const invoke = (args,e=env)=>run(executable,[...args,'--root',root],{env:e,timeout:40000});
  env.HASHSTACK_POLICY_SHA256 = JSON.parse((await invoke(['review'])).stdout).approvalDigest;
  const service = async (action,code=0,e=env)=>{
    const result = await invoke(['vroom',action],e).catch(error=>error);
    assert.equal(result.code??0,code,action+' returned an unexpected exit code');
    assert.doesNotMatch(result.stderr+result.stdout,secrets);
    assert.ok(!result.stderr);
    const data = JSON.parse(result.stdout);
    if (action==='status' || action==='stop') {
      assert.ok(!result.stdout.includes('#') && !result.stdout.includes(root));
      assert.deepEqual(Object.keys(data).sort(),data.state==='running'?
        ['host','pid','port','startedAt','state']:['state']);
    }
    return data;
  };
  const denied = async (action,e=env)=>{
    const result = await invoke(['vroom',action],e).catch(error=>error);
    assert.equal(result.code,1);
    assert.ok(!result.stdout && !secrets.test(result.stderr));
  };
  const endpoint = result=>{
    assert.equal(result.state,'running');
    assert.equal(result.host,'127.0.0.1');
    assert.ok(Number.isInteger(result.pid) && result.pid>1 && Number.isSafeInteger(result.startedAt));
    assert.ok(Number.isInteger(result.port) && result.port>0 && result.port<=65535);
    const url = new URL(result.url);
    assert.equal(url.origin,'http://127.0.0.1:'+result.port);
    assert.ok(/^#[0-9a-f]{64}$/.test(url.hash));
    return url;
  };
  const post = async (url,tool,args={},status=200,key=url.hash)=>{
    const body = tool==='map.view'?{tool,args}:{tool,product:'dispatch',args};
    const response = await fetch(url.origin+'/api',{
      method:'POST',body:JSON.stringify(body),signal:AbortSignal.timeout(10000),
      headers:{'content-type':'application/json',origin:url.origin,'x-hashish-map':key.slice(1)},
    });
    assert.equal(response.status,status);
    return response.json();
  };
  const stopped = async ()=>{
    assert.deepEqual(await service('status',1),{state:'stopped'});
    assert.deepEqual(await service('stop'),{state:'stopped'});
  };
  try {
    await stopped();
    await denied('server');
    const [first,other] = await Promise.all([service('start'),service('start')]);
    const url = endpoint(first);
    assert.ok(other.url===first.url && other.pid===first.pid);
    const meta = {...first};
    delete meta.url;
    assert.deepEqual(await service('status'),meta);
    const listenerEnv = readFileSync('/proc/'+first.pid+'/environ','utf8');
    assert.ok(!listenerEnv.includes('SERVICE_UNUSED') && !listenerEnv.includes(url.hash.slice(1)));
    assert.equal((await post(url,'map.view')).products[0].id,'dispatch');
    assert.equal((await fetch(url.origin+'/stop')).status,404);
    const {id} = JSON.parse((await invoke(['vroom','create','Service review'])).stdout);
    const write = {id,revision:1,action:'message',message:'Wait for a clean scan.',requestId:randomUUID()};
    const reply = await post(url,'vroom.write',write);
    assert.equal(reply.revision,2);
    await denied('start',{...env,HASHISH_VROOM_WORKERS:'1'});
    await denied('restart',{...env,HASHSTACK_POLICY_SHA256:'sha256:'+'0'.repeat(64)});
    assert.deepEqual(await service('status'),meta);
    const directory = join(home,readdirSync(home).find(p=>p.startsWith('.hashish-vroom-')));
    assert.equal(statSync(directory).mode&0o077,0);
    for (const name of readdirSync(directory)) {
      const text = readFileSync(join(directory,name),'utf8');
      assert.ok(!text.includes(url.hash.slice(1)) && !secrets.test(text) && !text.includes(user));
    }
    console.log('Two concurrent starts shared one signed-in listener. Conflicting grants and settings were refused.');

    setRevoked(true);
    try {
      await post(url,'map.view',{},403);
      await post(url,'vroom.read',{id},403);
      await denied('start');
      await denied('restart');
      assert.deepEqual(await service('status'),meta);
    } finally { setRevoked(false); }
    assert.equal((await post(url,'vroom.read',{id})).revision,2);
    console.log('Live issuer revocation denied map and room reads and prevented link reuse and restart.');

    signal(cli,root,first.pid,'SIGSTOP');
    try {
      assert.deepEqual(await service('status',1),{state:'notAnswering'});
      await denied('start');
      await denied('restart');
      await denied('stop');
    } finally { signal(cli,root,first.pid,'SIGCONT'); }
    assert.deepEqual(await service('status'),meta);
    console.log('A suspended listener gave no stale metadata. No replacement was launched.');

    const second = await service('restart');
    const next = endpoint(second);
    assert.ok(first.pid!==second.pid && second.startedAt>=first.startedAt && next.hash!==url.hash);
    if (second.port!==first.port) await released(first.port);
    await post(next,'map.view',{},403,url.hash);
    assert.deepEqual(await post(next,'vroom.write',write),reply);
    const room = await post(next,'vroom.read',{id});
    assert.equal(room.revision,2);
    assert.equal(room.entries.filter(e=>e.message===write.message).length,1);
    console.log('Restart rotated the browser key and preserved the committed message exactly once.');

    signal(cli,root,second.pid,'SIGKILL');
    for (let i=0;i<50 && statIsLive(second.pid);i++) await sleep(20);
    await stopped();
    const supervised = {...env,HASHISH_VROOM_WORKERS:'1',HASHISH_VROOM_LINKS:'1'};
    const third = await service('start',0,supervised);
    const last = endpoint(third);
    assert.ok(third.pid!==second.pid && last.hash!==next.hash);
    await post(last,'map.view',{},403,next.hash);
    assert.equal((await post(last,'vroom.read',{id})).revision,2);
    assert.equal((await post(last,'map.view')).roomWorkers,true);
    // A test-owned worker occupies the room while the service acquires
    // its hold. Force three failed generations so the next retry is four
    // seconds away. A clean apply while the hold is live can recover it.
    const view = randomUUID();
    const worker = action=>post(last,'vroom.worker',{id,view,action});
    async function waitFor(accept) {
      const start = performance.now();
      for (;;) {
        const current = await worker('renew');
        assert.equal(current.holds,1);
        if (accept(current)) return current;
        assert.ok(performance.now()-start<15000,'worker did not reach the expected state');
        await sleep(50);
      }
    }
    let failed;
    await withRoomWorker({cli,root,env,id,secrets},async ({ready,input})=>{
      await ready(true);
      assert.equal((await worker('attach')).holds,1);
      failed = await waitFor(r=>r.status==='failed' && r.generation>=3);
      input.end();
    },{seconds:20});
    const before = performance.now();
    const receipt = await service('apply',0,supervised);
    assert.equal(receipt.pid,third.pid);
    assert.equal(receipt.reloaded,false);
    assert.deepEqual(receipt.restartNeeded,[]);
    const replacement = await waitFor(r=>r.generation>failed.generation);
    const elapsed = performance.now()-before;
    assert.equal(replacement.generation,failed.generation+1);
    assert.ok(elapsed<4000,'apply left the held room waiting for the backoff');
    const current = await waitFor(r=>r.status==='running');
    assert.equal(current.generation,replacement.generation);
    await service('apply',0,supervised);
    assert.equal((await worker('renew')).generation,current.generation);
    assert.deepEqual(await worker('release'),{released:true});
    console.log('A clean apply recovered one held room in '+Math.round(elapsed)+' ms. A second apply kept its live worker.');
    // The account owner retains local shutdown even with a locked vault.
    const locked = {...env,DBUS_SESSION_BUS_ADDRESS:'unix:path='+join(home,'no-bus')};
    await denied('start',{...locked,HASHISH_VROOM_WORKERS:'1',HASHISH_VROOM_LINKS:'1'});
    assert.deepEqual(await service('stop',0,locked),{state:'stopped'});
    await released(third.port);
    await stopped();
    console.log('Crash recovery ignored stale metadata. Stop released the port before returning.');
    // Replace only a disposable copy of the native image during apply.
    executable = join(home,'local hashish');
    cpSync(cli,executable);
    await exerciseApply({cli,executable,home,env,service,post,endpoint,denied,id,setRevoked});
    executable = cli;
    if (process.env.HASHISH_SERVICE_TIMINGS==='1') {
      console.log('trial,start_ms,status_ms,reuse_ms,restart_ms,stop_ms');
      for(let trial=-1;trial<=12;trial++) {
        const times=[trial];
        const measured=async action=>{
          const begin=performance.now();
          const result=await service(action);
          times.push((performance.now()-begin).toFixed(3));
          return result;
        };
        const live=await measured('start');
        assert.equal((await measured('status')).pid,live.pid);
        assert.ok((await measured('start')).url===live.url);
        const fresh=await measured('restart');
        assert.notEqual(fresh.pid,live.pid);
        assert.equal((await post(endpoint(fresh),'vroom.read',{id})).revision,2);
        await measured('stop');
        await released(fresh.port);
        console.log(times.join(','));
      }
    }
  } finally {
    await service('stop');
  }
}

function statIsLive(pid) {
  try { return !readFileSync('/proc/'+pid+'/stat','utf8').includes(') Z '); }
  catch { return false; }
}
