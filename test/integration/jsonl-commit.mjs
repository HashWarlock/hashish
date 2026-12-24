// Node 24 and a built CLI. All stores and writes are synthetic and local.
import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import {
  linkSync, lstatSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, realpathSync,
  rmSync, symlinkSync, writeFileSync,
} from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import test from 'node:test';
import { promisify } from 'node:util';

const run = promisify(execFile);
const windows = process.platform === 'win32';
const cli = resolve(windows ? 'bin/hashish.exe' : 'bin/hashish');
const canary = 'private-commit-never-echo';
const main = 'main.jsonl';
const example = Object.fromEntries([main,'doc-3.jsonl'].map(name =>
  [name,readFileSync(join('examples/vroom/recovery',name),'utf8')]));
const request = readFileSync('examples/vroom/queries/commit.json','utf8');
const lookup = readFileSync('examples/vroom/queries/document.json','utf8');

function workspace(t) {
  const home = realpathSync(mkdtempSync(join(tmpdir(),'hashish-commit-')));
  t.after(() => rmSync(home,{recursive:true,force:true}));
  const root = join(home,'private-root');
  mkdirSync(root,{mode:0o700});
  return root;
}

function write(root,path,data) {
  const file = join(root,path);
  mkdirSync(dirname(file),{recursive:true,mode:0o700});
  writeFileSync(file,data,{mode:0o600,flag:'wx'});
}

function populate(dir,files) {
  for (const [name,bytes] of Object.entries(files)) {
    assert.match(name,/^(?:main|(?:doc|task)-(?:0|[1-9]\d*))\.jsonl$/);
    write(dir,name,bytes);
  }
}

function verify(dir,files) {
  const folder = lstatSync(dir);
  assert.ok(folder.isDirectory());
  if (!windows) assert.equal(folder.mode & 0o077,0);
  assert.deepEqual(readdirSync(dir).sort(),Object.keys(files).sort());
  for (const [name,bytes] of Object.entries(files)) {
    const path = join(dir,name);
    const info = lstatSync(path);
    assert.ok(info.isFile());
    assert.equal(info.nlink,1);
    if (!windows) assert.equal(info.mode & 0o077,0);
    assert.deepEqual(readFileSync(path),Buffer.from(bytes),name);
  }
}

async function command(root,...args) {
  const env = windows ? {SystemRoot:process.env.SystemRoot,Path:process.env.PATH} : {};
  return run(cli,['vroom',...args,'--root',root],{cwd:dirname(root),env,timeout:15000})
    .catch(error => {
      if (!Number.isInteger(error.code) || error.killed) throw error;
      return error;
    });
}

function success({code,stdout,stderr},label='command') {
  assert.equal(code ?? 0,0,label+' '+stderr);
  assert.equal(stderr,'');
  return JSON.parse(stdout);
}

function refused({code,stdout,stderr},label='command') {
  assert.equal(code,1,label);
  assert.equal(stdout,'');
  assert.match(stderr.trim(),/^hashish: [^\r\n]+$/);
  assert.ok(!stderr.includes(canary));
  assert.doesNotMatch(stderr,/private-root|hashish-commit-|main\.jsonl|doc-3\.jsonl|Map 🧭|Committed|checkpoint/);
}

function report(previousSequence,stored=1) {
  return {copied:true,previousSequence,lastSequence:previousSequence+stored,stored,
    receipts:Array.from({length:stored},(_,i) => [i,previousSequence+i+1])};
}

