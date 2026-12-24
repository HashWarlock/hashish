// Node 24, a built Hashish CLI and disposable local stores. No credentials.
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import {
  closeSync, existsSync, linkSync, lstatSync, mkdirSync, mkdtempSync, openSync, readdirSync,
  readFileSync, readlinkSync, realpathSync, rmSync, symlinkSync, writeFileSync,
} from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { createInterface } from 'node:readline';
import test from 'node:test';

const windows = process.platform === 'win32';
const cli = resolve(windows ? 'bin/hashish.exe' : 'bin/hashish');
const canary = 'private-memory-never-echo';
const mint = {op:'mintId'}, apply = {op:'apply'}, close = {op:'close'};
const rejected = {error:'Request rejected'};
const reply = result => ({result});
const line = request => JSON.stringify(request)+'\n';
const batch = (...batches) => ({op:'commit',batches});
const prepare = (writes,seq) => ({op:'prepareCommit',writes,seq});
const room = id => ({type:'conversation',value:{id}});
const note = (id,data) => ({type:'entry',value:{id,conversationId:1,kind:'note',data}});
const find = id => ({op:'entry',id});
const read = id => ({op:'document',id,at:'current'});
const example = Object.fromEntries(['main.jsonl','doc-3.jsonl'].map(name =>
  [name,readFileSync(join('examples/vroom/recovery',name))]));

function workspace(t) {
  const home = realpathSync(mkdtempSync(join(tmpdir(),'hashish-memory-')));
  t.after(() => rmSync(home,{recursive:true,force:true}));
  const root = join(home,'private-root');
  mkdirSync(root,{mode:0o700});
  return root;
}

function store(root,source,files) {
  assert.match(source,/^[a-z0-9-]+(?:\/[a-z0-9-]+)*$/);
  const dir = join(root,source);
  mkdirSync(dir,{mode:0o700,recursive:true});
  for (const [name,bytes] of Object.entries(files)) {
    assert.match(name,/^(?:main|(?:doc|task)-\d+)\.jsonl$/);
    writeFileSync(join(dir,name),bytes,{mode:0o600,flag:'wx'});
  }
}

// Include the working directory and the input tree. Do not follow links.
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

function command(root,...args) {
  return [cli,['vroom','memory-store',...args,'--root',root],{
    env:windows ? {SystemRoot:process.env.SystemRoot,Path:process.env.PATH} : {},
    cwd:dirname(root),timeout:20000,windowsHide:true,
  }];
}

async function run(root,input,{args=[],status=0,stdin='pipe',stdout='pipe'}={}) {
  const [program,argv,options] = command(root,...args);
  const child = spawn(program,argv,{...options,stdio:[stdin,stdout,'pipe']});
  const done = once(child,'close');
  let data = '',errors = '',writeError;
  child.stdout?.setEncoding('utf8').on('data',chunk => {data += chunk});
  child.stderr.setEncoding('utf8').on('data',chunk => {errors += chunk});
  child.stdin?.on('error',error => {writeError = error}).end(input);
  const [exit,signal] = await done;
  assert.equal(signal,null);
  assert.equal(exit,status,errors);
  if (writeError && (status===0 || writeError.code!=='EPIPE')) throw writeError;
  if (status===0) assert.equal(errors,'');
  else assert.match(errors.trim(),/^hashish: [^\r\n]+$/);
  assert.ok(!errors.includes(canary));
  assert.doesNotMatch(errors,/private-root|hashish-memory-|main\.jsonl|doc-3\.jsonl/);
  assert.ok(!data.includes(canary));
  if (!data) return [];
  assert.ok(data.endsWith('\n'),'Expected a complete response line');
  return data.slice(0,-1).split('\n').map(raw => JSON.parse(raw));
}

async function conversation(root,requests,...args) {
  const responses = await run(root,requests.map(line).join(''),{args});
  assert.equal(responses.length,requests.length);
  return responses;
}

