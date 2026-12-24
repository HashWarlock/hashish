// Node 24. Exercise two fresh V processes per synthetic request. The host
// checks timers separately, so no poll delay is included in these samples.
import assert from 'node:assert/strict';
import {execFileSync, spawn} from 'node:child_process';
import {once} from 'node:events';
import {mkdtempSync, rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join, resolve} from 'node:path';
import {fileURLToPath} from 'node:url';

const [binary,...extra] = process.argv.slice(2);
if (extra.length || binary==='') throw Error('Expected at most one worker executable');
const name = 'ext.model-wait';
const requestId = 'd7f72a44-a6f0-4c0b-a7e8-ac25c182d0c6';
const envelope = {protocol:1,kind:'tool',name};
const prompt = 'Review private fixture 🌅.\nWhat changed?';
const context = {evidence:[{id:'context-private'}],pollAfterMs:0};
const input = {requestId,prompt,context};
const start = JSON.stringify({...envelope,input});
const poll = JSON.stringify({...envelope,poll:{requestId}});
const cancel = JSON.stringify({...envelope,cancel:{requestId}});
const cancelled = JSON.stringify({protocol:1,name,cancelled:true});
const pending = JSON.stringify({protocol:1,name,deferred:{pollAfterMs:2000}});
const answer = JSON.stringify({protocol:1,name,output:{
  text:'Deferred review complete.',model:'demo.wait',inputTokens:10,outputTokens:3,
}});

function controls() {
  const bad = [];
  const add = (label,raw) => bad.push([label,raw+'\n']);
  for (const [stage,frame] of [['start',start],['poll',poll],['cancel',cancel]]) {
    for (const [label,raw] of [
      ['string protocol',frame.replace(':1,',':"1",')],
      ['rounded protocol',frame.replace(':1,',':1.00000000000000001,')],
      ['wrong kind',frame.replace('"tool"','"connector"')],
      ['wrong name',frame.replace(name,'ext.model-other')],
      ['duplicate name',frame.replace('"name":','"name":"wrong","name":')],
      ['missing ID',frame.replace('"requestId":','"id":')],
      ['duplicate ID',frame.replace('"requestId":','"requestId":"private","requestId":')],
      ['escaped duplicate ID',frame.replace('"requestId":','"requestId":null,"request\\u0049d":')],
      ['uppercase ID',frame.replace(requestId,requestId.toUpperCase())],
      ['malformed UUID',frame.replace(requestId,requestId.replace('-','_'))],
      ['nonhex ID',frame.replace(requestId,'z'+requestId.slice(1))],
      ['long ID',frame.replace(requestId,requestId+'0')],
      ['short ID',frame.replace(requestId,requestId.slice(1))],
      ['null ID',frame.replace(JSON.stringify(requestId),'null')],
      ['number ID',frame.replace(JSON.stringify(requestId),'1')],
      ['object ID',frame.replace(JSON.stringify(requestId),'{}')],
    ]) add(stage+' '+label,raw);
  }
  for (const mode of ['poll','cancel']) {
    for (const [field,value] of Object.entries({prompt,context,handle:'private-handle',
      command:'private-command',path:'private-location',pollAfterMs:0,input})) {
      add(mode+' with '+field,JSON.stringify({...envelope,[mode]:{requestId,[field]:value}}));
    }
    for (const packet of [null,[],false,requestId,1,{}]) {
      add('wrong '+mode+' shape',JSON.stringify({...envelope,[mode]:packet}));
    }
    add('start with '+mode,JSON.stringify({...envelope,input,[mode]:{requestId}}));
  }
  add('poll with cancel',JSON.stringify({...envelope,poll:{requestId},cancel:{requestId}}));
  add('duplicate cancel',cancel.replace('"cancel":','"cancel":{},"can\\u0063el":'));
  add('spoofed acknowledgement',cancel.replace('"cancel":','"cancelled":true,"cancel":'));
  add('duplicate poll',poll.replace('"poll":','"poll":{},"poll":'));
  add('duplicate input',start.replace('"input":','"input":{},"input":'));
  add('extra argument',JSON.stringify({...envelope,input:{...input,poll:{requestId}}}));
  add('invalid prompt',JSON.stringify({...envelope,input:{...input,prompt:42}}));
  add('invalid context',JSON.stringify({...envelope,input:{...input,context:[]}}));
  add('duplicate context member',start.replace('"id":','"id":null,"\\u0069d":'));
  add('two frames',start+'\n'+poll);
  add('trailing data',poll+' {}');
  add('oversized',poll.padEnd(65537));
  bad.push(['missing newline',poll],['invalid UTF-8',Buffer.concat([Buffer.from(poll),Buffer.from([255,10])])]);
  return bad;
}