test('commit-store publishes exact Pi bytes or refuses the whole request, including accepted prefixes',async t => {
  const home = workspace(t);
  const fixture = JSON.parse(readFileSync('hashish/internal/durable/testdata/pi-jsonl-commit.json','utf8'));
  assert.equal(fixture.revision,'24110871cb139a4a4cfb77fcec32cc6ceb147708');
  assert.equal(fixture.cases.length,34);
  let prefixes = 0;
  for (const sample of fixture.cases) {
    assert.match(sample.name,/^[a-z0-9-]+$/);
    const root = join(home,sample.name);
    const source = join(root,'incoming/room');
    populate(source,sample.files);
    const data = JSON.stringify(sample.request);
    write(root,'requests/batch.json',data);
    const response = await command(root,'commit-store','incoming/room','requests/batch.json','copy');
    if (sample.refused) {
      if (sample.stored > 0) prefixes++;
      refused(response,sample.name);
      assert.deepEqual(readdirSync(root).sort(),['incoming','requests'],sample.name);
    } else {
      const expected = report(sample.request.expectedSequence,sample.stored);
      assert.deepEqual(expected.receipts,sample.receipts,sample.name);
      assert.deepEqual(success(response,sample.name),expected,sample.name);
      assert.deepEqual(readdirSync(root).sort(),['copy','incoming','requests'],sample.name);
      verify(join(root,'copy'),sample.reclaimed);
    }
    verify(source,sample.files);
    assert.equal(readFileSync(join(root,'requests/batch.json'),'utf8'),data);
  }
  assert.equal(prefixes,2);
});

async function recoverExample(root) {
  populate(join(root,'original'),example);
  write(root,'commit.json',request);
  write(root,'document.json',lookup);
  const recovery = success(await command(root,'recover-store','original','restored'));
  assert.equal(recovery.lastSequence,4);
  assert.equal(recovery.copied,true);
}

async function checkCount(root,dir,count,deltas) {
  const {result} = success(await command(root,'query-store',dir,'document.json'));
  assert.deepEqual(result.value,{count});
  assert.equal(result.version,2);
  assert.equal(result.deltasSinceBase,deltas);
}

test('commit example requires recovery and exact sequence, preserving the source and prior copy',async t => {
  const root = workspace(t);
  await recoverExample(root);
  const clean = Object.fromEntries(Object.keys(example).map(file =>
    [file,readFileSync(join(root,'restored',file),'utf8')]));
  const tail = example['doc-3.jsonl'].trimEnd().split('\n').at(-1);
  const torn = {...clean,[main]:clean[main]+'{"format":1'};
  const pending = {...clean,'doc-3.jsonl':clean['doc-3.jsonl']+tail+'\n'};
  populate(join(root,'torn'),torn);
  populate(join(root,'pending'),pending);
  const before = readdirSync(root).sort();
  for (const dir of ['original','torn','pending']) {
    refused(await command(root,'commit-store',dir,'commit.json','updated'));
    assert.deepEqual(readdirSync(root).sort(),before);
  }
  assert.deepEqual(success(await command(root,'commit-store','restored','commit.json','updated')),report(4));
  refused(await command(root,'commit-store','updated','commit.json','stale'));
  assert.deepEqual(readdirSync(root).sort(),[...before,'updated'].sort());
  await checkCount(root,'updated',4,2);
  await checkCount(root,'restored',3,1);
  verify(join(root,'restored'),clean);
  verify(join(root,'torn'),torn);
  verify(join(root,'pending'),pending);
  verify(join(root,'original'),example);
});

test('competing commits to one new name leave one complete store with matching main and sidecar data',async t => {
  const root = workspace(t);
  await recoverExample(root);
  const ids = [14,15];
  for (const id of ids) {
    const {expectedSequence,batches} = JSON.parse(request);
    batches[0][0].content.ops[0][2] = id;
    batches[0].push({type:'conversation',value:{id}});
    write(root,id+'.json',JSON.stringify({expectedSequence,batches}));
  }
  const attempts = await Promise.all(ids.map(id => command(root,'commit-store','restored',id+'.json','winner')));
  assert.deepEqual(attempts.map(result => result.code ?? 0).sort(),[0,1]);
  const winner = attempts.findIndex(result => !result.code);
  assert.deepEqual(success(attempts[winner]),report(4));
  refused(attempts[1-winner]);
  await checkCount(root,'winner',ids[winner],2);
  await checkCount(root,'restored',3,1);
  write(root,'rooms.json',JSON.stringify({op:'scanConversations',query:{},limit:5}));
  assert.deepEqual(success(await command(root,'query-store','winner','rooms.json')),
    {result:{items:[{id:1},{id:ids[winner]}]}});
});

