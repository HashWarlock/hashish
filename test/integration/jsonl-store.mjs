// Node 24, from the repository root after building bin/hashish.
// Uses only the checked-in synthetic Pi fixture. No Pi checkout or sign-in.
import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import {
  linkSync, lstatSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, realpathSync,
  rmSync, symlinkSync, writeFileSync,
} from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import test from 'node:test';
import { promisify } from 'node:util';

const run = promisify(execFile);
const windows = process.platform === 'win32';
const cli = resolve(windows ? 'bin/hashish.exe' : 'bin/hashish');
const fixture = JSON.parse(readFileSync('hashish/internal/durable/testdata/pi-jsonl-recovery.json','utf8'));
const main = 'main.jsonl';
const canary = 'private-fixture-never-echo';

function workspace(t) {
  const home = realpathSync(mkdtempSync(join(tmpdir(),'hashish-store-')));
  t.after(() => rmSync(home,{recursive:true,force:true}));
  return home;
}

async function command(root,status,expected,...args) {
  const options = {env:windows ? {SystemRoot:process.env.SystemRoot,Path:process.env.PATH} : {},timeout:15000};
  const result = await run(cli,['vroom',...args,'--root',root],options).catch(error => {
    if (!Number.isInteger(error.code) || error.killed) throw error;
    return error;
  });
  const {stdout,stderr} = result;
  assert.doesNotMatch(stdout+stderr,/private-fixture-never-echo|Map 🧭|Alternative|checkpoint|requestId|payload/);
  assert.equal(result.code ?? 0,status,args.join(' ') + ' ' + stderr);
  if (status === 1) {
    assert.equal(stdout,'');
    assert.ok(stderr.trim().length > 0);
  } else {
    assert.equal(stderr,'');
    // An exact report excludes paths, identifiers, entries and task or document contents.
    assert.deepEqual(JSON.parse(stdout),expected,args.join(' '));
  }
}

function buffers(files,cutBytes = {}) {
  return Object.fromEntries(Object.entries(files).map(([file,text]) => {
    assert.match(file,/^(?:main|(?:doc|task)-\d+)\.jsonl(?:\.reclaim)?$/);
    return [file,Buffer.from(text).subarray(0,cutBytes[file])];
  }));
}

function populate(dir,files) {
  mkdirSync(dir,{recursive:true,mode:0o700});
  for (const [file,bytes] of Object.entries(files)) {
    writeFileSync(join(dir,file),bytes,{mode:0o600,flag:'wx'});
  }
}

function verifyFiles(dir,files) {
  const info = lstatSync(dir);
  assert.ok(info.isDirectory());
  if (!windows) assert.equal(info.mode & 0o077,0);
  assert.deepEqual(readdirSync(dir).sort(),Object.keys(files).sort());
  for (const [file,bytes] of Object.entries(files)) {
    const path = join(dir,file);
    const stat = lstatSync(path);
    assert.ok(stat.isFile());
    assert.equal(stat.nlink,1);
    if (!windows) assert.equal(stat.mode & 0o077,0);
    assert.deepEqual(readFileSync(path),bytes,file);
  }
}

const size = files => Object.values(files).reduce((sum,bytes) => sum+bytes.length,0);
// Classify the removed complete records from the fixture's publication points,
// independently of the CLI's retention and confirmation logic.
const reclaimed = {
  'terminal-task-before-reclamation':1,
  'latest-before-base-reclamation':2,
  'retire-and-recreate-before-reclamation':1,
  'terminal-and-retired-before-reclamation':3,
};
const unconfirmed = new Set(['orphaned-sidecar','unconfirmed-task-and-reclaim-file','unconfirmed-document-delta']);
function report({name,counts},input,output) {
  const commits = output[main].toString().split('\n').filter(Boolean).map(line => JSON.parse(line.replace(/^\uFEFF/,'')));
  let tornBytes = 0, leftoverReclaims = 0;
  for (const [file,bytes] of Object.entries(input)) {
    if (file.endsWith('.reclaim')) leftoverReclaims++;
    else tornBytes += bytes.length-1-bytes.lastIndexOf(10);
  }
  const needsRecovery = Object.entries(input).some(([file,bytes]) => !output[file]?.equals(bytes));
  return {
    format:'pi.durable.jsonl.v1',needsRecovery,commits:commits.length,
    lastSequence:commits.at(-1)?.seq ?? 0,counts,
    inputFiles:Object.keys(input).length,outputFiles:Object.keys(output).length,
    inputBytes:size(input),outputBytes:size(output),tornBytes,
    unconfirmedRecords:needsRecovery && unconfirmed.has(name) ? 1 : 0,
    reclaimedRecords:needsRecovery ? reclaimed[name] ?? 0 : 0,leftoverReclaims,
  };
}

