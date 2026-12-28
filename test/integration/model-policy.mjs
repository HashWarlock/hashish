// This runs under the isolated OAuth test profile with its own disposable
// product and credential store. No provider, external key or live model.
import assert from 'node:assert/strict';
import {execFile} from 'node:child_process';
import {createHash,randomUUID} from 'node:crypto';
import {basename,join} from 'node:path';
import {chmodSync,cpSync,mkdirSync,readFileSync,writeFileSync} from 'node:fs';
import {setTimeout as delay} from 'node:timers/promises';
import {promisify} from 'node:util';
const run=promisify(execFile);
const read=path=>JSON.parse(readFileSync(path,'utf8'));

export async function exerciseModelPolicy({cli,home,session,user,secrets}) {
  const root=join(home,'model-policy'),dir=join(home,'cache-worker');
  cpSync('examples/dispatch',root,{recursive:true,filter:path=>basename(path)!=='.hashstack'});
  mkdirSync(dir,{mode:0o700});
  const exe=join(dir,'ext.model-choice');
  await run('.tools/v/v',['-cc','gcc','-o',exe,'test/integration/model_policy_worker'],{timeout:120000});
  chmodSync(exe,0o700);
  const policy=read('examples/harness/dispatch.json'), fragment=read('examples/vroom/model-choices.json');
  const worker=fragment.extensions['ext.model-choice'];
  worker.digest='sha256:'+createHash('sha256').update(readFileSync(exe)).digest('hex');
  const [fast,large]=worker.modelIds;
  const provider='review_choice';
  const expected={provider,modelId:large,thinkingLevel:'medium',runThinkingLevel:'high'};
  const key='pi.providers.local:dispatch';
  const choice={provider:{thing:key},model:large,thinking:'medium'};
  for(const field of ['tools','productManagement','toolchains'])policy[field].push(...fragment[field]);
  policy.extensions=fragment.extensions;
  Object.assign(policy.skills,fragment.skills);
  policy.agents.mapper.push(...fragment.agents.mapper);
  policy.agents.reader=['map_view','vroom_read'];
  policy.principals[user]={agents:['mapper','reader'],workflowOnly:false,audit:false};
  const env={...session,HASHSTACK_AGENT:'mapper',HASHISH_EXTENSIONS_DIR:dir};
  const file=join(root,'harness.json');
  async function command(profile,...args) {
    const {stdout,stderr}=await run(cli,[...args,'--root',root],{env:profile,timeout:35000});
    assert.doesNotMatch(stdout+stderr,secrets);
    return JSON.parse(stdout);
  }
  async function approve() {
    writeFileSync(file,JSON.stringify(policy));
    const {approvalDigest}=await command(env,'review');
    env.HASHSTACK_POLICY_SHA256=approvalDigest;
  }
  const rejected=err=>err.code===1 && !err.stdout && !secrets.test(err.stderr);
  await approve();
  const {id}=await command(env,'vroom','create','Launch review');
  const show=()=>command(env,'vroom','show',id);
  const first=await show();
  assert.equal(first.suggestionSource,'catalog');
  assert.deepEqual(first.suggestedModel,{...expected,modelId:fast,runThinkingLevel:'off'});
  assert.equal(first.promptCaches,undefined);
  assert.equal(first.defaultProvider,undefined);
  policy.sessionDefaults={model:null};
  await approve();
  assert.deepEqual((await show()).suggestedModel,first.suggestedModel);
  policy.sessionDefaults.model={provider:'p'.repeat(200),model:large};
  await approve();
  assert.equal((await show()).providerUnavailable,true);
  for(const bad of [{provider:'p'.repeat(201),model:large},{provider,model:''},{...choice,thinking:'invalid'}]) {
    policy.sessionDefaults.model=bad;
    await assert.rejects(approve(),rejected);
  }
  policy.sessionDefaults={model:choice,providerKeys:{[key]:provider}};
  worker.promptCache={retention:'long',warm:false,definitions:{[large]:{short:300,long:3600}}};
  const stale={...env};
  await approve();
  await assert.rejects(command(stale,'vroom','show',id),rejected);
  const configured=await show();
  assert.equal(configured.suggestionSource,'policy');
  assert.deepEqual(configured.suggestedModel,expected);
  assert.deepEqual(configured.promptCaches[provider].models,{[large]:{ttlMs:3600000}});
  const reader={...env,HASHSTACK_AGENT:'reader'};
  const hidden=value=>assert.doesNotMatch(JSON.stringify(value),/review_choice|qwen3|suggestedModel|promptCache|pi\.providers/);
  hidden(await command(reader,'vroom','show',id));
  worker.promptCache.definitions[large].long=600;
  await approve();
  assert.deepEqual((await show()).promptCaches[provider].models,{[large]:{ttlMs:600000}});
  delete worker.promptCache.definitions;
  await approve();
  const unknown=await show();
  assert.deepEqual(unknown.promptCaches[provider].tiers,[]);
  assert.deepEqual(unknown.suggestedModel,expected);
  for(const inactive of [{...choice,model:'retired'},{...choice,provider:'removed'},{...choice,provider:{thing:'missing:key'}}]) {
    policy.sessionDefaults.model=inactive;
    await approve();
    const missing=await show();
    assert.equal(missing.providerUnavailable,true);
    assert.equal(missing.suggestedModel,undefined);
    assert.doesNotMatch(JSON.stringify(missing),/retired|removed|missing:key/);
  }
  policy.sessionDefaults.model={...choice,provider};
  worker.promptCache.definitions={[large]:{long:900}};
  await approve();
  const ready=await show();
  assert.equal(ready.revision,1);
  assert.deepEqual(ready.suggestedModel,expected);
  if(process.env.HASHISH_MODEL_POLICY_BENCH==='1') {
    const samples=[];
    for(let i=-3;i<30;i++) {
      const start=performance.now();
      const result=await show();
      const elapsed=performance.now()-start;
      assert.deepEqual(result.suggestedModel,expected);
      assert.equal(result.promptCaches[provider].models[large].ttlMs,900000);
      if(i>=0)samples.push(+elapsed.toFixed(3));
    }
    console.log('Signed model review ms',JSON.stringify(samples));
  }
  const input=join(root,'request.json');
  async function drive(id,acknowledge) {
    const request={id,revision:1,requestId:randomUUID(),prompt:'Review the release.',...ready.suggestedModel};
    writeFileSync(input,JSON.stringify({...request,promptCache:{retention:'short',warm:true}}));
    await assert.rejects(command(env,'vroom','generate',input),rejected);
    writeFileSync(input,JSON.stringify(request));
    const queued=await command(env,'vroom','generate',input);
    const see=async streaming=>{
      const deadline=Date.now()+11000;
      do {
        const current=await command(env,'vroom','show',id);
        const task=current.tasks[0];
        assert.doesNotMatch(JSON.stringify(current),/private-stream-fixture/);
        assert.doesNotMatch(JSON.stringify(current.entries),/streamThinking|streamSteps/);
        if(task.streamSteps?.before?.[0]?.streaming===streaming) {
          assert.deepEqual(task.streamSteps,{before:[{kind:'thought',id:'t:1',at:1,streaming}],after:[]});
          assert.equal(task.preview?.text,streaming?undefined:'Reviewed');
          assert.equal(task.status,'running');
          assert.doesNotMatch(JSON.stringify(task),/streamThinking|providerRequestId|"lease"/);
          const limited=await command({...env,HASHSTACK_AGENT:'reader'},'vroom','show',id);
          assert.doesNotMatch(JSON.stringify(limited),/private-stream-fixture|streamThinking|streamSteps/);
          return;
        }
        await delay(50);
      } while(Date.now()<deadline);
      assert.fail('Missing live status for signed-in submitter');
    };
    const viewer=(async()=>{
      try {
        await see(true);
        acknowledge('seen-status');
        await see(false);
      } finally {
        acknowledge('seen-status');
        acknowledge('seen-text');
      }
    })();
    const [execution,reading]=await Promise.allSettled([command(env,'vroom','run',id,queued.taskId),viewer]);
    if(reading.status==='rejected')throw reading.reason;
    if(execution.status==='rejected')throw execution.reason;
    const done=execution.value;
    const committed=await command(env,'vroom','show',id);
    assert.deepEqual(committed.entries.filter(row=>row.action==='respond').map(row=>row.message),['Reviewed release.']);
    assert.doesNotMatch(JSON.stringify(committed),/private-stream-fixture|streamThinking|streamSteps|"preview":/);
    assert.equal(done.tasks[0].status,'completed');
    assert.equal(done.tasks[0].result.model,large);
    assert.doesNotMatch(JSON.stringify(done.tasks),/promptCache|cacheRetention|providerKeys/);
  }
  await drive(id,stage=>writeFileSync(join(dir,stage),'ok'));
  console.log('Verified signed-in status, reader isolation, text transition and single committed answer');
  if(process.env.HASHISH_LIVE_PROVIDER_TEST==='1') {
    const {exerciseLocalStream}=await import('./model-live-local.mjs');
    await exerciseLocalStream(exe,large,async acknowledge=>{
      chmodSync(exe,0o700);
      worker.digest='sha256:'+createHash('sha256').update(readFileSync(exe)).digest('hex');
      delete worker.promptCache;
      await approve();
      const room=await command(env,'vroom','create','Local provider');
      await drive(room.id,acknowledge);
    });
  }
  policy.agents.mapper=policy.agents.mapper.filter(skill=>skill!==provider);
  await approve();
  const revoked=await command(env,'vroom','create','Restricted');
  hidden(await command(env,'vroom','show',revoked.id));
  console.log('Verified automatic and configured models, cache refresh, denied overrides, worker dispatch and revocation');
}
