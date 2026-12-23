// Node 24. Run only the pinned pipe codec and the upstream test's frame
// builder. No sandbox, action handler, transport or payload is started.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';

const [repo, mode] = process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length !== 4)
  throw Error('Usage: node scripts/vroom-pipe-conformance.mjs <pi-repository> --check|--write');
const {revision} = JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[0-9a-f]{40}$/);
function blob(path) {
  return execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',
    revision + ':packages/chord/' + path],{encoding:'utf8'});
}
const codec = blob('src/node/tui/pipe.ts');
const tests = blob('test/node/tui/pipe.test.ts');
const start = tests.indexOf('function frame('), stop = tests.indexOf('describe(',start);
assert.ok(start >= 0 && stop > start);
async function load(text) {
  const js = stripTypeScriptTypes(text,{mode:'strip'});
  return import('data:text/javascript;base64,' + Buffer.from(js).toString('base64'));
}
const {FrameReader, launcherFrame, startFrame, MAX_PIPE_FRAME, MAX_HEADER} =
  await load(codec + '\nexport { MAX_HEADER };\n');
const {frame} = await load('export ' + tests.slice(start,stop));
const hex = b => b.toString('hex');
const word = n => {
  const b = Buffer.alloc(4);
  b.writeUInt32BE(n);
  return b;
};

const outgoing = [];
for (const launcher of [
  {kind:'input',data:'y'},{kind:'input',data:'héllo 🗺\n'},{kind:'input',data:''},
  {kind:'resize',columns:132,rows:40},
  {kind:'socket_opened',socket:0},{kind:'socket_closed',socket:-1},
  {kind:'socket_message',socket:13,bytes:[0,1,255,128]},
  {kind:'socket_message',socket:Number.MAX_SAFE_INTEGER,bytes:[]},
  {kind:'reply',id:-7,value:null},{kind:'reply',id:14,value:{found:true,results:['three',2,null]}},
  {kind:'attached',id:4,name:'résumé "v2".txt',bytes:[255,0,254]},
  {kind:'attached',id:5,name:'empty',bytes:[]},
  {kind:'refused',id:8,message:'No permission.'},
  {kind:'refused',id:9,message:'One line\nNext tab\t“note”'},
]) {
  const wire = launcherFrame(launcher.bytes ? {...launcher,bytes:Uint8Array.from(launcher.bytes)} : launcher);
  outgoing.push({launcher,wire:hex(wire)});
}
for (const [start,source] of [
  [{base:'base-id',combined:'fixture',columns:100,rows:28,colors:'truecolor',mode:'dark',
    locales:['de-DE','en']},'Opaque fixture 🗺'],
  [null,''],
]) outgoing.push({start,source,wire:hex(startFrame(start,source))});

const incoming = [];
function parsed(bytes) {
  const result = new FrameReader().push(bytes);
  assert.equal(result.length,1);
  const row = result[0];
  return row.bytes ? {...row,bytes:Array.from(row.bytes)} : row;
}
function receive(header,body) {
  const bytes = frame(header,body);
  const expected = parsed(bytes);
  const reader = new FrameReader();
  const bytewise = Array.from(bytes).flatMap(b => reader.push(Buffer.from([b])));
  assert.deepEqual(bytewise,new FrameReader().push(bytes));
  incoming.push({wire:hex(bytes),expected});
}
receive({kind:'write'},Buffer.from('héllo'));
receive({kind:'socket_send',socket:1},Buffer.from([1,2,3]));
receive({kind:'request',id:7,request:{kind:'copy',text:'x'}});
receive({kind:'write'});
receive({kind:'write'},Buffer.from('efbbbf41f09f97ba00','hex'));
receive({kind:'write'},Buffer.from('f09f9880ff8080c345e282','hex'));
receive({kind:'socket_send',socket:Number.MIN_SAFE_INTEGER},Buffer.from([0,255,128]));
receive({kind:'socket_send',socket:0});
receive({kind:'socket_open',socket:Number.MAX_SAFE_INTEGER});
receive({kind:'socket_close',socket:-22,ignored:true},Buffer.from('ignored'));
for (const request of [
  {kind:'base'},{kind:'fetch',path:'scripts/demo'},{kind:'copy',text:''},
  {kind:'open',url:'https://example.invalid/demo'},{kind:'attach',path:'fixture.txt'},
  {kind:'copy',text:'東京',ignored:1},{kind:'attach',path:''},
]) receive({kind:'request',id:-2,request});
receive({kind:'outdated'});
for (const message of ['failed to start',null,undefined,false,42,{},['one',null,[2,3]]])
  receive({kind:'failed',message});
