// Stop the actual V process while a callback holds the lease or after a
// checkpoint commit. Recovery must need no process-local objects.
import assert from 'node:assert/strict';
import {spawn,spawnSync} from 'node:child_process';
import {mkdtempSync,realpathSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join,resolve} from 'node:path';
import test from 'node:test';

const windows=process.platform==='win32';
const program=resolve(process.env.HASHISH_TURN_FIXTURE || (windows?'bin/turn-restart.exe':'bin/turn-restart'));
const env=windows?{SystemRoot:process.env.SystemRoot,Path:process.env.PATH}:{};
const events=['model','tool','decide','stored','finish','answer','idle'];
const lines=text=>text.trim().split(/\r?\n/);

async function stop(root,point,expected=['resume-3-model',...events.slice(0,events.indexOf(point)+1)],args=[]) {
  const child=spawn(program,[root,'create',point,...args],{cwd:root,env,timeout:30000,windowsHide:true});
  let output='',errors='',killed=false;
  child.stdout.setEncoding('utf8').on('data',chunk=>{
    output+=chunk;
    if(!killed && /held\r?\n$/.test(output))killed=child.kill('SIGKILL');
  });
  child.stderr.setEncoding('utf8').on('data',chunk=>{errors+=chunk});
  const [code,signal]=await new Promise((resolve,reject)=>{
    child.once('error',reject);
    child.once('close',(code,signal)=>resolve([code,signal]));
  });
  assert.equal(errors,'');
  assert.equal(killed,true);
  assert.notEqual(code,0);
  if(!windows)assert.equal(signal,'SIGKILL');
  const printed=lines(output);
  const trace=args.length===0 ? printed.shift() : undefined;
  if (args.length===0) assert.match(trace,/^trace turn-[0-9a-f-]{36}:1$/);
  assert.deepEqual(printed,[...expected,'held']);
  return trace?.slice(6);
}

function resume(root,args=[]) {
  const child=spawnSync(program,[root,'write','none',...args],{cwd:root,env,encoding:'utf8',timeout:30000,windowsHide:true});
  assert.ifError(child.error);
  assert.equal(child.stderr,'');
  assert.equal(child.status,0);
  return lines(child.stdout);
}

for(const [point,checkpoint,offset] of [
  ['model','3-model',0],['tool','4-tools',1],['decide','5-afterTools',2],
  ['stored','6-hook',4],['finish','6-hook',4],['answer','7-model',5],['idle','8-idle',6],
]) {
  test('Resume at '+checkpoint+' after process loss at '+point,async()=>{
    const root=realpathSync(mkdtempSync(join(tmpdir(),'vroom-turn-')));
    try {
      const trace=await stop(root,point);
      const recovered=resume(root);
      const {spans,metrics}=JSON.parse(recovered.pop());
      assert.deepEqual(recovered,['resume-'+checkpoint,...events.slice(offset)]);
      const phases=events.slice(offset).filter(name=>name!=='stored' && name!=='idle');
      const expected={model:'model',tool:'tools',decide:'afterTools',finish:'hook',answer:'model'};
      assert.deepEqual(spans.map(s=>s.attributes.phase),phases.map(name=>expected[name]));
      for (const [i,span] of spans.entries()) {
        assert.equal(span.name,'pi.durable.phase');
        assert.equal(span.parentId,trace);
        assert.equal(span.traceId,trace);
        assert.equal(span.attributes.resumed,i===0);
        assert.equal(span.status.status,'ok');
      }
      const replay=spans.flatMap(s=>s.events).filter(e=>e.name==='pi.durable.replay');
      assert.deepEqual(replay.map(e=>e.attributes),point==='decide'?[{'tool.name':'review'}]:[]);
      const activity=metrics.filter(m=>m.name==='pi.durable.tasks.active');
      assert.equal(activity.reduce((n,m)=>n+m.sum,0),0);
      assert.equal(activity.reduce((n,m)=>n+m.count,0),phases.length?2:0);
      const completed=resume(root);
      assert.deepEqual(JSON.parse(completed.pop()),{spans:[],metrics:[]});
      assert.deepEqual(completed,['resume-8-idle','idle']);
    } finally {
      rmSync(root,{force:true,recursive:true,maxRetries:3});
    }
  });
}

