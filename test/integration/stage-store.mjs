// Node 24. Publication tests use private temporary directories and synthetic stores.
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import {
  closeSync, existsSync, linkSync, lstatSync, mkdirSync, mkdtempSync, openSync, readdirSync, readFileSync, readlinkSync,
  realpathSync, rmSync, symlinkSync, writeFileSync,
} from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { createInterface } from 'node:readline';
import test from 'node:test';

const windows = process.platform==='win32';
const cli = resolve(windows ? 'bin/hashish.exe' : 'bin/hashish');
const canary = 'private-stage-never-echo';
const main = 'main.jsonl';
const example = Object.fromEntries([main,'doc-3.jsonl'].map(name =>
  [name,readFileSync(join('examples/vroom/recovery',name),'utf8')]));
const publish = expectedSequence => ({op:'publish',expectedSequence});
const published = (previousSequence,lastSequence,stored) => ({copied:true,previousSequence,lastSequence,stored});
const commit = (...batches) => ({op:'commit',batches});
const room = id => ({type:'conversation',value:{id}});
const read = (id,at='current') => ({op:'document',id,at});
const lines = (...requests) => requests.map(body => JSON.stringify(body)+'\n').join('');

function workspace(t) {
  const home = realpathSync(mkdtempSync(join(tmpdir(),'hashish-stage-')));
  t.after(() => rmSync(home,{recursive:true,force:true}));
  const root = join(home,'private-root');
  mkdirSync(root,{mode:0o700});
  return root;
}

function writeStore(folder,files) {
  mkdirSync(folder,{recursive:true,mode:0o700});
  for (const [name,raw] of Object.entries(files)) {
    assert.match(name,/^(?:main|(?:doc|task)-\d+)\.jsonl$/);
    writeFileSync(join(folder,name),raw,{mode:0o600,flag:'wx'});
  }
}

function snapshot(dir) {
  return readdirSync(dir).sort().map(name => {
    const path = join(dir,name);
    const stat = lstatSync(path);
    if (stat.isSymbolicLink()) return [name,readlinkSync(path)];
    if (stat.isDirectory()) return [name,snapshot(path)];
    assert.ok(stat.isFile());
    return [name,stat.mtimeMs,stat.nlink,readFileSync(path)];
  });
}

function verify(dir,files) {
  const folder = lstatSync(dir);
  assert.ok(folder.isDirectory());
  if (!windows) assert.equal(folder.mode & 0o077,0);
  assert.deepEqual(readdirSync(dir).sort(),Object.keys(files).sort());
  for (const [name,raw] of Object.entries(files)) {
    const file = join(dir,name);
    const stats = lstatSync(file);
    assert.ok(stats.isFile());
    assert.equal(stats.nlink,1);
    if (!windows) assert.equal(stats.mode & 0o077,0);
    assert.deepEqual(readFileSync(file),Buffer.from(raw),name);
  }
}

