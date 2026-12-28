import assert from 'node:assert/strict';
import {execFile,spawn} from 'node:child_process';
import {once} from 'node:events';
import {DatabaseSync} from 'node:sqlite';
import {basename,join} from 'node:path';
import {cpSync,readFileSync,writeFileSync} from 'node:fs';
import {createInterface} from 'node:readline';
import {promisify} from 'node:util';

const run=promisify(execFile);
const member=(user_id,display_name,groups=[])=>({user_id,email:'identical@test.invalid',display_name,
  groups:groups.map(id=>({id}))});

// Install on the disposable OAuth issuer only. Decline any credential
// except the registered owner's fixture token, including the peer's token.
export function radiusFixture() {
  const api={
    calls:[],mode:'ok',pause:undefined,
    handle(req,res) {
      if(!req.url.startsWith('/v1/organizations/')) return false;
      const end=(code,body)=>{res.writeHead(code,{'Content-Type':'application/json'});res.end(JSON.stringify(body));return true;};
      if(req.method!=='GET'||req.headers.authorization!=='Bearer fixture-token') return end(403,{});
      const match=req.url.match(/^\/v1\/organizations\/(north|south)\/(members|groups)$/);
      if(!match) return end(400,{});
      const [,org,list]=match;
      api.calls.push([org,list]);
      if(api.mode==='redirect') {
        res.writeHead(307,{location:'/v1/organizations/south/members'});res.end();
        return true;
      }
      if(api.mode==='unavailable') return end(503,{error:'private-roster-error'});
      if(list==='members') {
        const peer=member('fixture-subject-peer',org==='north'?'Nina':'Nina S.',
          api.mode==='removed'?[]:['design','unknown','design']);
        const members=[member('fixture-subject','Owner',['design']),peer,member('unbound','Nina')];
        if(api.mode==='partial') delete peer.groups;
        if(api.mode==='duplicate') members.push(peer);
        return end(200,{ok:true,members});
      }
      const groups=api.mode==='deleted'?[]:[{id:'design',name:'Design team'},{id:'empty',name:'Empty'}];
      if(api.mode==='invalid') groups.push(groups[0]);
      if(api.pause) {
        const pause=api.pause;api.pause=undefined;
        pause(()=>end(200,{ok:true,groups}));
        return true;
      }
      return end(200,{ok:true,groups});
    },
  };
  return api;
}

