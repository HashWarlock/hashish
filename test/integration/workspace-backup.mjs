import assert from 'node:assert/strict';
import {execFile,spawn} from 'node:child_process';
import {randomBytes,randomUUID} from 'node:crypto';
import {cpSync,existsSync,mkdirSync,readFileSync,writeFileSync} from 'node:fs';
import {createServer} from 'node:https';
import {once} from 'node:events';
import {gunzipSync} from 'node:zlib';
import {basename,join} from 'node:path';
import {promisify} from 'node:util';

const run = promisify(execFile);

// Use only the two temporary OAuth profiles in the integration suite.
// The cleartext key is passed once to credential store, never in argv.
export async function exerciseWorkspaceBackup({cli,home,first,peer,user,reviewer,secrets,watchIdentity}) {
  const owner={...first},member={...peer};
  const key=randomBytes(32).toString('hex'),bearer=randomBytes(32).toString('hex');
  const archive=join(home,'workspace-archives');
  mkdirSync(archive,{mode:0o700});
  const policy=JSON.parse(readFileSync('examples/harness/dispatch.json','utf8'));
  policy.roles={editor:['map_view','vroom_read','vroom_write']};
  policy.owners=[user];
  policy.principals[user]={agents:['mapper'],roles:['editor'],audit:false};
  policy.principals[reviewer]={agents:['curator'],roles:['editor'],audit:false};
  function product(name) {
    const root=join(home,name);
    cpSync('examples/dispatch',root,{recursive:true,filter:p=>basename(p)!=='.hashstack'});
    writeFileSync(join(root,'harness.json'),JSON.stringify(policy));
    return root;
  }
  const source=product('copy-source'),fresh=product('copy-restored'),other=product('copy-other');
  async function command(root,env,...args) {
    const {stdout,stderr}=await run(cli,[...args,'--root',root],{env,timeout:25000});
    assert.ok(!(stdout+stderr).includes(key) && !(stdout+stderr).includes(bearer));
    assert.doesNotMatch(stdout+stderr,secrets);
    return JSON.parse(stdout);
  }
  const denied=e=>e.code===1 && !e.stdout && !secrets.test(e.stderr) && !e.stderr.includes(key) && !e.stderr.includes(bearer);
  const backup=(env,name='dispatch')=>command(source,env,'vroom','backup',archive,name);
  const restore=(root,env)=>command(root,env,'vroom','restore',archive,'dispatch');
  const provision=(env,secret)=>command(source,{...env,HASHISH_VROOM_BACKUP_KEY:secret},'credential','store','vroom-backup');
  const write=async (root,data)=>{
    const path=join(root,'write.json');
    writeFileSync(path,JSON.stringify(data));
    return command(root,owner,'vroom','write',path);
  };
  owner.HASHSTACK_POLICY_SHA256=member.HASHSTACK_POLICY_SHA256=(await command(source,owner,'review')).approvalDigest;
  const {id}=await command(source,owner,'vroom','create','Inventory verification');
  const path='plan/test.md',content='Shipment review file 𝟠\n';
  const edit={id,action:'put_file',requestId:randomUUID(),path,content,revision:1};
  const receipt=await write(source,edit);
  const chat={id,action:'message',requestId:randomUUID(),message:'Confirm parcel ownership.',revision:2};
  await write(source,chat);
  const expected=await command(source,owner,'vroom','show',id);
  await assert.rejects(backup(owner),denied);
  await provision(owner,key);
  try {
    await assert.rejects(backup(member),e=>denied(e) && e.stderr.includes('product owner'));
    await assert.rejects(command(source,owner,'vroom','backup',source,'unsafe'),denied);
    assert.deepEqual(await backup(owner),{action:'backup',product:'dispatch',rooms:1,revisions:3,files:1});
    const archiveFile=join(archive,'vroom-dispatch','workspace.vrb');
    const bytes=readFileSync(archiveFile);
    for (const text of [key,content,chat.message,id,user]) assert.ok(!bytes.includes(text));
    await assert.rejects(backup(owner),denied);
    await assert.rejects(restore(source,owner),denied);
    await assert.rejects(restore(fresh,member),e=>denied(e) && e.stderr.includes('product owner'));
    await provision(owner,randomBytes(32).toString('hex'));
    await assert.rejects(restore(fresh,owner),denied);
    await provision(owner,key);
    const changed=structuredClone(policy);
    changed.roles.other=['map_view'];
    writeFileSync(join(other,'harness.json'),JSON.stringify(changed));
    const approval=(await command(other,owner,'review')).approvalDigest;
    assert.notEqual(approval,owner.HASHSTACK_POLICY_SHA256);
    await assert.rejects(restore(other,{...owner,HASHSTACK_POLICY_SHA256:approval}),denied);
    assert.ok(!existsSync(join(other,'.hashstack','vroom.sqlite')));
    assert.ok(!existsSync(join(fresh,'.hashstack','vroom.sqlite')));
    // The final identity check runs inside BEGIN IMMEDIATE. Interrupt
    // that process while its rollback journal exists, then retry.
    if(process.platform!=='win32') {
      const journal=join(fresh,'.hashstack','vroom.sqlite-journal');
      const child=spawn(cli,['vroom','restore',archive,'dispatch','--root',fresh],
        {env:owner,stdio:'ignore',timeout:25000});
      let interrupted=false;
      watchIdentity(()=>{
        if(!interrupted && existsSync(journal)) interrupted=child.kill('SIGKILL');
      });
      try {
        const [code,signal]=await once(child,'exit');
        assert.ok(interrupted && code===null && signal==='SIGKILL');
        assert.ok(existsSync(journal));
      } finally {
        watchIdentity(undefined);
      }
    }
    const copies=await Promise.allSettled([restore(fresh,owner),restore(fresh,owner)]);
    assert.equal(copies.filter(x=>x.status==='fulfilled').length,1);
    assert.ok(denied(copies.find(x=>x.status==='rejected').reason));
    assert.deepEqual(copies.find(x=>x.status==='fulfilled').value,
      {action:'restore',product:'dispatch',rooms:1,revisions:3,files:1});
    assert.deepEqual(await command(fresh,owner,'vroom','show',id),expected);
    assert.equal((await command(fresh,owner,'vroom','file',id,path)).content,content);
    assert.deepEqual(await write(fresh,edit),receipt);
    assert.equal((await write(fresh,{...chat,revision:3,requestId:randomUUID()})).revision,4);
    await assert.rejects(restore(fresh,owner),denied);
    assert.deepEqual(await command(source,owner,'vroom','show',id),expected);
    // The remote target is a private TLS fixture. It receives a Chord
    // batch containing ciphertext, never OAuth credentials or plaintext.
    const remote=product('remote-restored');
    const broken=product('remote-invalid');
    const requests=[];
    let slot,reply='ok';
    const server=createServer({key:readFileSync(join(home,'key.pem')),cert:readFileSync(join(home,'cert.pem'))},
      async (req,res)=>{
        const finish=(status,body='')=>{res.writeHead(status);res.end(body);};
        if (req.headers.authorization!=='Bearer '+bearer || req.headers['pi-sync-protocol']!=='1')
          return finish(401);
        requests.push([req.method,req.url]);
        if (req.method==='PUT') {
          if (req.headers['content-type']!=='application/gzip') return finish(415);
          const parts=[];
          for await (const chunk of req) parts.push(chunk);
          if (slot) return finish(409,JSON.stringify({error:{code:'slot_taken',details:{to:1,device:'test'}}}));
          slot=Buffer.concat(parts);
          return finish(201);
        }
        if (req.method!=='GET') return finish(405);
        if (reply==='redirect') {
          res.writeHead(307,{location:'/forbidden'});
          return res.end();
        }
        if (reply==='corrupt') return finish(200,slot.subarray(0,slot.length-4));
        if (reply==='absent') return finish(404);
        return finish(200,slot);
      });
    server.listen(0,'127.0.0.1');
    await once(server,'listening');
    const endpoint='https://127.0.0.1:'+server.address().port;
    const radius=(root,action)=>command(root,owner,'vroom',action,'radius','verified');
    try {
      await assert.rejects(radius(source,'backup'),denied);
      await command(source,{...owner,HASHISH_RADIUS_GATEWAY:endpoint,HASHISH_RADIUS_SERVER_ID:'server1',
        HASHISH_RADIUS_TOKEN:bearer},'credential','store','vroom-radius');
      assert.equal((await radius(source,'backup')).revisions,3);
      const route=requests[0][1].split('?')[0];
      assert.ok(/^\/v1\/servers\/server1\/sync\/sessions\/vroom-[0-9a-f]{64}\/batches\/0$/.test(route));
      assert.deepEqual(requests[0],['PUT',route+'?to=1']);
      const line=gunzipSync(slot).toString();
      assert.ok(line.endsWith('\n') && line.split('\n').length===2);
      const commit=JSON.parse(line);
      assert.deepEqual([commit.v,commit.seq,commit.nextId,commit.writes.length],[2,1,2,1]);
      assert.equal(commit.writes[0].kind,'document.create');
      const sealed=Buffer.from(commit.writes[0].base.value,'base64');
      assert.equal(sealed.subarray(0,8).toString(),'VROOM01\n');
      for (const text of [key,bearer,content,chat.message,user,id]) assert.ok(!sealed.includes(text));
      await assert.rejects(radius(source,'backup'),e=>denied(e) && e.stderr.includes('already used'));
      for (reply of ['redirect','corrupt','absent']) {
        await assert.rejects(radius(broken,'restore'),denied);
        assert.ok(!existsSync(join(broken,'.hashstack','vroom.sqlite')));
      }
      reply='ok';
      assert.equal((await radius(remote,'restore')).revisions,3);
      assert.deepEqual(await command(remote,owner,'vroom','show',id),expected);
      assert.equal((await command(remote,owner,'vroom','file',id,path)).content,content);
      assert.deepEqual(await write(remote,edit),receipt);
      assert.equal(requests.length,6);
      assert.ok(requests.slice(2).every(([method,url])=>method==='GET' && url===route));
    } finally {
      server.close();
      await command(source,owner,'credential','erase','vroom-radius');
    }
    for (const [root,action] of [[source,'vroom.backup'],[fresh,'vroom.restore']]) {
      const {events}=await command(root,owner,'activity','--limit','500');
      assert.ok(events.some(e=>e.action===action && e.outcome==='success' && e.user===user));
      const audit=readFileSync(join(root,'.hashstack','audit.sqlite'));
      for (const text of [key,bearer,content,chat.message,archive,endpoint]) assert.ok(!audit.includes(text));
    }
  } finally {
    await command(source,owner,'credential','erase','vroom-backup');
  }
}