test('the examples stage an invisible entry and update a recovered document independently of its copy',async t => {
  const root = workspace(t);
  store(root,'input/room',example);
  const before = snapshot(dirname(root));
  const entry = note(2,'Release review');
  const request = name => readFileSync('examples/vroom/memory/'+name+'.jsonl');
  const plan = [
    {kind:'stored',stored:1,receipts:[[0,1]]},2,{seq:7,writes:[entry]},null,7,7,
    {entry:entry.value,commitSeq:7},null,
  ].map(reply);
  assert.deepEqual(await run(root,request('plan')),plan);
  const record = {id:3,kind:'plan',scope:{kind:'conversation',conversationId:1},
    history:'latest',fork:'current',createdAt:1};
  const original = {record,version:2,value:{count:3},deltasSinceBase:1};
  const expected = [
    original,{kind:'stored',stored:2,receipts:[[0,5],[1,6]]},
    {...original,value:{count:8},deltasSinceBase:2},
    {...original,record:{...record,id:5,scope:{kind:'conversation',conversationId:4},createdAt:5},
      deltasSinceBase:0},null,
  ].map(reply);
  assert.deepEqual(await run(root,request('copy'),{args:['input/room']}),expected);
  assert.deepEqual(await conversation(root,[mint,read(3),read(5)],'input/room'),[4,original,null].map(reply));
  assert.deepEqual(await conversation(root,[mint,find(2)]),[2,null].map(reply));
  assert.deepEqual(snapshot(dirname(root)),before);
});

test('two live sessions reply before EOF and never share edits, IDs or prepared state',async t => {
  const root = workspace(t);
  const before = snapshot(dirname(root));
  const clients = [];
  try {
    for (const name of ['Map 🧭','Plan 雪']) {
      const child = spawn(...command(root));
      const done = once(child,'close');
      let errors = '';
      child.stderr.setEncoding('utf8').on('data',chunk => {errors += chunk});
      child.stdin.on('error',error => {errors += error.message});
      const reader = createInterface({input:child.stdout,crlfDelay:Infinity})[Symbol.asyncIterator]();
      const ask = async request => {
        const data = Buffer.from(line(request));
        // Allow the UTF-8 code point to straddle writes.
        const at = data.findIndex(byte => byte>127)+1 || 2;
        child.stdin.write(data.subarray(0,at));
        child.stdin.write(data.subarray(at));
        const next = await reader.next();
        assert.equal(next.done,false,errors);
        return JSON.parse(next.value);
      };
      clients.push({name,child,done,ask,reader,errors:()=>errors});
    }
    await Promise.all(clients.map(async ({ask,name}) => {
      assert.deepEqual(await ask(mint),reply(2));
      const writes = [room(1),note(2,name)];
      assert.deepEqual(await ask(prepare(writes)),reply({seq:1,writes}));
    }));
    const [a,b] = clients;
    assert.deepEqual(await a.ask(apply),reply(1));
    assert.deepEqual(await b.ask(find(2)),reply(null));
    assert.deepEqual(await b.ask(apply),reply(1));
    for (const {name,ask,done,reader,errors} of clients) {
      assert.deepEqual(await ask(find(2)),reply({entry:note(2,name).value,commitSeq:1}));
      assert.deepEqual(await ask(close),reply(null));
      assert.deepEqual(await done,[0,null]);
      assert.equal((await reader.next()).done,true);
      assert.equal(errors(),'');
    }
  } finally {
    for (const {child} of clients) if (child.exitCode===null) child.kill();
    await Promise.allSettled(clients.map(c=>c.done));
  }
  assert.deepEqual(snapshot(dirname(root)),before);
});

test('a refused batch keeps earlier receipts, rolls back conflicting writes and skips the suffix',async t => {
  const root = workspace(t);
  const first = note(9,'Accepted');
  const replies = await conversation(root,[
    batch([room(1),first],[note(55,canary),room(9)],[note(99,canary)]),
    find(9),find(55),find(99),mint,batch([room(55)]),mint,
  ]);
  assert.deepEqual(replies,[
    {kind:'refused',stored:1,receipts:[[0,1]]},
    {entry:first.value,commitSeq:1},null,null,10,
    {kind:'stored',stored:1,receipts:[[0,2]]},56,
  ].map(reply));
});

test('discard, replacement and an intervening commit cannot publish an older preparation',async t => {
  const root = workspace(t);
  const discard = {op:'discard'};
  const old = [room(11)],current = [room(20)],stale = [room(35)];
  const responses = await conversation(root,[
    apply,prepare(old),discard,apply,mint,prepare(old),prepare(current,8),apply,apply,
    prepare(stale,40),batch([]),apply,{op:'scanConversations',query:{},limit:5},mint,
  ]);
  assert.deepEqual(responses,[
    rejected,reply({seq:1,writes:old}),reply(null),rejected,reply(2),reply({seq:1,writes:old}),
    reply({seq:8,writes:current}),reply(8),reply(8),reply({seq:40,writes:stale}),
    reply({kind:'stored',stored:1,receipts:[[0,9]]}),rejected,reply({items:[{id:20}]}),reply(21),
  ]);
});

