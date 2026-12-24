// Node 24 and a built CLI. No sign-in or Pi checkout is required.
import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import {
  linkSync, lstatSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, readlinkSync,
  realpathSync, rmSync, symlinkSync, writeFileSync,
} from 'node:fs';
import { tmpdir } from 'node:os';
import { basename, dirname, join, resolve } from 'node:path';
import test from 'node:test';
import { promisify } from 'node:util';

const run = promisify(execFile);
const windows = process.platform === 'win32';
const cli = resolve(windows ? 'bin/hashish.exe' : 'bin/hashish');
const canary = 'private-query-never-echo';
const source = 'incoming/room';
const example = Object.fromEntries(['main.jsonl','doc-3.jsonl'].map(name =>
  [name,readFileSync(join('examples/vroom/recovery',name))]));
const current = {op:'document',id:3,at:'current'};
const scope = {kind:'conversation',conversationId:1};
const record = {id:3,kind:'plan',scope,history:'latest',fork:'current',createdAt:1};
const document = {record,version:2,value:{count:3},deltasSinceBase:1};

function workspace(t) {
  const home = realpathSync(mkdtempSync(join(tmpdir(),'hashish-query-')));
  t.after(() => rmSync(home,{recursive:true,force:true}));
  const root = join(home,'private-root');
  mkdirSync(root,{mode:0o700});
  return root;
}

function write(root,path,bytes) {
  const file = join(root,path);
  mkdirSync(dirname(file),{recursive:true,mode:0o700});
  writeFileSync(file,bytes,{mode:0o600,flag:'wx'});
}

function store(root,dir,files) {
  for (const [name,bytes] of Object.entries(files)) {
    assert.match(name,/^(?:main\.jsonl|(?:task|doc)-(?:0|[1-9]\d*)\.jsonl(?:\.reclaim)?)$/);
    write(root,join(dir,name),bytes);
  }
}

// Include the requests, outside files and directory entries. Never follow a link.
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

// An undefined expectation is a refusal. A missing record is a successful null.
async function query(root,dir,request,expected,...flags) {
  const env = windows ? {SystemRoot:process.env.SystemRoot,Path:process.env.PATH} : {};
  const result = await run(cli,['vroom','query-store',dir,request,'--root',root,...flags],
    {cwd:dirname(root),env,timeout:15000}).catch(error => {
    if (!Number.isInteger(error.code) || error.killed) throw error;
    return error;
  });
  const {stdout,stderr} = result;
  assert.equal(result.code ?? 0,expected === undefined ? 1 : 0,request + ' ' + stderr);
  if (expected === undefined) {
    assert.equal(stdout,'');
    assert.match(stderr.trim(),/^hashish: [^\r\n]+$/);
    for (const secret of [canary,basename(root),request,dir,'doc-3.jsonl','main.jsonl']) {
      assert.ok(!stderr.includes(secret),'Diagnostic exposed private data');
    }
  } else {
    assert.equal(stderr,'');
    assert.deepEqual(JSON.parse(stdout),{result:expected},request);
  }
}

test('the three examples show committed values and historical metadata without exposing old content',async t => {
  const root = workspace(t);
  store(root,source,example);
  const cases = [
    ['document',current,document],
    ['scan-documents',{op:'scanDocuments',query:{scope,at:2},limit:5},{items:[record]}],
    ['scan-conversations',{op:'scanConversations',query:{},limit:1},{items:[{id:1}]}],
  ];
  for (const [name,request] of cases) {
    const raw = readFileSync('examples/vroom/queries/'+name+'.json');
    assert.deepEqual(JSON.parse(raw),request);
    write(root,'requests/'+name+'.json',raw);
  }
  write(root,'previous.json',JSON.stringify({...current,at:2}));
  write(root,'missing.json',JSON.stringify({...current,id:99}));
  const before = snapshot(dirname(root));
  for (const [name,,expected] of cases) await query(root,source,'requests/'+name+'.json',expected);
  await query(root,source,'previous.json',undefined);
  await query(root,source,'missing.json',null);
  assert.deepEqual(snapshot(dirname(root)),before);
});