const creation=['root-created','root-init','root-saved','revision-2','fork-created','fork-init','fork-saved'];
const args=['conversations'];
for(const point of creation.filter(name=>name!=='revision-2')) {
  test('Recover a conversation after process loss at '+point,async()=>{
    const root=realpathSync(mkdtempSync(join(tmpdir(),'vroom-agent-')));
    try {
      await stop(root,point,creation.slice(0,creation.indexOf(point)+1),args);
      const published=point==='fork-saved';
      const revision=point.startsWith('root')?2:published?5:4;
      const rootHooks=point.startsWith('root') && point!=='root-saved' ? creation.slice(0,2):[];
      assert.deepEqual(resume(root,args),[...rootHooks,'revision-'+revision,
        ...(published?[]:creation.slice(4)),'complete']);
      assert.deepEqual(resume(root,args),['revision-5','complete']);
    } finally {
      rmSync(root,{force:true,recursive:true,maxRetries:3});
    }
  });
}

const childSteps=['registered','model','applied','tool','answer','report','ack'];
for (const [point,remaining] of [
  ['registered',['model','applied','tool','answer','report','ack']],
  ['model',['model','applied','tool','answer','report','ack']],
  ['tool',['tool','answer','report','ack']],
  ['answer',['answer','report','ack']],
  ['report',['report','ack']],
  ['ack',[]],
]) {
  test('Recover a delegated task after process loss at '+point,async()=>{
    const root=realpathSync(mkdtempSync(join(tmpdir(),'vroom-child-')));
    try {
      const kind=['subagents'];
      await stop(root,point,childSteps.slice(0,childSteps.indexOf(point)+1),kind);
      assert.deepEqual(resume(root,kind),['registered',...remaining,'complete']);
      assert.deepEqual(resume(root,kind),['registered','complete']);
    } finally {
      rmSync(root,{force:true,recursive:true,maxRetries:3});
    }
  });
}

const replySteps=['first','reminder','requested','proposed','applied','tool','archived'];
for (const [point,remaining] of [
  ['first',['first','requested','applied','tool']],
  ['reminder',['requested','applied','tool']],
  ['requested',['requested','applied','tool']],
  ['proposed',['applied','tool']],
  ['tool',['tool']],
  ['archived',[]],
]) {
  test('Recover a structured reply after process loss at '+point,async()=>{
    const root=realpathSync(mkdtempSync(join(tmpdir(),'vroom-reply-')));
    try {
      const kind=['structured'];
      await stop(root,point,replySteps.slice(0,replySteps.indexOf(point)+1),kind);
      assert.deepEqual(resume(root,kind),[...remaining,'complete']);
      assert.deepEqual(resume(root,kind),['complete']);
    } finally {
      rmSync(root,{force:true,recursive:true,maxRetries:3});
    }
  });
}

const scriptSteps=['plan','applied','tool','finish','one','two','report'];
for (const [point,remaining] of [
  ['plan',scriptSteps],
  ['tool',['tool','finish','one','two','report']],
  ['finish',['finish','one','two','report']],
  ['one',['two','report']],
  ['two',['report']],
  ['report',[]],
]) {
  test('Recover a multi-call child script after process loss at '+point,async()=>{
    const root=realpathSync(mkdtempSync(join(tmpdir(),'vroom-messenger-')));
    try {
      const kind=['messenger'];
      await stop(root,point,scriptSteps.slice(0,scriptSteps.indexOf(point)+1),kind);
      assert.deepEqual(resume(root,kind),[...remaining,'complete']);
      assert.deepEqual(resume(root,kind),['complete']);
    } finally {
      rmSync(root,{force:true,recursive:true,maxRetries:3});
    }
  });
}

const coding=['created','handed','queued','failed','landed','admitted','generate','tools','answer','follow','idle'];
for (const [index,point] of coding.entries()) {
  test('Recover a coding session after process loss at '+point,async()=>{
    const root=realpathSync(mkdtempSync(join(tmpdir(),'vroom-coding-')));
    try {
      const kind=['coding'];
      await stop(root,point,coding.slice(0,index+1),kind);
      const callback=['generate','answer','follow'].includes(point);
      const remaining=coding.slice(callback?index:index+1).filter(name=>name!=='idle');
      assert.deepEqual(resume(root,kind),[...remaining,'complete']);
      assert.deepEqual(resume(root,kind),['complete']);
    } finally {
      rmSync(root,{force:true,recursive:true,maxRetries:3});
    }
  });
}
