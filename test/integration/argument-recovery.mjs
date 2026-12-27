import {exerciseQueuedResets} from './queued-resets.mjs';
import assert from 'node:assert/strict';
import {execFile, spawn} from 'node:child_process';
import {createHash, randomUUID} from 'node:crypto';
import {once} from 'node:events';
import {chmodSync, cpSync, mkdirSync, readFileSync, writeFileSync} from 'node:fs';
import {createServer} from 'node:http';
import {basename, join} from 'node:path';
import {DatabaseSync} from 'node:sqlite';
import {setTimeout as delay} from 'node:timers/promises';
import {promisify} from 'node:util';

const run = promisify(execFile);
const read = path=>JSON.parse(readFileSync(path,'utf8'));
const model = 'qwen3:0.6b';
const callId = 'partial_private_7';
const start = '{"query":"dEpot dIrEc';
const pieces = [start,'ToRy","limit":','1','}'];
const hidden = /partial_private_7|dEpot dIrEc|toolPartial|toolDelta|toolRequestId/;
const event = data=>'data: '+JSON.stringify(data)+'\n\n';
const choice = (delta,finish_reason=null)=>event({model,choices:[{index:0,delta,finish_reason}]});
const finish = reason=>choice({},reason)+event({model,choices:[],usage:{prompt_tokens:11,completion_tokens:2}})+'data: [DONE]\n\n';
function fragment(argumentsText,index) {
  const identity=index===0 ? {id:callId,type:'function'} : {};
  const fn={...(index===0 ? {name:'find'} : {}),arguments:argumentsText};
  return choice({...(index===0 ? {role:'assistant'} : {}),tool_calls:[{index:0,...identity,function:fn}]});
}