test('offline JSONL inspection and copied recovery match the pinned Pi directories',async t => {
  const home = workspace(t);
  assert.equal(fixture.revision,'24110871cb139a4a4cfb77fcec32cc6ceb147708');
  assert.equal(fixture.cases.length,46);
  for (const sample of fixture.cases) {
    assert.match(sample.name,/^[a-z0-9-]+$/);
    const root = join(home,sample.name);
    const relative = 'incoming/room';
    const source = join(root,relative);
    const input = buffers(sample.files,sample.cutBytes);
    populate(source,input);
    const output = sample.ok ? buffers(sample.repaired) : undefined;
    const expected = sample.ok ? report(sample,input,output) : undefined;
    await command(root,!sample.ok ? 1 : expected.needsRecovery ? 2 : 0,expected,'inspect-store',relative);
    verifyFiles(source,input);
    assert.deepEqual(readdirSync(root),['incoming']);
    await command(root,sample.ok ? 0 : 1,sample.ok ? {...expected,copied:true} : undefined,
      'recover-store',relative,'restored');
    verifyFiles(source,input);
    assert.deepEqual(readdirSync(root).sort(),sample.ok ? ['incoming','restored'] : ['incoming']);
    if (sample.ok) {
      const destination = join(root,'restored');
      verifyFiles(destination,output);
      await command(root,0,report(sample,output,output),'inspect-store','restored');
      verifyFiles(destination,output);
    }
  }
});

test('offline recovery confines paths, refuses links and never overwrites existing output',async t => {
  const home = workspace(t);
  const root = join(home,'private');
  const clean = buffers(fixture.cases.find(c => c.name === 'fork-and-submission-replacements').files);
  populate(join(root,'source'),clean);
  populate(join(home,'outside'),clean);
  populate(join(root,'existing'),{[main]:Buffer.from(canary)});
  populate(join(root,'no-main'),{'notes.jsonl':Buffer.from(canary)});
  populate(join(root,'corrupt'),{[main]:Buffer.from(JSON.stringify({private:canary})+'\n')});
  writeFileSync(join(root,'occupied'),canary,{mode:0o600});
  const unsafe = ['../outside',join(home,'outside'),'source/../source','no-main','corrupt'];
  populate(join(root,'hardlink'),{});
  writeFileSync(join(root,'independent'),clean[main],{mode:0o600});
  linkSync(join(root,'independent'),join(root,'hardlink',main));
  unsafe.push('hardlink');
  symlinkSync(join(home,'outside'),join(root,'alias'),windows ? 'junction' : 'dir');
  unsafe.push('alias');
  if (!windows) {
    populate(join(root,'linked-member'),clean);
    symlinkSync(join(root,'occupied'),join(root,'linked-member','task-2.jsonl.reclaim'));
    unsafe.push('linked-member');
  }
  const before = readdirSync(root).sort();
  for (const source of unsafe) {
    await command(root,1,undefined,'inspect-store',source);
    await command(root,1,undefined,'recover-store',source,'new-copy');
    assert.deepEqual(readdirSync(root).sort(),before);
  }
  for (const target of ['../escaped',join(home,'absolute'),'source/nested','existing','occupied','source','alias']) {
    await command(root,1,undefined,'recover-store','source',target);
    assert.deepEqual(readdirSync(root).sort(),before);
  }
  assert.deepEqual(readdirSync(home).sort(),['outside','private']);
  verifyFiles(join(root,'source'),clean);
  verifyFiles(join(root,'existing'),{[main]:Buffer.from(canary)});
  assert.equal(readFileSync(join(root,'occupied'),'utf8'),canary);
  assert.deepEqual(readdirSync(join(home,'outside')),[main]);
  assert.deepEqual(readFileSync(join(home,'outside',main)),clean[main]);
});

test('the recovery example preserves the last committed version and ignores the uncommitted fifth record', async t=>{
  const root=workspace(t);
  const files=Object.fromEntries([main,'doc-3.jsonl'].map(name=>[name,readFileSync(join('examples/vroom/recovery',name))]));
  const sample=fixture.cases.find(c=>c.name==='latest-before-base-reclamation');
  const output=buffers(sample.repaired);
  const stats={...report(sample,files,output),unconfirmedRecords:1};
  populate(join(root,'source'),files);
  await command(root,2,stats,'inspect-store','source');
  await command(root,0,{...stats,copied:true},'recover-store','source','clean');
  verifyFiles(join(root,'source'),files);
  verifyFiles(join(root,'clean'),output);
  await command(root,0,report(sample,output,output),'inspect-store','clean');
});