test('commit-store enforces request size, batch bounds and strict JSON before publishing',async t => {
  const root = workspace(t);
  populate(join(root,'empty'),{[main]:''});
  const empty = n => JSON.stringify({expectedSequence:0,batches:Array.from({length:n},() => [])});
  const exact = empty(64).padEnd(64*1024);
  write(root,'exact.json',exact);
  const invalid = [
    empty(0),empty(65),exact+' ','[]','{}','{"batches":[[]]}',
    '{"expectedSequence":0,"batches":[[]],"batches":[[]]}',
    '{"expectedSequence":0,"batches":[[],null]}',
    JSON.stringify({expectedSequence:0,batches:[[]],extra:canary}),
    JSON.stringify({expectedSequence:0,batches:[[],[{type:canary}]]}),
    Buffer.concat([Buffer.from('{"expectedSequence":0,"batches":[[{"type":"conversation","value":{"id":1,"title":"'),
      Buffer.from([0xff]),Buffer.from('"}}]]}')]),
  ];
  invalid.forEach((bytes,i) => write(root,canary+i+'.json',bytes));
  const before = readdirSync(root).sort();
  for (let i=0; i<invalid.length; i++) refused(await command(root,'commit-store','empty',canary+i+'.json','copy'));
  refused(await command(root,'commit-store','empty','exact.json','copy','--policy',canary+'.json'));
  assert.deepEqual(readdirSync(root).sort(),before);
  assert.deepEqual(success(await command(root,'commit-store','empty','exact.json','copy')),report(0,64));
  const expected = Array.from({length:64},(_,i) =>
    JSON.stringify({format:1,type:'commit',seq:i+1,writes:[]})+'\n').join('');
  verify(join(root,'copy'),{[main]:expected});
  verify(join(root,'empty'),{[main]:''});
});

test('commit-store confines all paths and refuses links, occupied names and overwrites',async t => {
  const root = workspace(t);
  const outside = dirname(root);
  const raw = JSON.stringify({expectedSequence:0,batches:[[]]});
  populate(join(root,'input'),{[main]:''});
  populate(join(outside,'other'),{[main]:''});
  write(root,'valid.json',raw);
  write(root,'request.txt',raw);
  write(outside,'other/read.json',raw);
  write(outside,'independent.json',raw);
  linkSync(join(outside,'independent.json'),join(root,'hard.json'));
  symlinkSync(join(outside,'other'),join(root,'alias'),windows ? 'junction' : 'dir');
  mkdirSync(join(root,'existing'));
  write(root,'occupied',canary);
  const requests = ['../other/read.json',join(outside,'other','read.json'),'alias/read.json','hard.json','request.txt'];
  if (!windows) {
    symlinkSync(join(root,'valid.json'),join(root,'linked.json'));
    requests.push('linked.json');
  }
  const before = readdirSync(root).sort();
  for (const path of requests) refused(await command(root,'commit-store','input',path,'copy'));
  for (const path of ['alias','../other',join(outside,'other')]) {
    refused(await command(root,'commit-store',path,'valid.json','copy'));
  }
  for (const path of ['existing','occupied','input','alias','../escaped',join(outside,'escaped'),'input/nested','CON']) {
    refused(await command(root,'commit-store','input','valid.json',path));
  }
  assert.deepEqual(readdirSync(root).sort(),before);
  assert.deepEqual(readdirSync(outside).sort(),['independent.json','other','private-root']);
  assert.deepEqual(readdirSync(join(root,'existing')),[]);
  assert.deepEqual(readdirSync(join(outside,'other')).sort(),[main,'read.json']);
  assert.equal(readFileSync(join(root,'occupied'),'utf8'),canary);
  verify(join(root,'input'),{[main]:''});
});