export async function exerciseRadiusRoster({cli,home,first,peer,user,reviewer,secrets,api,startMap}) {
  const root=join(home,'radius-directory');
  cpSync('examples/dispatch',root,{recursive:true,filter:path=>basename(path)!=='.hashstack'});
  const policy=JSON.parse(readFileSync('examples/harness/dispatch.json','utf8'));
  policy.owners=[user];
  policy.roles={editor:['map_view','vroom_read','vroom_write'],writer:['vroom_read','vroom_write'],
    unrestricted:['brief'],empty:[]};
  policy.principals[user]={agents:['mapper'],roles:['editor'],audit:false};
  policy.principals[reviewer]={agents:['curator'],roles:[],audit:false};
  const file=join(root,'harness.json');
  writeFileSync(file,JSON.stringify(policy));
  const owner={...first},reader={...peer};
  const call=async (env,...args)=>{
    const {stdout,stderr}=await run(cli,[...args,'--root',root],{env,timeout:25000});
    assert.doesNotMatch(stdout+stderr,secrets);
    return JSON.parse(stdout);
  };
  const denied=e=>e.code===1 && !e.stdout && !secrets.test(e.stderr) &&
    !/identical@test|private-roster-error|Design team|Nina/.test(e.stderr);
  owner.HASHSTACK_POLICY_SHA256=reader.HASHSTACK_POLICY_SHA256=(await call(owner,'review')).approvalDigest;
  const access=(who,...args)=>call(who,'access',...args);
  const act=(cmd,...args)=>access(owner,'radius-'+cmd,'north',...args);
  const info=()=>access(reader,'show');
  const writable=async allowed=>{
    const person=await info();
    assert.equal(person.skills.includes('vroom_write'),allowed);
    assert.deepEqual(person.groupRoles??[],allowed?['writer']:[]);
    assert.deepEqual(person.grants,['map_view']);
    const tools=(await call(reader,'skills')).tools.map(t=>t.name);
    assert.equal(tools.includes('vroom_write'),allowed);
  };
  await assert.rejects(access(reader,'radius-sync','north'),denied);
  await assert.rejects(access(owner,'radius-sync','../unsafe'),denied);
  await assert.rejects(access(reader,'radius-show','north'),denied);
  assert.equal(api.calls.length,0);
  const start=await act('sync');
  assert.deepEqual(start,{active:true,people:2,groups:2});
  const firstRoster=await act('show');
  assert.equal(firstRoster.active,true);
  assert.equal(firstRoster.expiresMs-firstRoster.checkedMs,360000);
  assert.equal(new Set(firstRoster.people.map(p=>p.user)).size,2);
  assert.ok(firstRoster.people.every(p=>p.user!==user && p.name==='Nina'));
  assert.deepEqual(firstRoster.grants,[]);
  assert.deepEqual((await info()).skills,[]);
  const group=firstRoster.groups.find(g=>g.name==='Design team');
  assert.deepEqual(group.members,[reviewer]);
  assert.deepEqual(firstRoster.groups.find(g=>g.name==='Empty').members,[]);
  assert.match(group.id,/^sha256:[a-f0-9]{64}$/);
  await access(owner,'grant',reviewer,'map_view');
  await writable(false);
  await assert.rejects(act('grant',group.id,'unrestricted'),denied);
  await assert.rejects(act('grant',group.id,'empty'),denied);
  await assert.rejects(access(reader,'radius-grant','north',group.id,'writer'),denied);
  assert.equal((await act('grant',group.id,'writer')).changed,true);
  assert.equal((await act('grant',group.id,'writer')).changed,false);
  await writable(true);
  const grants=(await act('show')).grants;
  assert.equal(grants.length,1);
  assert.deepEqual(await act('sync'),start);
  const second=await act('show');
  for(const key of ['people','groups']) assert.deepEqual(second[key],firstRoster[key]);
  assert.deepEqual(second.grants,grants);
  await writable(true);
  const room=await call(reader,'vroom','create','Roster review');
  assert.ok(room.id);
  assert.equal((await access(owner,'radius-sync','south')).active,true);
  const other=await access(owner,'radius-show','south');
  assert.ok(other.people.some(p=>p.user===reviewer && p.name==='Nina S.'));
  assert.deepEqual(other.grants,[]);
  assert.ok(!other.groups.some(g=>g.id===group.id));
  await assert.rejects(access(owner,'radius-grant','south',group.id,'writer'),denied);

  for(const mode of ['partial','duplicate','invalid','unavailable','redirect']) {
    api.mode=mode;
    const count=api.calls.length;
    await assert.rejects(act('sync'),denied);
    assert.deepEqual(api.calls.slice(count).map(row=>row[1]),mode==='invalid'?['members','groups']:['members']);
    const failed=await act('show');
    assert.equal(failed.active,false);
    assert.deepEqual(failed.people,firstRoster.people);
    assert.deepEqual(failed.groups,[]);
    assert.deepEqual(failed.grants,grants);
    await writable(false);
    await assert.rejects(call(reader,'vroom','show',room.id),denied);
    api.mode='ok';
    await act('sync');
    await writable(true);
  }
  // The same signed-in map stays open across membership loss and
  // lease expiry. A denied response must not disclose the room title.
  const app=await startMap(reader,root);
  try {
    const listening=async allowed=>{
      const [product]=(await app.post('map.view')).products;
      assert.equal(product.permissions.includes('vroom.write'),allowed);
      const response=await app.post('vroom.read',{id:room.id},allowed?200:403);
      assert.equal(JSON.stringify(response).includes('Roster review'),allowed);
      if(!allowed) {
        assert.ok(!JSON.stringify(product).includes('Roster review'));
        assert.ok(!JSON.stringify(product).includes('Design team'));
      }
    };
    await listening(true);
    api.mode='removed';
    await act('sync');
    await writable(false);
    await listening(false);
    assert.deepEqual((await act('show')).grants,grants);
    api.mode='ok';
    await act('sync');
    await writable(true);
    await listening(true);
    const db=new DatabaseSync(join(root,'.hashstack','radius-roster.sqlite'));
    try { db.exec('UPDATE connections SET checked=1'); } finally { db.close(); }
    await writable(false);
    await listening(false);
    await act('sync');
    await listening(true);
  } finally { await app.close(); }

  // Stop a late, otherwise successful response from restoring access.
  const delayed=new Promise(resolve=>{api.pause=resolve;});
  const pending=act('sync');
  const release=await Promise.race([delayed,pending.then(()=>{throw Error('Missing delay');})]);
  try { await act('disconnect'); } finally { release(); }
  await assert.rejects(pending,denied);
  await writable(false);
  await assert.rejects(act('grant',group.id,'writer'),denied);
  assert.equal((await act('revoke',group.id,'writer')).changed,true);
  await act('sync');
  await writable(false);
  await act('grant',group.id,'writer');
  await writable(true);
  api.mode='deleted';
  await act('sync');
  assert.deepEqual((await act('show')).grants,[]);
  api.mode='ok';
  await act('sync');
  await writable(false);
  const watcher=spawn(cli,['access','radius-watch','north','--root',root],
    {env:owner,stdio:['ignore','pipe','ignore'],timeout:25000});
  const done=once(watcher,'exit');
  const lines=createInterface({input:watcher.stdout});
  try {
    const [line]=await Promise.race([once(lines,'line'),done.then(()=>{throw Error('No initial refresh');})]);
    assert.deepEqual(JSON.parse(line),start);
  } finally { lines.close();watcher.kill();await done; }
  await act('disconnect');
  const {events}=await call(owner,'activity','--limit','500');
  assert.ok(events.some(e=>e.action==='access.radius-sync' && e.outcome==='success'));
  assert.equal(events.filter(e=>e.action==='access.radius-sync' && e.outcome==='failure' && e.user===user).length,7);
  const audit=readFileSync(join(root,'.hashstack','audit.sqlite'));
  for(const value of ['fixture-token','fixture-subject','Design team','Nina','private-roster-error',group.id]) {
    assert.ok(!audit.includes(value));
  }
}