test('the pinned MemoryStorage scenarios match Pi through the first close on each pipe',async t => {
  const root = workspace(t);
  const fixture = JSON.parse(readFileSync('hashish/internal/durable/testdata/pi-memory.json','utf8'));
  assert.equal(fixture.revision,'24110871cb139a4a4cfb77fcec32cc6ceb147708');
  const operations = new Set();
  let calls = 0;
  for (const {name,steps} of fixture.scenarios) {
    // After close the CLI exits. Native V tests exercise calls on a closed object.
    const end = steps.findIndex(c => c.request.op==='close');
    const session = end < 0 ? steps : steps.slice(0,end+1);
    const results = await conversation(root,session.map(c => c.request));
    for (const [i,c] of session.entries()) {
      operations.add(c.request.op);
      assert.deepEqual(results[i],c.error ? rejected : reply(c.result),name+' at step '+(i+1));
      calls++;
    }
  }
  assert.deepEqual([fixture.scenarios.length,calls,operations.size],[38,530,18]);
  assert.deepEqual(readdirSync(root),[]);
});

test('all 175 pinned reads match Pi when each store is opened just once',async t => {
  const root = workspace(t);
  const fixture = JSON.parse(readFileSync('hashish/internal/durable/testdata/pi-jsonl-query.json','utf8'));
  assert.equal(fixture.revision,'24110871cb139a4a4cfb77fcec32cc6ceb147708');
  for (const {name,files} of fixture.stores) store(root,name,files);
  const before = snapshot(dirname(root));
  let reads = 0;
  for (const {name,checks} of fixture.stores) {
    const results = await conversation(root,checks.map(c => c.request),name);
    assert.deepEqual(results,checks.map(c => c.ok ? reply(c.value) : rejected),name);
    reads += checks.length;
  }
  assert.equal(reads,175);
  assert.deepEqual(snapshot(dirname(root)),before);
});

test('all 34 pinned write scenarios preserve Pi receipt order and refusal boundaries',async t => {
  const root = workspace(t);
  const fixture = JSON.parse(readFileSync('hashish/internal/durable/testdata/pi-jsonl-commit.json','utf8'));
  assert.equal(fixture.revision,'24110871cb139a4a4cfb77fcec32cc6ceb147708');
  assert.equal(fixture.cases.length,34);
  for (const {name,files} of fixture.cases) store(root,name,files);
  const before = snapshot(dirname(root));
  for (const {name,request,stored,refused,receipts} of fixture.cases) {
    const next = request.expectedSequence+stored+1;
    // A second write checks that neither a refusal nor a skipped suffix consumed a sequence.
    assert.deepEqual(await conversation(root,[batch(...request.batches),batch([])],name),[
      reply({kind:refused ? 'refused' : 'stored',stored,receipts}),
      reply({kind:'stored',stored:1,receipts:[[0,next]]}),
    ],name);
  }
  assert.deepEqual(snapshot(dirname(root)),before);
});

test('the final safe ID can be issued only once and preparing a copy resolves a detached base',async t => {
  const root = workspace(t);
  store(root,'seed',example);
  const last = Number.MAX_SAFE_INTEGER;
  const record = {id:6,kind:'plan',scope:{kind:'conversation',conversationId:5},history:'latest',fork:'current'};
  const copy = {type:'document.copy',record,source:{id:3,at:'current'}};
  const content = {kind:'base',version:2,value:{count:3}};
  assert.deepEqual(await conversation(root,[
    prepare([room(5),copy]),read(6),apply,read(6),batch([room(last-1)]),mint,mint,{op:'conversation',id:last-1},
  ],'seed'),[
    reply({seq:5,writes:[room(5),{type:'document.create',record,content}]}),
    reply(null),reply(5),reply({record:{...record,createdAt:5},value:{count:3},version:2,deltasSinceBase:0}),
    reply({kind:'stored',stored:1,receipts:[[0,6]]}),reply(last),rejected,reply({id:last-1}),
  ]);
});

