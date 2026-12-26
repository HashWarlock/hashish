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
const streamErrors = JSON.parse(readFileSync('sdk/extension/testdata/pi-stream-errors.json','utf8'));
assert.equal(streamErrors.revision, oracle.revision);
const cases = [
  ...oracle.limits.map(row=>({...row,signal:'providerLimit'})),
  ...oracle.overflow.map(row=>({...row,signal:'contextOverflow'}))
];
assert.equal(cases.length,100);
assert.equal(oracle.overflow.filter(row=>row.limited).length,42);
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
// Pi uses a raw 413 as a size signal. Vroom requires an explicit diagnostic
// because a gateway's request-size error need not concern model context.
const context = JSON.stringify({error:{code:'context_length_exceeded',message:'private-fixture'}});
const both = JSON.stringify({error:{code:'insufficient_quota',message:'Prompt too long. private-fixture'}});
const positive = {httpStatus:400,contextOverflow:true};
const overflow = [
  ['bad request with context code',frame(context,400),positive],
  ['request size with context code',frame(context,413),{httpStatus:413,contextOverflow:true}],
  ['problem document',frame(context,400,'application/problem+json; charset=UTF-8'),positive],
  ['plain request size',frame('Request_too_large',413,'text/plain'),{httpStatus:413,contextOverflow:true}],
  ['split overflow',head(400)+'Transfer-Encoding: chunked\r\n\r\n'+chunk(context.slice(0,24))+
    chunk(context.slice(24))+'0\r\n\r\n',positive],
  ['boundary',frame(context.padStart(65536,' '),400),positive],
  ['plain bad request',frame('Invalid request',400,'text/plain'),{httpStatus:400}],
  ['empty 413',frame('',413),{httpStatus:413}],
  ['proxy size rejection',frame('Payload too large',413,'text/plain'),{httpStatus:413}],
  ['quota first',frame(both,400),{httpStatus:400}],
  ['quota on size rejection',frame(both,413),{httpStatus:413}],
  ['quota on transient status',frame(both,429),limited],
  ['billing on transient status',frame('Billing error. Prompt too long',503,'text/plain'),
    {httpStatus:503,providerLimit:true}],
  ['throttle',frame('Too many requests. Too many tokens',400,'text/plain'),{httpStatus:400}],
  ['unrelated status',frame(context,403),{httpStatus:403}],
  ['unsupported type',frame(context,400,'text/event-stream'),{httpStatus:400}],
  ['unsupported encoding',frame(context,413,'application/json; charset=utf-16'),{httpStatus:413}],
  ['untrusted flag',frame('{"contextOverflow":true,"httpStatus":413}',400),{httpStatus:400}],
  ['short diagnostic',frame(context,413,undefined,context.length+1),null],
  ['malformed diagnostic',frame(context.slice(0,-1),400),null],
  ['ambiguous diagnostic',frame('{"error":"Prompt too long","err\\u006fr":"Other"}',400),null],
  ['excessive length',frame(context,400,undefined,65537),null],
  ['invalid UTF-8',Buffer.concat([Buffer.from(head(413,'text/plain')+
    'Content-Length: 16\r\n\r\nPrompt too long'),Buffer.from([0xff])]),null]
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

// The adapter can send only one redacted interruption for a complete,
// transient stream error. A permanent failure never becomes a retry.
async function checkStreamErrors(worker) {
  const sse = (text, length) => frame(text,200,'text/event-stream',length);
  const event = detail => 'data: '+JSON.stringify({error:detail})+'\n\n';
  const interrupted = {interrupted:true};
  const ns = [];
  for (const [index, row] of streamErrors.cases.entries()) {
    const message = event({message:row.message});
    ns.push(await run(worker,'stream diagnostic '+index,sse(message),row.retry ? interrupted : null));
  }
  const retry = event({message:'private-fixture network error'});
  const typed = event({message:'private-fixture',type:'api_error'});
  const marked = 'event: error\n'+retry;
  const data = 'data: [DONE]\n\n';
  const checks = [
    ['marker and end',sse(marked+data),interrupted],
    ['typed',sse(typed),interrupted],
    ['plan code veto',sse(event({message:'overloaded',code:1308})),null],
    ['billing veto',sse(event({message:'billing',type:'api_error'})),null],
    ['context veto',sse(event({message:'prompt too long, network error'})),null],
    ['no message',sse(event({type:'api_error'})),null],
    ['unrecognized fields',sse(event({message:'timeout',retry:true})),null],
    ['invalid type',sse(event({message:'timeout',type:500})),null],
    ['duplicate',sse('data: {"error":{"message":"network error","mess\\u0061ge":"timeout"}}\n\n'),null],
    ['mixed',sse('data: {"error":{"message":"network error"},"choices":[]}\n\n'),null],
    ['second error',sse(retry+typed),null],
    ['second end',sse(marked+data+data),null],
    ['missing boundary',sse(retry.trimEnd()),null],
    ['short terminal error',sse(marked,Buffer.byteLength(marked)+1),null],
    ['unfinished chunk',head(200,'text/event-stream')+'Transfer-Encoding: chunked\r\n\r\n'+chunk(retry),null],
    ['split chunk',head(200,'text/event-stream')+'Transfer-Encoding: chunked\r\n\r\n'
      +chunk(marked.slice(0,19))+chunk(marked.slice(19))+'0\r\n\r\n',interrupted],
  ];
  for (const row of checks) await run(worker,...row);
  const sorted = ns.toSorted((a,b)=>a-b);
  const rank = p => sorted[Math.ceil(ns.length*p)-1];
  console.log('Vroom stream diagnostics', JSON.stringify({framing:checks.length,samples:ns.length,
    p50Ns:rank(.5),p95Ns:rank(.95),p99Ns:rank(.99),ns}));
}

// Exercise the actual V request parser and one redacted worker reply.
// Absolute dates use a fixed clock in the SDK test. This socket has a live clock.
async function checkDelayHeaders(worker,mode) {
  const fixture=JSON.parse(readFileSync('sdk/extension/testdata/pi-provider-delay.json','utf8'));
  assert.equal(fixture.revision,oracle.revision);
  const withHeaders=(headers,wire=frame('{}'))=>wire.replace('\r\n','\r\n'+headers);
  const ns=[];
  for(const [i,{ms,after,hint}] of fixture.cases.entries()){
    if(after.endsWith(' GMT')) continue;
    const headers=(ms?'ReTRY-AFter-MS: '+ms+'\r\n':'')+(after?'Retry-After: '+after+'\r\n':'');
    const expected=hint>60000 ? limited : hint ? {...transient,retryAfterMs:hint} : transient;
    ns.push(await run(worker,'delay '+i,withHeaders(headers),expected));
  }
  const h='Retry-After: 3\r\n';
  const delayed={httpStatus:429,retryAfterMs:3000};
  const checks=[
    ['duplicate lower bound',withHeaders(h+'retry-after: 4\r\n'),null],
    ['duplicated alternate',withHeaders('Retry-After-Ms: 2\r\nretry-after-ms: 3\r\n'),null],
    ['quota wins',withHeaders(h,frame(body)),limited],
    ['context wins',withHeaders(h,frame('prompt too long',429,'text/plain')),{httpStatus:429,contextOverflow:true}],
    ['nonretryable',withHeaders(h,frame('{}',403)),{httpStatus:403}],
    ['unsupported type',withHeaders(h,frame(body,429,'text/html')),delayed],
    ['missing body',withHeaders(h,frame('')),delayed],
    ['invalid JSON',withHeaders(h,frame('{')),null],
    ['body is not a header',frame('{"retryAfterMs":4000}'),transient],
    ['short with wait',withHeaders(h,frame('{}',429,undefined,20)),null],
    ['truncated error',withHeaders(h,chunked),null],
    ['chunked with wait',withHeaders(h,head()+'Transfer-Encoding: chunked\r\n\r\n'+chunk('{}')+'0\r\n\r\n'),delayed],
    ['trailing noise',withHeaders('Retry-After: 4s\r\n'),transient],
    ['expired date',withHeaders('Retry-After: Sun, 06 Nov 1994 08:49:37 GMT\r\n'),transient],
    ['distant date',withHeaders('Retry-After: '+new Date(Date.now()+86400000).toUTCString()+'\r\n'),limited],
  ];
  for(const row of checks) await run(worker,...row);
  const sorted=ns.toSorted((a,b)=>a-b);
  const rank=p=>sorted[Math.ceil(ns.length*p)-1];
  console.log('Vroom retry headers',JSON.stringify({mode,checks:checks.length,samples:ns.length,
    p50Ns:rank(.50),p95Ns:rank(.95),p99Ns:rank(.99),ns}));
}

async function checkFailureUsage(worker,mode) {
  const model='qwen3:0.6b';
  const usage={model,inputTokens:19,outputTokens:2};
  const details={error:{message:'private-fixture'},model,usage:{prompt_tokens:19,completion_tokens:2}};
  const valid=JSON.stringify(details);
  const checks=[
    ['explicit usage',frame(valid),{...transient,usage}],
    ['zero counts',frame(JSON.stringify({...details,usage:{prompt_tokens:0,completion_tokens:0,total_tokens:0}})),
      {...transient,usage:{model,inputTokens:0,outputTokens:0}}],
    ['receipt with hint',frame(valid).replace('Content-Length:','Retry-After-Ms: 2750\r\nContent-Length:'),
      {...transient,retryAfterMs:2750,usage}],
    ['quota veto',frame(JSON.stringify({...details,...JSON.parse(body)})),{...limited,usage}],
    ['context veto',frame(JSON.stringify({...details,...JSON.parse(context)}),400),{...positive,usage}],
    ['status only',frame(valid,403),{httpStatus:403}],
    ['wrong model',frame(valid.replace(model,'other')),null],
    ['decimal count',frame(valid.replace(':19',':19.0')),null],
    ['exponent count',frame(valid.replace(':19',':19e0')),null],
    ['incomplete pair',frame(valid.replace('"prompt_tokens":19,','')),null],
    ['duplicate key',frame(valid.replace(':19',':19,"prompt_tok\\u0065ns":10')),null],
    ['counter limit',frame(valid.replace(':19',':10000001')),null],
    ['inconsistent total',frame(valid.replace(':19',':19,"total_tokens":22')),null],
    ['foreign provider',frame(JSON.stringify({...details,provider:'someone'})),null],
    ['mixed choices',frame(JSON.stringify({...details,choices:[]})),null],
    ['truncated',frame(valid,429,undefined,valid.length+1),null],
  ];
  for(const row of checks) await run(worker,...row);
  console.log('Vroom failed usage',JSON.stringify({mode,checks:checks.length}));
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
    for (const row of overflow) await run(worker,...row);
    await checkDelayHeaders(worker,mode);
    await checkFailureUsage(worker,mode);
    if (streaming) await checkStreamErrors(worker);
    const ns = [];
    for (const [index,{status,body,limited,signal}] of cases.entries()) {
      const expected = limited ? {httpStatus:status,[signal]:true} : {httpStatus:status};
      ns.push(await run(worker,mode+' case '+index,frame(body,status),expected));
    }
    assert.ok(ns.length>0 && ns.every(n=>Number.isSafeInteger(n) && n>0));
    const sorted = ns.toSorted((a,b)=>a-b);
    const rank = p => sorted[Math.ceil(p*ns.length)-1];
    console.log('Vroom provider errors', JSON.stringify({mode,framing:framing.length,overflow:overflow.length,
      samples:ns.length,p50Ns:rank(.50),p95Ns:rank(.95),p99Ns:rank(.99),ns}));
  }
} finally {
  server.close();
  rmSync(dir,{recursive:true,force:true});
}