// A process may print provisional receipts before rejecting a later request.
// Only a successful terminal publish can return a copied flag.
async function session(root,args,input,{status=0,operation='stage-store',afterRead,stdout='pipe'}={}) {
  const child = spawn(cli,['vroom',operation,...args,'--root',root],{
    cwd:dirname(root),env:windows ? {SystemRoot:process.env.SystemRoot,Path:process.env.PATH} : {},
    timeout:20000,windowsHide:true,stdio:['pipe',stdout,'pipe'],
  });
  const done = once(child,'close');
  let errors = '',writeError;
  const values = [];
  child.stderr.setEncoding('utf8').on('data',chunk => {errors += chunk});
  child.stdin.on('error',error => {writeError = error});
  const reader = child.stdout ? createInterface({input:child.stdout,crlfDelay:Infinity}) : [];
  try {
    if (afterRead) child.stdin.write(lines(read(3)));
    else child.stdin.end(input);
    for await (const line of reader) {
      assert.ok(!line.includes(canary));
      const message = JSON.parse(line);
      assert.deepEqual(Object.keys(message),['result']);
      values.push(message.result);
      if (afterRead && values.length===1) {
        assert.deepEqual(message.result.value,{count:3});
        afterRead();
        child.stdin.end(input);
      }
    }
    const [exit,signal] = await done;
    assert.equal(signal,null);
    if (status!==null) assert.equal(exit,status,errors);
    if (writeError && (exit===0 || !['EPIPE','ECONNRESET'].includes(writeError.code))) throw writeError;
    if (exit===0) assert.equal(errors,'');
    else {
      assert.equal(exit,1);
      assert.match(errors.trim(),/^hashish: [^\r\n]+$/);
      assert.ok(!errors.includes(canary));
      assert.doesNotMatch(errors,/private-root|hashish-stage-|main\.jsonl|doc-3\.jsonl/);
      assert.ok(values.every(v => !v?.copied));
    }
    return {exit,values,errors};
  } finally {
    if (child.exitCode===null && child.signalCode===null) child.kill();
    await done;
  }
}

test('a publication keeps sequence gaps, drops unfinished input and reopens historical values',async t => {
  const root = workspace(t);
  const input = join(root,'incoming','room');
  writeStore(input,example);
  const before = snapshot(input);
  const script = readFileSync('examples/vroom/memory/publish.jsonl','utf8').replaceAll('\n','\r\n');
  const {values} = await session(root,['incoming/room','reviewed'],script+lines(publish(8)));
  assert.equal(values.length,8);
  assert.deepEqual(values[0].value,{count:3});
  assert.equal(values[1].seq,7);
  assert.deepEqual(values.slice(2,5),[7,7,{kind:'stored',stored:1,receipts:[[0,8]]}]);
  assert.deepEqual(values[5].value,{status:'draft'});
  assert.deepEqual(values[6].value,{status:'approved'});
  assert.deepEqual(values[7],published(4,8,2));
  const markers = readFileSync(join(root,'reviewed',main),'utf8').trimEnd().split('\n').map(s=>JSON.parse(s));
  assert.deepEqual(markers.map(m=>m.seq),[1,2,3,4,7,8]);
  const next = await session(root,['reviewed'],lines(read(3),read(4,6),read(4,7),read(4),{op:'mintId'}),
    {operation:'memory-store'});
  assert.deepEqual(next.values,[values[0],null,values[5],values[6],5]);
  assert.deepEqual(snapshot(input),before);
  assert.deepEqual(readdirSync(root).sort(),['incoming','reviewed']);
});

test('all 34 Pi commit cases publish exact reclaimed bytes or no directory, including partial refusals',async t => {
  const home = workspace(t);
  const fixture = JSON.parse(readFileSync('hashish/internal/durable/testdata/pi-jsonl-commit.json','utf8'));
  assert.equal(fixture.revision,'24110871cb139a4a4cfb77fcec32cc6ceb147708');
  let written = 0,refusedPrefixes = 0;
  for (const {name,files,request,receipts,stored,refused,reclaimed} of fixture.cases) {
    assert.match(name,/^[a-z0-9-]+$/);
    const root = join(home,name),source = join(root,'seed');
    writeStore(source,files);
    const before = snapshot(source);
    const last = request.expectedSequence+stored;
    const script = lines(commit(...request.batches),publish(last));
    const {values} = await session(root,['seed','saved'],script,{status:refused ? 1 : 0});
    if (refused) {
      assert.deepEqual(values,[],name);
      assert.deepEqual(readdirSync(root),['seed'],name);
      if (stored) refusedPrefixes++;
    } else {
      assert.deepEqual(values,[{kind:'stored',stored,receipts},published(request.expectedSequence,last,stored)],name);
      verify(join(root,'saved'),reclaimed);
      assert.deepEqual(readdirSync(root).sort(),['saved','seed'],name);
      written++;
    }
    assert.deepEqual(snapshot(source),before,name);
  }
  assert.deepEqual([fixture.cases.length,written,refusedPrefixes],[34,17,2]);
});