test('malformed input stays private and a rejected request does not end the stream',async t => {
  const root = workspace(t);
  const invalid = [
    '', 'null','[]','{}', '{"op":"mintId"}{}','{"op":"mintId","\\u006fp":"mintId"}',
    '{"op":"commit","batches":[[{"type":"conversation","value":{"id":5.0000000000000001}}]]}',
    '{"op":"prepareCommit","seq":0.999999999999999999,"writes":[]}',
    '{"op":"prepareCommit","seq":1e1,"writes":[]}',
    '{"op":"entry","id":2.0000000000000001}',
    '{"op":"mintId"}\r\r', '{"op":"mintId"}\0', '{"op":"mintId"}\x1a',
    JSON.stringify({op:'mintId',path:canary}),JSON.stringify({op:'save',destination:canary}),
    JSON.stringify(batch(...Array.from({length:65},()=>[]))),
    JSON.stringify({op:'scanEntries',query:{conversationId:1},limit:257}),
    '['.repeat(65)+']'.repeat(65),
    Buffer.concat([Buffer.from('{"op":"submissionByRequest","conversationId":1,"requestId":"'),
      Buffer.from([0xff]),Buffer.from('"}')]),
  ];
  const valid = batch(...Array.from({length:64},()=>[]));
  const input = Buffer.concat([
    ...invalid.flatMap(raw=>[Buffer.from(raw),Buffer.from('\n')]),
    Buffer.from([mint,batch(),valid,mint,close,mint].map(line).join('')),
  ]);
  assert.deepEqual(await run(root,input),[
    ...invalid.map(()=>rejected),reply(2),reply({kind:'stored',stored:0,receipts:[]}),
    reply({kind:'stored',stored:64,receipts:Array.from({length:64},(_,i)=>[i,i+1])}),reply(3),reply(null),
  ]);
  assert.deepEqual(readdirSync(root),[]);
});

test('request framing counts bytes, accepts LF and CRLF and stops on an oversized or torn frame',async t => {
  const root = workspace(t);
  const body = JSON.stringify({op:'submissionByRequest',conversationId:1,requestId:'🧭'});
  const exact = body+' '.repeat(65536-Buffer.byteLength(body));
  assert.equal(Buffer.byteLength(exact),65536);
  assert.deepEqual(await run(root,''),[]);
  assert.deepEqual(await run(root,exact+'\n'+exact+'\r\n'+line(mint)),[null,null,2].map(reply));
  for (const bad of [exact+' \n',exact+' \r\n',JSON.stringify(mint),canary+'\r']) {
    assert.deepEqual(await run(root,line(mint)+bad,{status:1}),[reply(2)]);
  }
  const path = join(root,'file.jsonl');
  writeFileSync(path,line(mint),{mode:0o600,flag:'wx'});
  const stdin = openSync(path,'r');
  try {
    assert.deepEqual(await run(root,undefined,{stdin}),[reply(2)]);
  } finally { closeSync(stdin); }
});

test('the seed remains inside the selected root and cannot be a link or a corrupt store',async t => {
  const root = workspace(t);
  const outer = dirname(root);
  store(root,'valid',example);
  store(outer,'external',example);
  store(root,'corrupt',{'main.jsonl':JSON.stringify({message:canary})+'\n'});
  symlinkSync(join(outer,'external'),join(root,'alias'),windows ? 'junction' : 'dir');
  mkdirSync(join(root,'hard'));
  linkSync(join(outer,'external','main.jsonl'),join(root,'hard','main.jsonl'));
  const before = snapshot(outer);
  const attempts = [['--policy',canary],['valid','--policy',canary],['../external'],[join(outer,'external')],
    ['valid/../valid'],['alias'],['hard'],['corrupt'],['missing']];
  for (const args of attempts) assert.deepEqual(await run(root,'',{args,status:1}),[],args.join(' '));
  assert.deepEqual(snapshot(outer),before);
});

if (process.platform==='linux' && existsSync('/dev/full')) {
  test('a short response write to a full output device fails even when the request succeeded',async t => {
    const root = workspace(t);
    const stdout = openSync('/dev/full','w');
    try {
      assert.deepEqual(await run(root,line(mint),{stdout,status:1}),[]);
    } finally { closeSync(stdout); }
  });
}
