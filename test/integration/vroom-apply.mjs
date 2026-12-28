// Only called from the isolated Linux service test. All files and
// credentials belong to the disposable test profile and product.
import assert from 'node:assert/strict';
import {appendFileSync,copyFileSync,renameSync,writeFileSync} from 'node:fs';
import {join} from 'node:path';

export async function exerciseApply({cli,executable,home,env,service,post,endpoint,denied,id,setRevoked}) {
  const device = join(home,'device.json'), other = join(home,'other.json');
  const file = join(home,'switches.json');
  const policy = plugins=>writeFileSync(device,JSON.stringify({plugins}));
  const switches = plugins=>writeFileSync(file,JSON.stringify({plugins}));
  const launch = {...env,HASHISH_VROOM_CONFIG:file,HASHISH_VROOM_DEVICE_POLICY:device};
  const second = {...launch,HASHISH_VROOM_DEVICE_POLICY:other};
  const run = action=>service(action,0,launch);
  const search = 'pi.search', context = 'pi.context', reviews = 'pi.markdown-documents';
  const state = (view,name)=>view.states.find(s=>s.name===name);
  const expect = (view,name,on,source)=>{
    const item = state(view,name);
    assert.equal(item.on,on,name);
    assert.equal(item.source,source,name);
  };
  policy({required:[search]});
  writeFileSync(other,'{}');
  switches({off:[search],on:[context],deny:[reviews]});
  const preview = await run('config');
  assert.equal(preview.states.length,44);
  assert.equal(preview.rejected.length,2);
  expect(preview,search,true,'admin');
  expect(preview,context,true,'file');
  expect(await service('config',0,second),search,false,'file');
  await denied('apply',launch);
  const listener = await run('start'), url = endpoint(listener);
  const inventory = ()=>post(url,'plugins.read');
  const request = (name,on,revision=0)=>({plugins:[name],on,revision});
  const apply = async (code=0)=>{
    const answer = await service('apply',code,launch);
    assert.equal(answer.pid,listener.pid);
    assert.equal(answer.port,listener.port);
    assert.equal(answer.startedAt,listener.startedAt);
    assert.equal(answer.url,undefined);
    return answer;
  };
  await denied('apply',second);
  await denied('apply',{...launch,HASHSTACK_POLICY_SHA256:'sha256:'+'0'.repeat(64)});
  await post(url,'plugins.save',request(search,false),403);
  await post(url,'plugins.preview',request(context,false),403);
  const saved = await post(url,'plugins.save',request(reviews,false));
  assert.equal(saved.revision,1);
  switches({on:[reviews],off:[context]});
  const applied = await apply();
  assert.equal(applied.reloaded,true);
  assert.equal(applied.comparison.kind,'compared');
  assert.equal(applied.stopped,null);
  assert.deepEqual(applied.restartNeeded,[]);
  expect(await inventory(),reviews,true,'file');
  expect(await inventory(),context,false,'file');
  await post(url,'plugins.save',request(reviews,false,1),403);
  await post(url,'vroom.context',{id},403);
  await post(url,'vroom.read',{id,query:'scan'});
  assert.equal((await apply()).reloaded,false);
  writeFileSync(file,'{"plugins":{"on":["fixture-token"],"on":[]}}');
  const held = await apply(1);
  assert.equal(held.stopped,'settings');
  assert.equal(held.comparison.kind,'not_compared');
  assert.equal(held.reloaded,false);
  expect(await inventory(),context,false,'file');
  await denied('restart',launch);
  switches({on:[reviews],off:[reviews]});
  setRevoked(true);
  try { await denied('apply',launch); }
  finally { setRevoked(false); }
  expect(await inventory(),reviews,true,'file');
  const repaired = await apply();
  assert.equal(repaired.rejected,2);
  const restored = await inventory();
  assert.equal(restored.revision,1);
  expect(restored,reviews,false,'app');
  expect(restored,context,true,'default');
  console.log('Switches reloaded on the same signed-in listener. A failed read and revocation preserved the active selection.');

  policy({required:[search],deny:[search]});
  assert.equal((await apply()).policy.kind,'invalid');
  await denied('restart',launch);
  writeFileSync(device,'{"fixture-token":"fixture-device"}');
  assert.equal((await apply()).policy.kind,'invalid');
  await denied('config',launch);
  await denied('restart',launch);
  policy({deny:[search]});
  const pending = await apply();
  assert.deepEqual(pending.policy,{kind:'changed',fields:['required','deny']});
  assert.deepEqual(pending.restartNeeded,['devicePolicy']);
  expect(await inventory(),search,true,'admin');
  expect(await service('config',0,second),search,true,'default');
  expect(await run('config'),search,false,'denied');
  policy({required:[search]});
  assert.equal((await apply()).policy.kind,'same');

  const install = modified=>{
    copyFileSync(cli,executable+'.new');
    if (modified) appendFileSync(executable+'.new','fixture image revision');
    renameSync(executable+'.new',executable);
  };
  install(true);
  assert.deepEqual((await apply()).restartNeeded,['hashish']);
  install(false);
  assert.deepEqual((await apply()).restartNeeded,[]);
  install(true);
  policy({deny:[search]});
  assert.deepEqual((await apply()).restartNeeded,['hashish','devicePolicy']);
  const restarted = await run('restart'), next = endpoint(restarted);
  assert.notEqual(restarted.pid,listener.pid);
  assert.deepEqual((await run('apply')).restartNeeded,[]);
  const after = await post(next,'plugins.read');
  expect(after,search,false,'denied');
  expect(after,reviews,false,'app');
  assert.equal(after.revision,1);
  await post(next,'vroom.read',{id,query:'scan'},403);
  await post(next,'vroom.context',{id},403);
  assert.equal((await post(next,'vroom.read',{id})).revision,2);
  await post(next,'plugins.save',request(search,true,1),403);
  console.log('The changed executable and device policy required restart. Search and context were blocked afterward. Saved preferences survived.');
  if (process.env.HASHISH_APPLY_TIMINGS==='1') {
    console.log('trial,changed_ms,unchanged_ms');
    for (let i=-1;i<=12;i++) {
      switches(i%2===0?{on:[reviews]}:{off:[reviews]});
      const times=[i];
      for(const expected of [true,false]) {
        const begin=performance.now();
        const reply=await run('apply');
        times.push((performance.now()-begin).toFixed(3));
        assert.equal(reply.reloaded,expected);
        assert.equal(reply.pid,restarted.pid);
      }
      console.log(times.join(','));
    }
  }
  await run('stop');
}
