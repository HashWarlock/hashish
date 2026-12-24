import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { cpSync, readFileSync, writeFileSync } from 'node:fs';
import { basename, join } from 'node:path';
import { promisify } from 'node:util';

const run = promisify(execFile);

// Give the two signed-in users their own test copy. Keep the ordinary map
// sessions, extension approvals and usage counters independent of grants.
export async function exerciseRoleAccess({ cli, home, first, peer, user, reviewer, secrets, start }) {
  const root = join(home,'reviewed-access');
  cpSync('examples/dispatch',root,{recursive:true,filter:path=>basename(path)!=='.hashstack'});
  const file = join(root,'harness.json');
  const policy = JSON.parse(readFileSync('examples/harness/dispatch.json','utf8'));
  const owner = {...first}, reader = {...peer};
  policy.principals[user] = {agents:['mapper'],audit:false};
  policy.principals[reviewer] = {agents:['curator'],audit:false};
  const command = async (env,...args)=>{
    const {stdout,stderr} = await run(cli,[...args,'--root',root],{env,timeout:15000});
    assert.doesNotMatch(stdout+stderr,secrets);
    return JSON.parse(stdout);
  };
  const denied = e=>e.code===1 && !e.stdout && !secrets.test(e.stderr);
  const approve = async ()=>{
    writeFileSync(file,JSON.stringify(policy));
    const {approvalDigest} = await command(owner,'review');
    owner.HASHSTACK_POLICY_SHA256 = reader.HASHSTACK_POLICY_SHA256 = approvalDigest;
  };
  const access = (env,...args)=>command(env,'access',...args);
  const skills = async ()=>(await command(reader,'skills')).tools.map(tool=>tool.name).sort();
  const write = 'vroom_write';
  const view = ['map_view','vroom_read'];

  // Existing policies still expose the curator's approved skills and have
  // no writable access registry. A partial role migration must fail closed.
  await approve();
  assert.ok((await skills()).includes(write));
  await assert.rejects(access(owner,'show'),denied);
  policy.roles = {editor:[...view,write,'map_review','brief','find'],reader:view};
  policy.owners = [user];
  policy.principals[user].roles = ['editor'];
  policy.agents.curator = policy.agents.curator.filter(name=>name!=='brief');
  policy.directives.find(d=>d.id==='local').deny.push('context.query');
  await assert.rejects(approve(),denied);
  policy.principals[reviewer].roles = [];
  await approve();
  assert.deepEqual(await skills(),[]);
  policy.principals[reviewer].roles = ['reader'];
  await approve();

  const summary = granted=>({user:reviewer,owner:false,roles:['reader'],
    grants:granted?[write]:[],skills:granted?[...view,write]:view});
  const change = (action,skill,changed)=>({user:reviewer,skill,action,changed});
  const edit = (action,skill=write)=>access(owner,action,reviewer,skill);
  assert.deepEqual(await access(owner,'show'),{user,owner:true,roles:['editor'],
    skills:['brief',...view,write],grants:[]});
  assert.deepEqual(await access(reader,'show'),summary(false));
  await assert.rejects(access(reader,'show',user),denied);
  await assert.rejects(access(reader,'grant',reviewer,write),denied);
  await assert.rejects(access(owner,'grant',user,write),denied);
  // Reject a static role grant, then independently test the owner's role,
  // owner's agent, recipient's agent and the active directive.
  for(const skill of ['map_view','map_layout','map_review','brief','find']) {
    await assert.rejects(edit('grant',skill),denied);
  }
  assert.deepEqual(await edit('revoke','map_view'),change('revoke','map_view',false));
  const app = await start(reader,root);
  try {
    const snapshot = async granted=>{
      const [product] = (await app.post('map.view')).products;
      assert.equal(product.user,reviewer);
      assert.equal(product.permissions.includes('vroom.write'),granted);
      assert.deepEqual(product.capabilities.agents[0].skills.map(skill=>skill.name).sort(),summary(granted).skills);
    };
    const id = randomUUID();
    const create = {id,revision:0,action:'create',title:'Shared review',requestId:randomUUID()};
    await snapshot(false);
    await app.post('vroom.write',create,403);
    assert.deepEqual(await edit('grant'),change('grant',write,true));
    assert.deepEqual(await edit('grant'),change('grant',write,false));
    await assert.rejects(access(reader,'revoke',reviewer,write),denied);
    // Each CLI command opens a new process. The map stays connected across
    // both changes and must immediately agree with fresh discovery.
    assert.deepEqual(await access(owner,'show',reviewer),summary(true));
    assert.deepEqual(await skills(),summary(true).skills);
    await snapshot(true);
    assert.equal((await app.post('vroom.write',create)).revision,1);
    assert.deepEqual(await edit('revoke'),change('revoke',write,true));
    assert.deepEqual(await edit('revoke'),change('revoke',write,false));
    assert.deepEqual(await access(reader,'show'),summary(false));
    assert.deepEqual(await skills(),view);
    await snapshot(false);
    await app.post('vroom.write',create,403);
    await app.post('vroom.write',{id,revision:1,action:'message',requestId:randomUUID(),message:'Denied'},403);
    assert.equal((await app.post('vroom.read',{id})).revision,1);
    assert.deepEqual(JSON.parse(readFileSync(file,'utf8')),policy);
    console.log('Signed-in role ceilings, durable owner grants and live map revocation passed');
  } finally {
    await app.close();
  }
}