test('zero-edit copies retain committed writes, and a minted ID alone is never persisted',async t => {
  const root = workspace(t);
  const minted = await session(root,['empty'],lines({op:'mintId'},publish(0)));
  assert.deepEqual(minted.values,[2,published(0,0,0)]);
  verify(join(root,'empty'),{[main]:''});
  const again = await session(root,['empty'],lines({op:'mintId'}),{operation:'memory-store'});
  assert.deepEqual(again.values,[2]);
  writeStore(join(root,'seed'),example);
  const same = await session(root,['seed','clean'],lines(publish(4)));
  assert.deepEqual(same.values,[published(4,4,0)]);
  verify(join(root,'clean'),{[main]:example[main],
    'doc-3.jsonl':example['doc-3.jsonl'].split('\n').slice(2,4).join('\n')+'\n'});
  verify(join(root,'seed'),example);
});

test('only explicit publication at the current sequence succeeds, and close cancels the session',async t => {
  const root = workspace(t);
  const first = lines(commit([room(1)]));
  const pending = {op:'prepareCommit',writes:[room(2)]};
  const before = snapshot(dirname(root));
  const invalid = [
    '',first,first+lines(publish(0)),first+lines(publish(2)),
    first+lines(pending,publish(1)),first+lines({op:'publish'}),
    first+lines({op:'publish',expectedSequence:1,destination:canary},publish(1)),
    first+'{"op":"publish","expectedSequence":0.999999999999999999}\n',
    first+'{"op":"publish","expectedSequence":0,"\\u0065xpectedSequence":1}\n',
    first+JSON.stringify(publish(1)),first+' '.repeat(65537)+'\n',
    first+lines({op:'entry',id:canary},publish(1)),
    first+lines(commit([room(2)],[room(1)]),publish(2)),
  ];
  for (const script of invalid) {
    await session(root,['save'],script,{status:1});
    assert.deepEqual(snapshot(dirname(root)),before);
  }
  const cancel = await session(root,['save'],first+lines(pending,{op:'close'},publish(1)));
  assert.deepEqual(cancel.values,[{kind:'stored',stored:1,receipts:[[0,1]]},{seq:2,writes:[room(2)]},null]);
  assert.deepEqual(snapshot(dirname(root)),before);
  const saved = await session(root,['save'],first+lines(pending,{op:'discard'},publish(1)));
  assert.deepEqual(saved.values.at(-1),published(0,1,1));
  verify(join(root,'save'),{[main]:lines({format:1,type:'commit',seq:1,writes:[room(1)]})});
});

test('publication rechecks the original bytes and inventory after the session has opened',async t => {
  const root = workspace(t);
  const script = lines(commit([]),publish(5));
  for (const source of ['edit','addition']) {
    const dir = join(root,source);
    writeStore(dir,example);
    let after;
    const afterRead = () => {
      // Change only an uncommitted byte, leaving the recovered state unchanged.
      if (source==='edit') {
        const prior = example['doc-3.jsonl'];
        const changed = prior.replace('["count"],4','["count"],9');
        assert.notEqual(changed,prior);
        assert.equal(changed.length,prior.length);
        writeFileSync(join(dir,'doc-3.jsonl'),changed);
      } else writeFileSync(join(dir,'task-7.jsonl'),'',{flag:'wx',mode:0o600});
      after = snapshot(dir);
    };
    await session(root,[source,'saved'],script,{status:1,afterRead});
    assert.ok(after);
    assert.deepEqual(snapshot(dir),after);
    assert.ok(!readdirSync(root).includes('saved'));
  }
  assert.deepEqual(readdirSync(root).sort(),['addition','edit']);
});

