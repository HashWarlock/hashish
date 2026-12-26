// Local, private, disposable journals. No policy, network or credentials.
import assert from 'node:assert/strict';
import {spawn} from 'node:child_process';
import {once} from 'node:events';
import {linkSync,mkdirSync,mkdtempSync,readFileSync,readdirSync,realpathSync,rmSync,writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join,resolve} from 'node:path';
import {createInterface} from 'node:readline';
import test from 'node:test';

const windows=process.platform==='win32';
const program=resolve(windows?'bin/hashish.exe':'bin/hashish');
const fixtures=kind=>JSON.parse(readFileSync('hashish/internal/durable/testdata/pi-jsonl-'+kind+'.json','utf8'));
const sample=fixtures('commit').cases.find(c=>c.name==='interleaved-ordinals');
const status={op:'status'}, refresh={op:'refresh'}, current={op:'document',id:3,at:'current'};
const rejected={error:'Request rejected'};
const reply=result=>({result});
const commit={op:'commit',...sample.request};
const frame=object=>JSON.stringify(object)+'\n';

function workspace(t) {
  const root=realpathSync(mkdtempSync(join(tmpdir(),'hashish-live-')));
  const clients=new Set();
  t.after(async()=>{
    for(const client of clients) client.proc.kill();
    await Promise.all([...clients].map(c=>c.done));
    rmSync(root,{recursive:true,force:true,maxRetries:3});
  });
  function start(mode,name='room',...extra) {
    const proc=spawn(program,['vroom','live-store',mode,name,'--root',root,...extra],{
      cwd:root,windowsHide:true,timeout:30000,
      env:windows?{SystemRoot:process.env.SystemRoot,Path:process.env.PATH}:{},
    });
    const done=once(proc,'close');
    let errors='';
    proc.stderr.setEncoding('utf8').on('data',s=>{errors+=s});
    const lines=createInterface({input:proc.stdout,crlfDelay:Infinity})[Symbol.asyncIterator]();
    const client={proc,done,
      async request(request) {
        proc.stdin.write(typeof request==='string'?request+'\n':frame(request));
        const answer=await lines.next();
        assert.equal(answer.done,false,errors);
        return JSON.parse(answer.value);
      },
      async end(expected=0) {
        proc.stdin.end();
        const [code,signal]=await done;
        assert.equal(signal,null);
        assert.equal(code,expected,errors);
        if(expected===0) assert.equal(errors,'');
        else assert.match(errors.trim(),/^hashish: [^\r\n]+$/);
        assert.doesNotMatch(errors,/hashish-live-|main\.jsonl|private-canary|doc-3\.jsonl/);
        assert.equal((await lines.next()).done,true);
      },
    };
    clients.add(client);
    proc.once('close',()=>clients.delete(client));
    return client;
  }
  function seed(name,files) {
    const path=join(root,name);
    mkdirSync(path,{mode:0o700});
    for(const [key,data] of Object.entries(files)) {
      assert.match(key,/^(?:main|(?:doc|task)-\d+)\.jsonl$/);
      writeFileSync(join(path,key),data,{mode:0o600,flag:'wx'});
    }
  }
  function snapshot(name='room') {
    const path=join(root,name);
    return Object.fromEntries(readdirSync(path).map(key=>[key,readFileSync(join(path,key),'utf8')]));
  }
  return {root,start,seed,snapshot};
}

test('live reader refresh, exclusive writer and process termination after a receipt',async t=>{
  const {start,snapshot}=workspace(t);
  const writer=start('create');
  assert.deepEqual(await writer.request(status),reply({readOnly:false,lastSequence:0,maintenancePending:false}));
  const create={op:'commit',expectedSequence:0,batches:[[{type:'conversation',value:{id:1}}]]};
  assert.deepEqual(await writer.request(create),reply({kind:'stored',stored:1,receipts:[[0,1]]}));
  const reader=start('read');
  assert.deepEqual(await reader.request(current),reply(null));
  await start('write').end(1);
  await start('create').end(1);
  assert.deepEqual(await reader.request(commit),rejected);
  assert.deepEqual(await reader.request({op:'mintId'}),rejected);
  assert.deepEqual(await writer.request(refresh),rejected);
  assert.deepEqual(await writer.request(create),rejected);
  assert.deepEqual(snapshot(),sample.files);
  assert.deepEqual(await writer.request(commit),reply({kind:'stored',stored:2,receipts:[[0,2],[1,3]]}));
  assert.ok(writer.proc.kill('SIGKILL'));
  const [code,signal]=await writer.done;
  assert.ok(signal==='SIGKILL'||(windows&&code!==0));
  assert.deepEqual(await reader.request(current),reply(null));
  assert.deepEqual(await reader.request(refresh),reply(3));
  const again=start('write');
  for(const [at,count] of [[2,0],['current',1]]) {
    const request={...current,at};
    const answer=await reader.request(request);
    assert.equal(answer.result.value.count,count);
    assert.deepEqual(await again.request(request),answer);
  }
  assert.deepEqual(await again.request(commit),rejected);
  assert.deepEqual(snapshot(),sample.reclaimed);
  assert.deepEqual(await again.request({op:'close'}),reply(null));
  await again.end();
  await reader.end();
});

test('live journals match all 175 reference queries in both access modes',async t=>{
  const {start,seed,snapshot}=workspace(t);
  let count=0;
  for(const {name,files,checks} of fixtures('query').stores) {
    seed(name,files);
    for(const mode of ['read','write']) {
      const session=start(mode,name);
      for(const {request,ok,value} of checks) {
        assert.deepEqual(await session.request(request),ok?reply(value):rejected,JSON.stringify(request));
        count++;
      }
      await session.end();
      if(mode==='read') assert.deepEqual(snapshot(name),files);
    }
  }
  assert.equal(count,350);
});

test('a failed refresh keeps the last good view and an incomplete confirmed sidecar fails closed',async t=>{
  const {root,start,seed,snapshot}=workspace(t);
  seed('room',sample.reclaimed);
  const reader=start('read');
  const prior=await reader.request(current);
  assert.equal(prior.result.value.count,1);
  writeFileSync(join(root,'room','doc-3.jsonl'),'');
  const damaged=snapshot();
  assert.deepEqual(await reader.request(refresh),rejected);
  assert.deepEqual(await reader.request(current),prior);
  await start('write').end(1);
  await start('read').end(1);
  assert.deepEqual(snapshot(),damaged);
  await reader.end();
});

test('live session rejects unsafe paths, hard links and ambiguous or stale frames',async t=>{
  const {root,start,seed,snapshot}=workspace(t);
  seed('room',sample.files);
  for(const name of ['../private-canary','room/private-canary','CON','room.']) await start('write',name).end(1);
  await start('write','room','--policy','private-canary').end(1);
  const writer=start('write');
  for(const invalid of [
    {...commit,expectedSequence:0},{op:'commit',batches:[]},{...status,path:'private-canary'},
    '{"op":"status","op":"mintId"}','{"op":"commit","expectedSequence":1.0,"batches":[]}',
    {op:'apply'},{op:'close',other:true},{...commit,name:'private-canary'},
  ]) assert.deepEqual(await writer.request(invalid),rejected);
  assert.equal((await writer.request(status)).result.lastSequence,1);
  await writer.end();
  assert.deepEqual(snapshot(),sample.files);
  linkSync(join(root,'room','main.jsonl'),join(root,'private-canary'));
  for(const mode of ['read','write']) await start(mode).end(1);
  assert.deepEqual(snapshot(),sample.files);
});