async function invoke(worker,input) {
  const child = spawn(worker,[],{timeout:5000,windowsHide:true});
  let stdout = '', diagnostics = false;
  child.stdout.setEncoding('utf8').on('data',chunk=>{
    stdout += chunk;
    if (stdout.length>65536) child.kill();
  });
  child.stderr.on('data',()=>{diagnostics=true;});
  child.stdin.end(input);
  const [status,signal] = await once(child,'close');
  return {status,signal,stdout,diagnostics};
}

// Compare exact output bytes without repeating unexpected worker output in CI.
function check(child,expected,label) {
  assert.equal(child.signal,null,label+' process');
  assert.equal(child.status,expected ? 0 : 1,label+' exit');
  assert.ok(child.stdout===expected,label+' response');
  assert.ok(!child.diagnostics,label+' diagnostics');
}

const dir = binary ? undefined : mkdtempSync(join(tmpdir(),'vroom-deferred-'));
try {
  const suffix = process.platform==='win32' ? '.exe' : '';
  const worker = binary ? resolve(binary) : join(dir,name+suffix);
  if (!binary) {
    const root = fileURLToPath(new URL('../../',import.meta.url));
    const v = join(root,'.tools','v','v'+suffix);
    const cc = process.platform==='darwin' ? 'clang' : 'gcc';
    execFileSync(v,['-cc',cc,'-o',worker,'examples/extensions/deferred-model'],
      {cwd:root,timeout:180000,stdio:'inherit'});
  }
  check(await invoke(worker,start+'\r\n'),pending,'start CRLF');
  check(await invoke(worker,poll.padEnd(65536)+'\n'),answer,'poll at frame limit');
  // Repeated cancellation must acknowledge only the same ID-only control.
  const cancellations = [cancel+'\n',cancel+'\r\n',cancel.padEnd(65536)+'\n'];
  for (const raw of cancellations) check(await invoke(worker,raw),cancelled,'cancel');
  const invalid = controls();
  for (const [label,raw] of invalid) check(await invoke(worker,raw),'',label);
  const ns = [];
  for (let i=0; i<32; i++) {
    const id = requestId.slice(0,-2)+i.toString(16).padStart(2,'0');
    const begin = start.replace(requestId,id)+'\n', resume = poll.replace(requestId,id)+'\n';
    const before = process.hrtime.bigint();
    const first = await invoke(worker,begin), second = await invoke(worker,resume);
    const elapsed = Number(process.hrtime.bigint()-before);
    check(first,pending,'start');
    check(second,answer,'poll');
    ns.push(elapsed);
  }
  assert.ok(ns.every(n=>Number.isSafeInteger(n) && n>0));
  const sorted = ns.toSorted((a,b)=>a-b);
  const rank = p => sorted[Math.ceil(p*ns.length)-1];
  console.log('Vroom deferred '+JSON.stringify({samples:ns.length,rejected:invalid.length,cancelled:cancellations.length,
    p50Ns:rank(.50),p95Ns:rank(.95),p99Ns:rank(.99),ns}));
} finally {
  if (dir) rmSync(dir,{recursive:true,force:true});
}
