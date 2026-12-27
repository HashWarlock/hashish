import assert from 'node:assert/strict';
import {execFile} from 'node:child_process';
import {randomUUID} from 'node:crypto';
import {cpSync,readFileSync,writeFileSync} from 'node:fs';
import {basename,join} from 'node:path';
import {promisify} from 'node:util';

const run=promisify(execFile);

// Reopen the signed CLI for every request. The caller can select a name,
// never supply thresholds or reuse another actor's authority.
export async function exerciseBudgets({cli,home,first,policy,model,start,secrets}) {
  const root=join(home,'room-budgets');
  cpSync('examples/dispatch',root,{recursive:true,filter:p=>basename(p)!=='.hashstack'});
  const path=join(root,'harness.json'),file=join(root,'request.json');
  const reviewed=structuredClone(policy),env={...first};
  const fixture=JSON.parse(readFileSync('hashish/internal/durable/testdata/pi-budget-profiles.json','utf8'));
  const {provider,ids,compaction}=fixture;
  const worker=reviewed.extensions['ext.model-choice'];
  Object.assign(worker,{contextWindow:160,compaction,allowAutoCompact:true});
  const offset=model.calls.length;
  const command=async(args,options=env)=>{
    const {stdout,stderr}=await run(cli,[...args,'--root',root],{env:options,timeout:20000});
    assert.doesNotMatch(stdout+stderr,secrets);
    if (args[1]==='export') return stdout.trimEnd().split('\n').map(row=>JSON.parse(row));
    return JSON.parse(stdout);
  };
  async function approve() {
    writeFileSync(path,JSON.stringify(reviewed));
    env.HASHSTACK_POLICY_SHA256=(await command(['review'],first)).approvalDigest;
  }
  await approve();
  const id=randomUUID(),request=()=>({requestId:randomUUID()});
  const pair=modelId=>({provider,modelId,thinkingLevel:'off',runThinkingLevel:'off'});
  const [fast,deep]=ids.map(pair);
  const send=(op,data,options=env)=>{
    writeFileSync(file,JSON.stringify(data));
    return command(['vroom',op,file],options);
  };
  const denied=promise=>assert.rejects(promise,e=>e.code===1 && !secrets.test(e.stdout+e.stderr));
  const settings=(revision,profile)=>({action:'set_compaction',id,revision,...request(),
    ...(profile?fast:{provider:''}),profile});
  const turn=(revision,choice=fast)=>({id,revision,...choice,prompt:'Which parcel needs checking?'});
  const preview=(revision,choice)=>send('context',turn(revision,choice));
  const probe=async(revision,choice,profile,reserve,keep,background,enabled,status)=>{
    const result=await preview(revision,choice);
    assert.deepEqual([result.modelId,result.profile,result.reserveTokens,result.keepRecentTokens,
      result.backgroundTokens,result.enabled,result.status],[choice.modelId,profile,reserve,keep,background,enabled,status]);
    // Admission at revision 7 contributes eight more history tokens.
    assert.equal(result.estimatedTokens,revision>=7?79:71);
    return result;
  };
  await send('write',{id,...request(),action:'create',revision:0,title:'Reviewed budgets'});
  const history=['Dispatch is waiting for routing authorization. Two parcels need a final review before the evening pickup. '+
    'Confirm the receiving team has the bay numbers and the revised cutoff time.','📦📦 Both need inspection.','On hold.'];
  for (const [i,message] of history.entries()) await send('write',{id,revision:1+i,...request(),action:'message',message});
  await probe(4,fast,'',90,3,8,true,'blocking');
  await probe(4,deep,'',80,3,8,true,'ready');
  const chosen=settings(4,'guided');
  const reader={...env,HASHSTACK_AGENT:'room_reader'};
  await denied(send('write',chosen,reader));
  for(const change of [{profile:'other'},{profile:null},{reserveTokens:5},{compaction:{}},{modelId:'missing'}])
    await denied(send('write',{...chosen,...change}));
  const receipt=await send('write',chosen);
  await denied(send('write',{...chosen,profile:'quiet'}));
  const map=await start(env,root);
  try {
    const listed=(await map.post('map.view')).products[0].providers.find(p=>p.name===provider);
    assert.equal(listed.compactionPolicies.length,10);
    const check=await map.post('vroom.context',turn(5,deep));
    assert.deepEqual(check,await probe(5,deep,'guided',100,5,8,true,'blocking'));
    assert.equal(check.through,1);
    assert.equal((await probe(5,fast,'guided',90,3,8,true,'blocking')).through,2);
    await map.post('vroom.generate',{...turn(5,deep),...request()},403);
    await map.post('vroom.context',{...turn(5,fast),profile:'manual'},403);
  } finally {await map.close()}
  await send('write',settings(5,'manual'));
  await probe(6,fast,'manual',90,3,8,false,'ready');
  await probe(6,deep,'manual',80,3,0,true,'ready');
  const failed={...turn(6),...request(),onOverflow:{share:true,hash:'sha256:'+'0'.repeat(64)}};
  await denied(send('generate',failed));
  const old={...turn(6),...request()};
  const accepted=await send('generate',old);
  await send('write',settings(7,'guided'));
  assert.deepEqual(await send('generate',old),accepted);
  await probe(8,fast,'guided',90,3,8,true,'blocking');
  assert.deepEqual(await send('write',chosen),receipt);
  await denied(send('write',chosen,reader));
  const state=await command(['vroom','show',id]);
  assert.deepEqual([state.compactionProvider,state.compactionProfile],[provider,'guided']);
  const restricted=await command(['vroom','show',id],reader);
  const archive=await command(['vroom','export',id,'8']);
  assert.ok(archive.length>=4);
  assert.doesNotMatch(JSON.stringify([state.entries,restricted,archive]),/compactionProfile|compactionProvider|guided|manual|compactionPolicies/);
  const metrics=await command(['vroom','stats']);
  assert.ok(metrics.operations.find(row=>row.action==='vroom.set_compaction').success>=3);
  assert.doesNotMatch(JSON.stringify(metrics),/guided|compactionProfile/);
  delete worker.compaction.profiles.guided;
  await approve();
  const changed=await command(['vroom','show',id]);
  assert.equal(changed.compactionUnavailable,true);
  assert.equal(changed.compactionProfile,undefined);
  await denied(preview(8,deep));
  await denied(send('write',chosen));
  await denied(send('generate',{...turn(8,deep),...request()}));
  await send('write',settings(8,''));
  await probe(9,deep,'',80,3,8,true,'background');
  assert.equal(model.calls.length,offset);
  console.log('Verified two model budgets, room profiles, historical replay and revocation without provider dispatch');
}
