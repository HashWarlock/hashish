// Reopen the real V process on both sides of each delivery and join.
import assert from 'node:assert/strict';
import {spawnSync} from 'node:child_process';
import {mkdtempSync,readFileSync,realpathSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join,resolve} from 'node:path';
import test from 'node:test';

const windows=process.platform==='win32';
const program=resolve(process.env.HASHISH_STORE_CLI || (windows?'bin/hashish.exe':'bin/hashish'));
const env=windows?{SystemRoot:process.env.SystemRoot,Path:process.env.PATH}:{};
const fixture=new URL('../../hashish/internal/durable/testdata/pi-task-session.json',import.meta.url);
const {cases}=JSON.parse(readFileSync(fixture,'utf8'));
const line=q=>(typeof q==='string'?q:JSON.stringify(q))+'\n';
const graph={op:'graph'},step={op:'step',requestId:'review'};
const accepted=result=>({result}),denied={error:'Request rejected'};
const event=(match,text)=>({op:'event',match,payload:{text}});
const start=cases[0].requests[0].request;

function workspace(t) {
  const root=realpathSync(mkdtempSync(join(tmpdir(),'vroom-park-')));
  t.after(()=>rmSync(root,{recursive:true,force:true,maxRetries:3}));
  return function run(mode,queries=[],options={}) {
    const {name='work',owner='harness',store='task-store',reject=false,extra=[],raw}=options;
    const p=spawnSync(program,['vroom',store,mode,name,owner,'--root',root,...extra],
      {env,cwd:root,input:raw??queries.map(line).join(''),windowsHide:true,encoding:'utf8',timeout:30000});
    assert.ifError(p.error);
    assert.doesNotMatch(p.stderr,/private-value|route-a|secret-input/);
    if(reject){
      assert.ok(p.status>0 && !p.stdout,'unexpected success '+mode);
      return;
    }
    assert.equal(p.status,0,p.stderr);
    return p.stdout.trim().split('\n').filter(Boolean).map(JSON.parse);
  };
}

test('Durable joins and signals agree with Pi after every restart',t=>{
  const run=workspace(t);
  let frames=0;
  for(const {name,requests} of cases) {
    for(const [i,{request,result,sequence}] of requests.entries()){
      const [reply,state]=run(i===0?'create':'write',[request,graph],{name});
      assert.deepEqual(reply,accepted(result),name+' command '+i);
      assert.equal(state.result.sequence,sequence);
      assert.doesNotMatch(JSON.stringify(state),/route-|main|topic|private|logUrl|report|input|memos|payload|checkpoint/);
      frames++;
    }
    const last=requests.at(-1);
    assert.deepEqual(run('read',[last.request,graph],{name}),
      [accepted(last.result),accepted({sequence:last.sequence,tasks:[]})]);
  }
  assert.equal(frames,72);
});

test('A matching webhook wakes only its addressed child and waiter',t=>{
  const run=workspace(t);
  const other=structuredClone(start);
  other.requestId='other';
  other.calls=other.calls.map(c=>({...c,match:c.match+'-other'}));
  const [a,b,seed]=run('create',[start,other,graph]);
  assert.deepEqual(a.result.children,{a:3,b:4});
  assert.deepEqual(b.result.children,{a:6,b:7});
  const [signal,repeat,quiet,unchanged]=run('write',[event('route-b','private-value'),
    event('route-b','again'),{...step,requestId:'other'},graph]);
  assert.deepEqual([signal,repeat,quiet],[accepted('delivered'),accepted('duplicate'),accepted(null)]);
  assert.deepEqual(unchanged.result.tasks,seed.result.tasks);
  assert.equal(unchanged.result.sequence,4);
  const [progress,intermediate]=run('write',[step,graph]);
  assert.deepEqual(progress.result.wake,{reason:'tasks',ended:[4]});
  assert.deepEqual(progress.result.task.on,[3]);
  assert.deepEqual(intermediate.result.tasks.map(n=>n.id),[2,3,5,6,7]);
  assert.deepEqual(intermediate.result.tasks.slice(-3),seed.result.tasks.slice(-3));
  const [again,closed,,final,noRepeat]=run('write',[step,event('route-b','repeat'),event('route-a','ok'),step,step]);
  assert.deepEqual([again,closed,noRepeat],[accepted(null),accepted('closed'),accepted(null)]);
  assert.deepEqual(final.result.task.done,[4,3]);
  assert.deepEqual(final.result.task.results,{a:'Durable objects: ok',b:'SQLite: private-value'});
  const [history]=run('read',[{op:'outbox',after:0,limit:20}],{store:'chord-store'});
  const changed=history.result.map(c=>c.writes.filter(w=>w.table==='harness:tasks'&&w.kind==='put').map(w=>w.row.id));
  assert.deepEqual(changed,[[],[2,3,4],[5,6,7],[4],[2,4],[3],[2,3]]);
  assert.ok(!JSON.stringify(history.result.at(-1)).includes('pi.signal.'));
});