for (const code of [0,7,-22,Number.MAX_SAFE_INTEGER,undefined,null,'7',2.125,Number.MAX_SAFE_INTEGER+1])
  receive({kind:'exit',code});
const combined = Buffer.concat(incoming.map(r => Buffer.from(r.wire,'hex')));
assert.equal(new FrameReader().push(combined).length,incoming.length);

const invalid = [];
function refuse(name,bytes) {
  assert.throws(() => new FrameReader().push(bytes));
  invalid.push({name,wire:hex(bytes)});
}
for (const n of [0,1,2,3,MAX_PIPE_FRAME+1,0xffffffff]) refuse('length '+n,word(n));
refuse('empty JSON',Buffer.concat([word(4),word(0)]));
refuse('header beyond frame',Buffer.concat([word(5),word(2),Buffer.from('{')]));
refuse('malformed JSON',Buffer.concat([word(5),word(1),Buffer.from('{')]));
for (const [i,header] of [
  null,[],42,{},'write',{kind:'unknown'},{kind:'input'},{kind:'socket_open'},
  {kind:'socket_send',socket:'1'},{kind:'socket_close',socket:1.5},
  {kind:'socket_send',socket:true},{kind:'socket_open',socket:Number.MAX_SAFE_INTEGER+1},
  {kind:'socket_open',socket:Number.MIN_SAFE_INTEGER-1},
  {kind:'request',id:1},{kind:'request',id:null,request:{kind:'base'}},
  {kind:'request',id:1.25,request:{kind:'base'}},
  {kind:'request',id:1,request:null},{kind:'request',id:2,request:{kind:'unknown'}},
  {kind:'request',id:1,request:{kind:'fetch',path:false}},
  {kind:'request',id:1,request:{kind:'copy',text:5}},
  {kind:'request',id:1,request:{kind:'open',url:{}}},
  {kind:'request',id:1,request:{kind:'attach'}},
  {kind:'failed',message:{toString:'not a function'}},
].entries()) refuse('shape '+i,frame(header));

// Reconstruct large cases from lengths. Avoid a multi-megabyte fixture.
const limits = [];
const head = Buffer.from('{"kind":"socket_send","socket":7}');
for (const [header,body] of [
  [MAX_HEADER,0],[MAX_HEADER+1,0],
  [head.length,MAX_PIPE_FRAME-4-head.length],[head.length,MAX_PIPE_FRAME-3-head.length],
]) {
  const bytes = Buffer.alloc(8+header+body,32);
  bytes.writeUInt32BE(4+header+body,0);
  bytes.writeUInt32BE(header,4);
  head.copy(bytes,8);
  const accepted = header <= MAX_HEADER && bytes.length-4 <= MAX_PIPE_FRAME;
  if (accepted) assert.equal(new FrameReader().push(bytes)[0].bytes.length,body);
  else assert.throws(() => new FrameReader().push(bytes));
  limits.push({header,body,accepted});
}

const path = new URL('../hashish/internal/chord/testdata/pi-tui-pipe.json',import.meta.url);
const rows = values => values.map(row => JSON.stringify(row)).join(',\n    ');
const content = [
  '{',
  '  "revision": ' + JSON.stringify(revision) + ',',
  '  "frame_limit": ' + MAX_PIPE_FRAME + ',',
  '  "header_limit": ' + MAX_HEADER + ',',
  '  "outgoing": [\n    ' + rows(outgoing) + '\n  ],',
  '  "incoming": [\n    ' + rows(incoming) + '\n  ],',
  '  "invalid": [\n    ' + rows(invalid) + '\n  ],',
  '  "limits": [\n    ' + rows(limits) + '\n  ]',
  '}',
  '',
].join('\n');
if (mode === '--write') writeFileSync(path,content);
else assert.equal(readFileSync(path,'utf8'),content,'Chord terminal pipe oracle changed');
console.log('Chord terminal pipe:',outgoing.length,'outgoing,',incoming.length,'incoming,',
  invalid.length,'invalid,',limits.length,'boundaries',mode);
