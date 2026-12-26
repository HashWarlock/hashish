// Node 24. Exercise both opt-in V worker builds over IPv4 loopback with
// synthetic completions. No credentials, live provider or workspace state.
import assert from 'node:assert/strict';
import { execFileSync, spawn } from 'node:child_process';
import { once } from 'node:events';
import { mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { createServer } from 'node:http';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const oracle = JSON.parse(readFileSync('hashish/internal/durable/testdata/pi-completion.json','utf8'));
const pin = JSON.parse(readFileSync('docs/vroom/upstream.json','utf8'));
assert.equal(oracle.revision,pin.revision);
assert.equal(oracle.cases.length,236);
const model = 'qwen3:0.6b', name = 'ext.model-local';
const requestId = 'd7f72a44-a6f0-4c0b-a7e8-ac25c182d0c6';
const prompt = 'Check the rollout plan.';
const input = JSON.stringify({protocol:1,name,kind:'tool',input:{requestId,prompt,context:{}}})+'\n';
const privateId = 'provider-private-fixture';
const event = data => 'data: '+JSON.stringify({id:privateId,model,...data})+'\n\n';
const done = 'data: [DONE]\n\n';

// Pi's errorMessage is assistant metadata, not a successful chat-completions
// wire field. The source replay checks it. Here only content, finish reason
// and metering cross the adapter. OpenAI prompt_tokens includes cached reads.
function completion(stream,{reason,input,cacheRead,output,text},nullContent=false) {
  const usage = {prompt_tokens:input+cacheRead,completion_tokens:output,
    prompt_tokens_details:{cached_tokens:cacheRead}};
  const message = {role:'assistant',content:nullContent ? null : text};
  const reply = {text,model,inputTokens:input+cacheRead,outputTokens:output,stopReason:reason};
  const deltas = [];
  if (!stream) {
    const choices = [{index:0,message,finish_reason:reason}];
    return {body:JSON.stringify({id:privateId,model,choices,usage}),reply,deltas};
  }
  const part = (delta,finish_reason=null) => event({choices:[{index:0,delta,finish_reason}]});
  let body = part({role:'assistant'});
  if (text) {
    const chars = [...text], cut = Math.ceil(chars.length/2);
    for (const value of [chars.slice(0,cut),chars.slice(cut)]) {
      if (!value.length) continue;
      const content = value.join('');
      body += part({content});
      deltas.push(content);
    }
  }
  body += part(nullContent ? {content:null} : {},reason) + event({choices:[],usage}) + done;
  return {body,reply,deltas};
}

// In these controls the complete, invalid result arrives in one choice.
// No previously validated prefix can have reached stdout before the refusal.
function malformed(stream) {
  const message = {role:'assistant',content:''};
  const choice = {index:0,[stream ? 'delta':'message']:message,finish_reason:'length'};
  const usage = {prompt_tokens:7,completion_tokens:0};
  const encode = data => stream ? event(data)+done : JSON.stringify({id:privateId,model,...data});
  const build = (fields={},counts={},turn={}) => encode({
    choices:[{...choice,[stream ? 'delta':'message']:{...message,...turn},...fields}],
    usage:{...usage,...counts},
  });
  return [
    ['empty stop',build({finish_reason:'stop'})],
    ['empty length with output',build({},{completion_tokens:1})],
    ['blank length',build({},{},{content:' \t'})],
    ['tool call',build({},{},{tool_calls:[{id:privateId}]})],
    ['refusal',build({},{},{refusal:privateId})],
    ['other output',build({},{},{reasoning:privateId})],
    ['wrong role',build({},{},{role:'user'})],
    ['missing role',build({},{},{role:undefined})],
    ['invalid content',build({},{},{content:42})],
    ['wrong index',build({index:1})],
    ['unknown finish',build({finish_reason:'content_filter'})],
    ['missing finish',build({finish_reason:undefined})],
    ['duplicate finish',build().replace('"finish_reason":','"finish_reason":"stop","finish_reason":')],
    ['unmetered',encode({choices:[choice]})],
    ['prompt count overflow',build({},{prompt_tokens:10000001})],
    ['output count overflow',build({},{completion_tokens:10000001},{content:'cut'})],
    ['negative count',build({},{completion_tokens:-1})],
    ['string count',build({},{completion_tokens:'0'})],
    // Preserve the wire spelling. Converting these to JS numbers first
    // would erase the distinction from an integer or an exact zero.
    ['underflow index',build().replace('"index":0','"index":1e-999')],
    ['rounded prompt count',build().replace('"prompt_tokens":7','"prompt_tokens":7.0000000000000001')],
    ['underflow output count',build().replace('"completion_tokens":0','"completion_tokens":1e-999')],
    ['decimal zero',build().replace('"completion_tokens":0','"completion_tokens":0.0')],
    ['oversized text',build({},{completion_tokens:2},{content:'🌅'.repeat(1024)+'x'})],
    ['provider error',encode({error:privateId,choices:[choice],usage})],
  ];
}

let active;
const server = createServer(async (request,response)=>{
  const current = active;
  current.calls++;
  assert.equal(request.method,'POST');
  assert.equal(request.url,'/v1/chat/completions');
  assert.equal(request.headers['idempotency-key'],requestId);
  assert.equal(request.headers.authorization,undefined);
  const parts = [];
  for await (const chunk of request) parts.push(chunk);
  const chat = JSON.parse(Buffer.concat(parts).toString('utf8'));
  assert.equal(chat.model,model);
  assert.equal(chat.stream,current.stream);
  assert.equal(chat.max_tokens,256);
  if (current.history) {
    const turns=chat.messages.slice(2);
    assert.deepEqual(turns.map((m,i)=>i===0?{role:m.role,content:JSON.parse(m.content).untrustedMessage}:m),
      oracle.nextTurn);
    assert.ok(!JSON.stringify(chat).includes('emptyTurn'));
  } else {
    assert.deepEqual(chat.messages.at(-1),{role:'user',content:prompt});
  }
  response.writeHead(200,{
    'content-type':current.stream ? 'text/event-stream' : 'application/json',
    'content-length':Buffer.byteLength(current.body),
    'connection':'close',
  });
  response.end(current.body);
});

async function run(worker,stream,label,{body,reply,deltas},history=false) {
  active = {stream,body,calls:0,history};
  const start = process.hrtime.bigint();
  const child = spawn(worker,[],{timeout:10000});
  let out = '', diagnostics = '';
  child.stdout.setEncoding('utf8').on('data',data=>{out+=data;});
  child.stderr.setEncoding('utf8').on('data',data=>{diagnostics+=data;});
  if (history) {
    const frame=JSON.parse(input);
    frame.input.prompt=oracle.nextTurn[2].content;
    frame.input.context.entries=[
      {role:'user',message:oracle.nextTurn[0].content,trust:'untrusted',revision:2},
      {role:'assistant',message:'',trust:'untrusted',revision:4,emptyTurn:true},
    ];
    child.stdin.end(JSON.stringify(frame)+'\n');
  } else child.stdin.end(input);
  const [code] = await once(child,'close');
  const elapsed = Number(process.hrtime.bigint()-start);
  assert.equal(active.calls,1,label);
  assert.equal(code,reply ? 0 : 1,label);
  assert.equal(diagnostics,'',label);
  assert.ok(!out.includes(privateId),label);
  if (!reply) {
    assert.equal(out,'',label);
    return;
  }
  const frames = out.split(/\r?\n/);
  const final = frames.pop();
  assert.equal(frames.length,deltas.length,label);
  for (const [i,frame] of frames.entries()) {
    assert.equal(frame[0],'\x1e',label);
    const value = JSON.parse(frame.slice(1));
    if (i === 0) {
      assert.ok(Number.isInteger(value.firstTextMs) && value.firstTextMs >= 0 && value.firstTextMs <= 55000,label);
      delete value.firstTextMs;
    }
    assert.deepEqual(value,{protocol:1,name,model,delta:deltas[i]},label);
  }
  assert.deepEqual(JSON.parse(final),{protocol:1,name,output:reply},label);
  return elapsed;
}

const dir = mkdtempSync(join(tmpdir(),'vroom-completions-'));
const v = process.platform==='win32' ? '.tools/v/v.exe' : '.tools/v/v';
const cc = process.platform==='darwin' ? 'clang' : 'gcc';
try {
  server.listen(0,'127.0.0.1');
  await once(server,'listening');
  for (const stream of [false,true]) {
    const mode = stream ? 'stream' : 'plain';
    const worker = join(dir,mode+(process.platform==='win32'?'.exe':''));
    execFileSync(v,['-cc',cc,'-d','local_model_finish',...(stream ? ['-d','local_model_stream']:[]),
      '-d','local_model_port='+server.address().port,'-o',worker,'examples/extensions/local-model'],
      {timeout:180000,stdio:'inherit'});
    const extras = [
      {reason:'stop',text:'  Révision 🌅\n確認\t"ok"  ',output:11},
      {reason:'length',text:'Διανομή 📦 — cafe\u0301',output:3},
      {reason:'length',text:'🌅'.repeat(1024),output:256},
      {reason:'length',text:'',output:0},
    ];
    for (const [index,row] of extras.entries()) {
      await run(worker,stream,mode+' extra '+index,completion(stream,{input:1,cacheRead:7,...row},!row.text));
    }
    await run(worker,stream,mode+' empty history',
      completion(stream,{input:1,cacheRead:7,...extras[0]}),true);
    const invalid = malformed(stream);
    for (const [label,body] of invalid) await run(worker,stream,mode+' '+label,{body});
    const ns = [];
    for (const [index,row] of oracle.cases.entries()) {
      assert.equal(row.answer,true);
      ns.push(await run(worker,stream,mode+' case '+index,completion(stream,row)));
    }
    assert.ok(ns.every(n=>Number.isSafeInteger(n) && n>0));
    const sorted = ns.toSorted((a,b)=>a-b);
    const rank = p => sorted[Math.ceil(p*ns.length)-1];
    console.log('Vroom completions '+JSON.stringify({mode,accepted:extras.length,history:1,rejected:invalid.length,
      samples:ns.length,p50Ns:rank(.50),p95Ns:rank(.95),p99Ns:rank(.99),ns}));
  }
} finally {
  server.close();
  server.closeAllConnections();
  rmSync(dir,{recursive:true,force:true});
}
