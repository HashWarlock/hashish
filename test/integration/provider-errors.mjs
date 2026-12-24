// Node 24. One compiled V worker per mode, one fresh process and one real
// loopback POST per case. No live model, tokens or application state.
import assert from 'node:assert/strict';
import { execFileSync, spawn } from 'node:child_process';
import { once } from 'node:events';
import { mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { createServer } from 'node:net';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const oracle = JSON.parse(readFileSync('hashish/internal/durable/testdata/pi-retry.json','utf8'));
const cases = [...oracle.limits, ...oracle.overflow];
const requestId = 'd7f72a44-a6f0-4c0b-a7e8-ac25c182d0c6';
const input = JSON.stringify({protocol:1, name:'ext.model-local', kind:'tool',
  input:{requestId,prompt:'Check the monthly schedule',context:{}}})+'\n';

const head = (status=429,type='application/json') =>
  'HTTP/1.1 '+status+' Test\r\nContent-Type: '+type+'\r\n';
const frame = (body,status=429,type,length=Buffer.byteLength(body)) =>
  head(status,type)+'Content-Length: '+length+'\r\n\r\n'+body;
const chunk = part => Buffer.byteLength(part).toString(16)+'\r\n'+part+'\r\n';
const body = JSON.stringify({error:{type:'overloaded',message:'Monthly usage limit reached. private-fixture'}});
const cut = body.indexOf('usage')+2;
const chunked = head()+'Transfer-Encoding: chunked\r\n\r\n'+chunk(body.slice(0,cut))+chunk(body.slice(cut));
const limited = {httpStatus:429,providerLimit:true};
const transient = {httpStatus:429};
const framing = [
  ['chunked',chunked+'0\r\n\r\n',limited],
  ['short',frame(body,429,undefined,body.length+1),null],
  ['incomplete chunk',chunked,null],
  ['denied',frame(body,403),{httpStatus:403}],
  ['empty body',frame(''),transient],
  ['plain text',frame('out of budget',429,'text/plain; charset=utf-8'),limited],
  ['problem JSON',frame(body,429,'application/problem+json'),limited],
  ['unsupported media',frame(body,429,'text/html'),transient],
  ['oversized length',frame(body,429,undefined,65537),null],
  ['ambiguous framing',head()+'Transfer-Encoding: chunked\r\nContent-Length: 0\r\n\r\n',null],
  ['duplicate length',head()+'Content-Length: 0\r\nContent-Length: 0\r\n\r\n',null],
  ['malformed chunk',head()+'Transfer-Encoding: chunked\r\n\r\nxx\r\n'+body+'\r\n0\r\n\r\n',null],
  ['denied retry hint',frame('503 Please retry your request.',400,'text/plain'),{httpStatus:400}],
  ['limit boundary',frame(body.padStart(65536,' ')),limited],
];

let response, calls, streaming;
const server = createServer(socket=>{
  calls++;
  socket.on('error',error=>{ if (!['ECONNRESET','EPIPE'].includes(error.code)) throw error; });
  let pending = '';
  function read(data) {
    pending += data;
    const [headers,post] = pending.split('\r\n\r\n');
    if (!post || Buffer.byteLength(post)<Number(headers.match(/Content-Length:\s*(\d+)/i)[1])) return;
    socket.off('data',read);
    assert.match(headers,/^POST \/v1\/chat\/completions HTTP\/1\.1/);
    assert.equal(JSON.parse(post).stream,streaming);
    socket.end(response);
  }
  socket.on('data',read);
});

async function run(worker, name, wire, expected) {
  response = wire;
  calls = 0;
  const start = process.hrtime.bigint();
  const child = spawn(worker,[],{timeout:10000});
  let out = '', diagnostics = '';
  child.stdout.on('data',data=>{out+=data;});
  child.stderr.on('data',data=>{diagnostics+=data;});
  child.stdin.end(input);
  const [code] = await once(child,'close');
  const elapsed = Number(process.hrtime.bigint()-start);
  assert.equal(calls,1,name);
  assert.equal(code,expected ? 0 : 1,name);
  assert.equal(diagnostics,'',name);
  if (expected) assert.deepEqual(JSON.parse(out),{protocol:1,name:'ext.model-local',failure:expected},name);
  else assert.equal(out,'',name);
  return elapsed;
}

server.listen(0,'127.0.0.1');
await once(server,'listening');
const dir = mkdtempSync(join(tmpdir(),'vroom-errors-'));
const v = process.platform==='win32' ? '.tools/v/v.exe' : '.tools/v/v';
const cc = process.platform==='darwin' ? 'clang' : 'gcc';
try {
  for (streaming of [false,true]) {
    const mode = streaming ? 'stream' : 'plain';
    const worker = join(dir,mode+(process.platform==='win32'?'.exe':''));
    execFileSync(v,['-cc',cc,...(streaming?['-d','local_model_stream']:[]),
      '-d','local_model_port='+server.address().port,'-o',worker,'examples/extensions/local-model'],
      {timeout:180000,stdio:'inherit'});
    for (const row of framing) await run(worker,...row);
    const ns = [];
    for (const [index,{status,body,limited}] of cases.entries()) {
      const expected = limited ? {httpStatus:status,providerLimit:true} : {httpStatus:status};
      ns.push(await run(worker,mode+' case '+index,frame(body,status),expected));
    }
    assert.ok(ns.length>0 && ns.every(n=>Number.isSafeInteger(n) && n>0));
    const sorted = ns.toSorted((a,b)=>a-b);
    const rank = p => sorted[Math.ceil(p*ns.length)-1];
    console.log('Vroom provider errors', JSON.stringify({mode,framing:framing.length,
      samples:ns.length,p50Ns:rank(.50),p95Ns:rank(.95),p99Ns:rank(.99),ns}));
  }
} finally {
  server.close();
  rmSync(dir,{recursive:true,force:true});
}