test('source and destination stay confined to the selected root and cannot replace an existing path',async t => {
  const root = workspace(t),outer = dirname(root);
  writeStore(join(root,'seed'),example);
  writeStore(join(outer,'outside'),example);
  symlinkSync(join(outer,'outside'),join(root,'alias'),windows ? 'junction' : 'dir');
  writeStore(join(root,'hard'),{'doc-3.jsonl':example['doc-3.jsonl']});
  linkSync(join(outer,'outside',main),join(root,'hard',main));
  writeFileSync(join(root,'existing'),canary,{mode:0o600,flag:'wx'});
  const before = snapshot(outer);
  for (const source of ['../outside',join(outer,'outside'),'alias','hard','seed/../seed']) {
    await session(root,[source,'copy'],lines(publish(4)),{status:1});
  }
  for (const destination of ['../escape','alias','seed','existing','sub/nested','CON',join(outer,'absolute')]) {
    await session(root,['seed',destination],lines(publish(4)),{status:1});
  }
  await session(root,['seed','copy','--policy',canary],lines(publish(4)),{status:1});
  assert.deepEqual(snapshot(outer),before);
});

test('competing publishers leave a single complete checkpoint with matching main and sidecar files',async t => {
  const root = workspace(t);
  const attempts = await Promise.all([12,13].map(id=>{
    const record = {id,kind:'settings',scope:{kind:'session'}};
    const content = {kind:'base',version:1,value:{count:id}};
    const writes = [{type:'document.create',record,content}];
    return session(root,['winner'],lines(commit(writes),publish(1)),{status:null});
  }));
  assert.deepEqual(attempts.map(a=>a.exit).sort(),[0,1]);
  const index = attempts.findIndex(a=>a.exit===0);
  assert.deepEqual(attempts[index].values.at(-1),published(0,1,1));
  const id = 12+index;
  // A loser reaching the exclusive rename may leave one protected stage.
  // The adapter never unlinks a path another process could have replaced.
  const remaining = readdirSync(root).filter(name=>name!=='winner');
  assert.ok(remaining.length<=1);
  for (const name of remaining) {
    assert.match(name,/^\.vroom-recovery-[a-f0-9-]{36}$/i);
    const dir = join(root,name);
    const stage = lstatSync(dir);
    assert.ok(stage.isDirectory());
    if (!windows) {
      assert.equal(stage.uid,process.getuid());
      assert.equal(stage.mode & 0o077,0);
    }
    for (const file of readdirSync(dir)) {
      assert.ok([main,'doc-'+(25-id)+'.jsonl'].includes(file));
      const stat = lstatSync(join(dir,file));
      assert.ok(stat.isFile());
      if (!windows) {
        assert.equal(stat.uid,process.getuid());
        assert.equal(stat.mode & 0o077,0);
      }
    }
  }
  assert.deepEqual(readdirSync(join(root,'winner')).sort(),['doc-'+id+'.jsonl',main]);
  const reopened = await session(root,['winner'],lines(read(id),read(25-id)),{operation:'memory-store'});
  assert.deepEqual(reopened.values[0].value,{count:id});
  assert.equal(reopened.values[1],null);
});

if (process.platform==='linux' && existsSync('/dev/full')) {
  test('a failed output write distinguishes an aborted stage from a published copy with a lost receipt',async t => {
    const root = workspace(t);
    const stdout = openSync('/dev/full','w');
    try {
      const options = {status:1,stdout};
      const early = await session(root,['new'],lines(commit([]),publish(1)),options);
      assert.match(early.errors,/Cannot write memory store response/);
      assert.deepEqual(readdirSync(root),[]);
      const late = await session(root,['new'],lines(publish(0)),options);
      assert.match(late.errors,/Store published\. Cannot write receipt\. Verify the copy before use\./);
      verify(join(root,'new'),{[main]:''});
    } finally { closeSync(stdout); }
  });
}
