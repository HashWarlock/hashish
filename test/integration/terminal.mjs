import assert from 'node:assert/strict';
import { execFile, spawn } from 'node:child_process';
import { once } from 'node:events';
import { createInterface } from 'node:readline';
import { randomUUID } from 'node:crypto';
import { fileURLToPath } from 'node:url';
import { isDeepStrictEqual } from 'node:util';

// Pipes must always produce plain UTF-8. Never attach the process error,
// transcript, credentials or diagnostics to a failed assertion.
export async function exerciseTerminal({cli, root, first, mapper, fork, secrets}) {
  const env = {...first, HASHSTACK_AGENT:'room_reader'};
  const {vrooms} = await mapper.post('vroom.read');
  const generated = vrooms.find(r=>r.title==='Product owner handoff');
  const reset = vrooms.find(r=>r.title==='Dispatch operations');
  assert.ok(generated && reset && generated.answerRevision > generated.readRevision);

  async function display(id, denied=false) {
    const args = ['vroom','terminal',...(id ? [id] : []),'--root',root];
    const {error,stdout,stderr} = await new Promise(resolve=>{
      execFile(cli,args,{env,encoding:'buffer',timeout:15000,maxBuffer:65536},
        (error,stdout,stderr)=>resolve({error,stdout,stderr}));
    });
    const decode = bytes=>new TextDecoder('utf-8',{fatal:true,ignoreBOM:true}).decode(bytes);
    const text = decode(stdout), diagnostic = decode(stderr);
    assert.ok(!secrets.test(text+diagnostic), 'Terminal exposed a credential');
    if (denied) {
      assert.ok(Number.isInteger(error?.code) && error.code>0, 'Expected terminal access denial');
      assert.equal(stdout.length,0,'Denied terminal emitted content');
      assert.ok(stderr.length<=1024 && !diagnostic.includes(root)
        && !vrooms.some(r=>diagnostic.includes(r.id) || diagnostic.includes(r.title)),
        'Terminal denial exposed private details');
      return;
    }
    assert.ok(!error && !stderr.length,'Terminal command failed');
    const lines = text.split(/\r?\n/).filter(Boolean);
    assert.ok(lines.every(line=>!/[\p{Cc}\u061c\u200e\u200f\u202a-\u202e\u2066-\u206f\ufeff\ufff9-\ufffb\p{Zl}\p{Zp}]/u.test(line)), 'Unexpected terminal control');
    return lines;
  }

  // Reuse the fork, post-reset review and model turns. The optional
  // performance fixture adds a 55-message room without extra writes here.
  const pages = [];
  for (const id of [fork,reset.id,generated.id]) {
    pages.push(await mapper.post('vroom.read',{id,entries:{limit:20}}));
  }
  assert.ok(pages[0].items.some(m=>m.sourceId===reset.id));
  assert.ok(pages[1].items.length && pages[1].items.every(m=>m.revision>reset.resetRevision));
  assert.ok(pages[2].items.some(m=>m.role==='assistant') && pages[2].items.some(m=>m.role==='user'));
  const bench = vrooms.find(r=>r.title==='Local benchmark');
  if (bench) {
    const recent = await mapper.post('vroom.read',{id:bench.id,entries:{limit:20}});
    assert.equal(recent.items.length,20);
    assert.equal(recent.items[0].id,recent.total-19);
    assert.ok(recent.more);
    pages.push(recent);
  }
  const before = await mapper.post('vroom.stats');
  const listed = vrooms.slice(0,20);
  const directory = ['Vroom  /  Room directory',`Showing ${listed.length} of ${vrooms.length} rooms`,
    ...listed.map(r=>`${r.id}  ${r.archived?'archived':'active'}  ${r.title}`)];
  assert.ok(isDeepStrictEqual(await display(),directory),'Unexpected terminal directory');
  for (const {id,revision,total,items} of pages) {
    const expected = [`Vroom  /  ${id}  /  revision ${revision}`,`Showing ${items.length} of ${total} messages`];
    for (const {id:ordinal,role,message} of items) {
      const chars = [...message.trim().replace(/\s+/gu,' ')];
      // A space at the cut should not separate the last word from the ellipsis.
      const snippet = chars.slice(0,180).join('').trimEnd()+(chars.length>180?'…':'');
      expected.push(`${ordinal}  ${role}  ${snippet}`);
    }
    const actual = await display(id);
    assert.ok(isDeepStrictEqual(actual,expected),
      'Unexpected terminal transcript line '+expected.findIndex((line,i)=>actual[i]!==line));
  }
  const after = await mapper.post('vroom.stats');
  assert.deepEqual(after.storage,before.storage);
  assert.deepEqual(after.usage,before.usage);
  const reads = (stats,action)=>stats.operations.find(op=>op.action===action)?.success ?? 0;
  assert.ok(reads(after,'vroom.list')>reads(before,'vroom.list'));
  assert.equal(reads(after,'vroom.entries')-reads(before,'vroom.entries'),pages.length);
  assert.ok(isDeepStrictEqual((await mapper.post('vroom.read')).vrooms,vrooms),
    'Terminal changed room state or private read marks');
  return async ()=>{
    await display(undefined,true);
    await display(generated.id,true);
  };
}

// Only fixed progress markers leave the PTY process. The synthetic writer
// is independent from the viewer and has no access to the terminal.
export async function exerciseTerminalBrowser({cli, root, first, mapper, block}) {
  const id = randomUUID();
  const write = (revision, message)=>mapper.post('vroom.write', {action:'message',
    id, revision, requestId:randomUUID(), message});
  await mapper.post('vroom.write', {action:'create', title:'Keyboard review',
    id, revision:0, requestId:randomUUID()});
  await write(1,'Review the rollout.');
  // An uneven two-page room exercises both page directions without relying
  // on the optional performance fixture.
  for (let i=2;i<=20;i++) await write(i,'Rollout check '+i);
  await write(21,'Waiting for checks.');
  const helper = fileURLToPath(new URL('./vroom-terminal.py',import.meta.url));
  const reader = spawn('python3',['-I',helper,cli,root,id],{
    stdio:['ignore','pipe','pipe'],timeout:55000,
    env:{...first,HASHSTACK_AGENT:'room_reader',TERM:'xterm-256color',NO_COLOR:'1'},
  });
  const exit = once(reader,'close');
  let stage = 'start', failure = '';
  reader.stderr.on('data',chunk=>{
    const at = String(chunk).match(/Terminal did not reach ([a-z0-9 ]+)/i);
    if (at) failure = at[1].slice(0,35);
  });
  try {
    for await (const line of createInterface({input:reader.stdout})) {
      if (line==='append' && stage==='start') await write(22,'Checks passed.');
      else if (line==='revoke' && stage==='append') block(true);
      else assert.ok(line==='closed' && stage==='revoke','Unexpected terminal event');
      stage = line;
    }
    const [code] = await exit;
    assert.ok(code===0 && stage==='closed','Terminal check failed after '+stage+' '+failure);
  } finally {
    if (reader.exitCode===null) reader.kill();
    block(false);
  }
}