// The first worker loses its process after a private checkpoint. The
// replacement receives the same request id, never a partial input or tool.
export async function startArgumentRecovery(t,{cli,home,session,user,secrets}) {
  const root=join(home,'partial-room'), directory=join(home,'partial-workers');
  cpSync('examples/dispatch',root,{recursive:true,filter:p=>basename(p)!=='.hashstack'});
  mkdirSync(directory,{mode:0o700});
  const calls=[];
  const held=Promise.withResolvers();
  let resetProvider;
  const server=createServer(async(req,res)=>{
    let raw='';
    for await (const part of req) raw+=part;
    res.writeHead(200,{'content-type':'text/event-stream'});
    if (resetProvider) return resetProvider(JSON.parse(raw),res);
    calls.push({key:req.headers['idempotency-key'],body:JSON.parse(raw)});
    if (calls.length===1) {
      res.write(fragment(start,0));
      held.resolve(res);
    } else if (calls.length===2) {
      res.write(fragment(start,0));
      await delay(250);
      res.end(pieces.slice(1).map((p,i)=>fragment(p,i+1)).join('')+finish('tool_calls'));
    } else {
      res.end(choice({role:'assistant',content:'Directory available.'})+finish('stop'));
    }
  });
  server.listen(0,'127.0.0.1');
  await once(server,'listening');
  t.after(()=>{server.closeAllConnections();server.close();});
  const worker=join(directory,'ext.model-local');
  await run('.tools/v/v',['-cc','gcc','-d','local_model_tools','-d','local_model_stream',
    '-d','local_model_port='+server.address().port,'-o',worker,'examples/extensions/local-model'],{timeout:120000});
  chmodSync(worker,0o700);
  const env={...session,HASHSTACK_AGENT:'mapper',HASHISH_EXTENSIONS_DIR:directory};
  const command=async(...args)=>{
    const {stdout,stderr}=await run(cli,[...args,'--root',root],{env,timeout:20000});
    assert.doesNotMatch(stdout+stderr,secrets);
    assert.doesNotMatch(stdout+stderr,hidden);
    return JSON.parse(stdout);
  };
  const policy=read('examples/harness/dispatch.json'), fragmentPolicy=read('examples/vroom/model.json');
  policy.principals[user]={agents:['mapper'],workflowOnly:false,audit:false};
  policy.extensions=fragmentPolicy.extensions;
  const manifest=policy.extensions['ext.model-local'];
  delete manifest.retry;
  manifest.maxToolCalls=1;
  manifest.streamToolCalls=true;
  manifest.digest='sha256:'+createHash('sha256').update(readFileSync(worker)).digest('hex');
  Object.assign(policy.skills,fragmentPolicy.skills);
  for(const group of ['tools','toolchains','productManagement']) policy[group].push(...fragmentPolicy[group]);
  policy.agents.mapper.push(...fragmentPolicy.agents.mapper);
  writeFileSync(join(root,'harness.json'),JSON.stringify(policy));
  env.HASHSTACK_POLICY_SHA256=(await command('review')).approvalDigest;
  const {id}=await command('vroom','create','Interrupted read');
  const file=join(root,'edit.json');
  writeFileSync(file,JSON.stringify({id,action:'tool_search',revision:1,requestId:randomUUID(),query:'literal',limit:1}));
  const load=await command('vroom','write',file);
  assert.deepEqual(load.result.details.loaded,['find']);
  const taskId=randomUUID();
  writeFileSync(file,JSON.stringify({id,revision:2,requestId:taskId,prompt:'Check the directory.',
    provider:'local_reply',includeTools:true,allowToolCalls:true}));
  await command('vroom','generate',file);
  const args=['vroom','run',id,taskId];
  const child=spawn(cli,[...args,'--root',root],{env,timeout:30000});
  const done=once(child,'close');
  let diagnostics='';
  for (const pipe of [child.stdout,child.stderr]) pipe.on('data',s=>diagnostics+=s);
  const response=await Promise.race([held.promise,done.then(()=>{throw Error('No tool stream started');})]);
  let live;
  try {
    for (let i=0;i<30;i++) {
      live=await command('vroom','show',id);
      if(live.entries.at(-1).action==='preview') break;
      await delay(50);
    }
    assert.equal(live.entries.at(-1).action,'preview');
    assert.equal(live.tasks[0].status,'running');
    assert.equal(live.messageCount,1);
    assert.equal(calls.length,1);
  } finally {
    child.kill('SIGKILL');
    const [,signal]=await done;
    response.end();
    assert.equal(signal,'SIGKILL');
    assert.doesNotMatch(diagnostics,hidden);
    assert.doesNotMatch(diagnostics,secrets);
  }
  await exerciseQueuedResets({command,file,choice,fragment,pieces,finish,listen:fn=>{resetProvider=fn;}});
  resetProvider=undefined;
  return async()=>{
    await delay(Math.max(0,live.tasks[0].leaseUntil-Date.now()+20));
    const settled=await command(...args);
    assert.equal(settled.tasks[0].status,'completed');
    assert.equal(settled.messageCount,2);
    assert.equal(settled.entries.filter(e=>e.action==='tool_intent').length,1);
    assert.equal(settled.entries.filter(e=>e.action==='tool_result').length,1);
    assert.equal(settled.entries.at(-1).message,'Directory available.');
    assert.deepEqual(await command(...args),settled);
    assert.equal(calls.length,3);
    assert.equal(calls[0].key,calls[1].key);
    assert.notEqual(calls[2].key,calls[1].key);
    assert.deepEqual(calls[0].body,calls[1].body);
    assert(calls.every(c=>c.body.stream===true));
    assert.equal(calls[2].body.messages.at(-2).tool_calls[0].function.arguments,pieces.join(''));
    assert.equal(calls[2].body.messages.at(-1).tool_call_id,callId);
    const db=new DatabaseSync(join(root,'.hashstack/vroom.sqlite'),{readOnly:true});
    try {
      const rows=db.prepare("SELECT revision,body FROM chord_versions WHERE object_id=? AND name LIKE 'interrupted-%'").all(id);
      assert.equal(rows.length,1);
      const saved=JSON.parse(rows[0].body);
      assert.equal(rows[0].revision,live.revision+1);
      assert.equal(saved.stopReason,'aborted');
      assert.equal(saved.attempt,1);
      assert.equal(saved.prefix,start);
      assert.deepEqual(saved.content,[{type:'toolCall',id:callId,name:'find',arguments:{query:'dEpot dIrEc'}}]);
    } finally {db.close();}
    const archive=await run(cli,['vroom','export',id,String(settled.revision),'--root',root],{env});
    assert.doesNotMatch(archive.stdout+archive.stderr,hidden);
    assert.doesNotMatch(readFileSync(join(root,'.hashstack/audit.sqlite'),'latin1'),hidden);
    console.log('Recovered one interrupted private tool block, one approved read and one answer');
  };
}