test('Task ingress refuses ambiguous, unauthorized and malformed deliveries',t=>{
  const run=workspace(t);
  run('create',[],{reject:true,extra:['--policy','policy.json']});
  const [created]=run('create',[start]);
  run('create',[],{reject:true});
  run('replica',[],{reject:true});
  run('write',[],{reject:true,owner:'someone'});
  const valid=event('route-a','private-value');
  assert.deepEqual(run('read',[valid,step,start]),[denied,denied,denied]);
  const bad=[{...valid,token:'other'},{...valid,taskId:4},{...valid,owner:'other'},{...valid,match:''},
    '{"op":"event","match":"other","m\\u0061tch":"route-a","payload":{"text":"value"}}',
    '{"op":"event","match":"route-a","payload":{"text":"one","text":"two"}}',
    {...start,requestId:'reuse'},{...start,policy:'allSettled'},{...start,policy:'unknown'},
    {...start,requestId:'x',calls:Array(9).fill(start.calls[0])}];
  assert.deepEqual(run('write',bad),bad.map(()=>denied));
  const malformed=[null,[],42,{}, {text:false},{text:'untrusted',extra:1},{text:' '.repeat(30)}];
  assert.deepEqual(run('write',malformed.map(payload=>({...valid,payload}))),malformed.map(()=>accepted('invalid')));
  const [same,missing,quiet,state]=run('write',[start,event('other','x'),step,graph]);
  assert.deepEqual([same,missing,quiet],[created,accepted('not_found'),accepted(null)]);
  assert.equal(state.result.sequence,2);
  run('write',[],{raw:JSON.stringify(valid),reject:true});
  run('write',[],{raw:'x'.repeat(65537)+'\n',reject:true});
  assert.deepEqual(run('write',[valid,valid]),[accepted('delivered'),accepted('duplicate')]);
});

test('Recovery refuses inconsistent joins even in correctly committed storage rows',t=>{
  const run=workspace(t);
  const mutations=[
    rows=>rows[0].state.on.reverse(),
    rows=>rows[0].state.checkpoint.done=[4],
    rows=>rows[0].input.children=[3,3],
    rows=>rows[1].input.match=rows[2].input.match,
    rows=>rows[1].owner=99,
    rows=>rows[1].state.signals[0].key='elsewhere',
    rows=>rows[1].version++,
    rows=>rows[2].memos={'pi.signal.example.report/report':{version:1,value:{text:'x'},consumed:true}},
  ];
  for(const [i,mutate] of mutations.entries()){
    const name='invalid'+i;
    run('create',[start],{name});
    const storage={name,store:'chord-store'};
    const rows=run('read',[2,3,4].map(id=>({op:'task',id})),storage).map(r=>r.result);
    mutate(rows);
    const writes=rows.map(value=>({type:'task',value}));
    const [commit]=run('write',[{op:'commit',expectedSequence:2,batches:[writes]}],storage);
    assert.equal(commit.result.kind,'stored');
    run('write',[],{name,reject:true});
    run('read',[],{name,reject:true});
  }
});