test('offline query results match selected pinned Pi lookups, scans, cursors and refusals',async t => {
  const root = workspace(t);
  const fixture = JSON.parse(readFileSync('hashish/internal/durable/testdata/pi-jsonl-query.json','utf8'));
  assert.equal(fixture.revision,'24110871cb139a4a4cfb77fcec32cc6ceb147708');
  const rows = fixture.stores.flatMap(({name,files,checks}) => {
    assert.match(name,/^[a-z0-9-]+$/);
    store(root,name,files);
    return checks.map(check => ({...check,name}));
  });
  // V replays the complete fixture. Sample the process boundary to limit Windows startup overhead.
  const selection = new Set();
  function select(reason,predicate) {
    const match = rows.find(predicate);
    assert.ok(match,reason);
    selection.add(match);
  }
  for (const op of ['conversation','entry','task','submission','submissionByRequest','findLatestHeadMarker',
    'document','findDocument','scanConversations','scanEntries','scanTasks','scanSubmissions','scanDocuments']) {
    select(op,row => row.request.op === op && row.ok && row.value != null && row.value.items?.length !== 0);
  }
  select('successful miss',row => row.ok && row.value === null);
  select('inherited entry',row => row.value?.entry && row.request.conversationId != null &&
    row.request.conversationId !== row.value.entry.conversationId);
  select('historical delta',row => typeof row.request.at === 'number' && row.value?.deltasSinceBase > 0);
  for (const order of ['ascending','descending']) {
    select(order+' cursor',row => row.ok && row.request.cursor?.order === order);
  }
  for (const {name} of fixture.stores) select(name+' refusal',row => row.name === name && !row.ok);
  const jobs = Array.from(selection,({name,request,ok,value},index) => {
    assert.equal(value !== undefined,ok);
    const file = 'requests/query-'+index+'.json';
    write(root,file,JSON.stringify(request));
    return () => query(root,name,file,value);
  });
  const before = snapshot(dirname(root));
  for (let i=0; i<jobs.length; i+=2) await Promise.all(jobs.slice(i,i+2).map(job => job()));
  assert.deepEqual(snapshot(dirname(root)),before);
});

test('query requests require a bounded UTF-8 object and a supported read operation',async t => {
  const root = workspace(t);
  store(root,source,example);
  const exact = JSON.stringify(current).padEnd(64*1024);
  write(root,'exact.json',exact);
  const invalid = [
    exact+' ', '[]', 'null', '{"op":', JSON.stringify(current)+'{}',
    '{"op":"document","id":3,"\\u0069d":3,"at":"current"}',
    '{"op":"document","id":3.0000000000000001,"at":"current"}',
    JSON.stringify({...current,id:'3'}), JSON.stringify({...current,extra:canary}),
    JSON.stringify({op:'write',message:canary}),
    JSON.stringify({op:'scanConversations',query:{},limit:0}),
    Buffer.concat([Buffer.from('{"op":"submissionByRequest","conversationId":1,"requestId":"'),
      Buffer.from([0xff]),Buffer.from('"}')]),
  ];
  invalid.forEach((raw,i) => write(root,canary+'-'+i+'.json',raw));
  const before = snapshot(dirname(root));
  await query(root,source,'exact.json',document);
  for (let i=0; i<invalid.length; i++) await query(root,source,canary+'-'+i+'.json',undefined);
  await query(root,source,'exact.json',undefined,'--policy',canary+'.json');
  assert.deepEqual(snapshot(dirname(root)),before);
});

test('query confines both inputs to the selected root and rejects linked or corrupt sources',async t => {
  const root = workspace(t);
  const outside = dirname(root);
  store(root,source,example);
  store(outside,'outside',example);
  store(root,'corrupt',{'main.jsonl':JSON.stringify({message:canary})+'\n'});
  const raw = JSON.stringify(current);
  write(root,'read.json',raw);
  write(root,'request.txt',raw);
  write(outside,'outside/read.json',raw);
  write(outside,'independent.json',raw);
  linkSync(join(outside,'independent.json'),join(root,'hard.json'));
  symlinkSync(join(outside,'outside'),join(root,'alias'),windows ? 'junction' : 'dir');
  const requests = ['../outside/read.json',join(outside,'outside','read.json'),'incoming/../read.json',
    'hard.json','alias/read.json','request.txt','missing.json'];
  if (!windows) {
    symlinkSync(join(root,'read.json'),join(root,'link.json'));
    requests.push('link.json');
  }
  const before = snapshot(outside);
  for (const request of requests) await query(root,source,request,undefined);
  for (const dir of ['../outside',join(outside,'outside'),'alias','corrupt','incoming/../incoming/room']) {
    await query(root,dir,'read.json',undefined);
  }
  await query(root,source,'read.json',document);
  assert.deepEqual(snapshot(outside),before);
});
