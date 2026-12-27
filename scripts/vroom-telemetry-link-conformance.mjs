// Execute the pinned Chord hosts, both senders, both facets and their text
// codec. Only the clock-free sample records and the link failure are staged.
import assert from 'node:assert/strict';
import {spawn} from 'node:child_process';
import {once} from 'node:events';
import {createInterface} from 'node:readline';
import {readFileSync,writeFileSync} from 'node:fs';
import {setImmediate} from 'node:timers/promises';
import {storeReference} from './vroom-store-reference.mjs';

const [repo,mode,driver]=process.argv.slice(2);
assert.ok(repo && ((process.argv.length===4 && ['--write','--check'].includes(mode))
  || (process.argv.length===5 && driver && mode==='--check')));
const {revision,hostKind,createHost,context,telemetryIngestFacet,TelemetryRecorder,
  memoryLinkPair,textCodec,sendPageTelemetry,sendWorkerTelemetry,carrierOf,parentOf}=
  await storeReference(repo,{telemetry:true});
const principal='sha256:'+'4'.repeat(64);
const sample='00000000-0000-4000-8000-000000000001';
const instance='00000000-0000-4000-8000-000000000002';

async function serving() {
  const sink=new TelemetryRecorder(()=>'server',32);
  const server=createHost({address:hostKind('server')(),principal:{kind:'server'},onError:()=>{}});
  const facet=telemetryIngestFacet({target:sink,admit:p=>p.kind==='page',
    workerHost:p=>p.kind==='worker'?'billing|jobs':undefined,
    principalAttributes:()=>({'chord.principal':principal})});
  await server.load([{name:'chord.telemetry',facet}],context);
  return {server,sink};
}

async function scenario(role) {
  const worker=role==='worker';
  const {server,sink}=await serving();
  const client=createHost({onError:()=>{}});
  await client.load([],context);
  const queue=new TelemetryRecorder(()=>'local',32);
  const sender=(worker?sendWorkerTelemetry:sendPageTelemetry)(client,queue,context);
  const history=[],frames=[];
  let cut=false;
  async function connect(){
    const [a,b]=memoryLinkPair();
    for(const link of [a,b]) {
      const send=link.send.bind(link);
      link.send=data=>{
        const f=JSON.parse(Buffer.from(data).toString('utf8'));
        frames.push(f);
        if(cut && link===a && f[0]==='r'){cut=false;link.close();return;}
        send(data);
      };
    }
    server.accept(a,{principal:{kind:role},codec:textCodec},context);
    client.connect(b,{principal:{kind:'server'},codec:textCodec},context);
    await setImmediate();
    return a;
  }
  function add(n){
    const id=(worker?'worker:':'browser:')+client.incarnation+':'+n;
    const spans=[{id,traceId:id,name:'invoice.check',startedMs:5,endedMs:8,
      attributes:{'chord.host':'untrusted',ok:true},status:{status:'ok'},events:[],links:[]}];
    const metrics=worker?[{name:'checks',kind:'counter',intervalMs:0,count:1,sum:1,min:1,max:1,attributes:{}}]:[];
    assert.equal(queue.ingest({spans,metrics}),1);
  }
  function note(){history.push([queue.queuedSpans,sink.queuedSpans]);}
  try {
    add(1);
    await sender.send(true);note();
    await connect();
    await sender.send(true);note();
    add(2);cut=true;
    await sender.send(true);await setImmediate();note();
    assert.equal(cut,false);
    add(3);
    await sender.send(true);note();
    await connect();
    await sender.send(true);note();
    sender.stop();await setImmediate();
    assert.deepEqual(history,[[1,0],[0,1],[0,2],[1,2],[0,3]]);
    const stored=sink.take(true);
    assert.equal(stored.spans.length,3);
    assert.equal(stored.metrics.length,Number(worker));
    assert.ok(stored.spans.every(s=>s.attributes['chord.host']===(worker?'billing|jobs':'browser')));
    return JSON.parse(JSON.stringify({role,frames,history,stored})
      .replaceAll(client.incarnation,sample).replaceAll(server.incarnation,instance));
  } finally {
    await client.close();await server.close();
  }
}

const caller=new TelemetryRecorder(()=>'watch:'+instance,1);
const callee=new TelemetryRecorder(()=>'method:'+instance,1);
await caller.startSpan({name:'chord.call'},async span=>{
  const parent=parentOf(carrierOf(span),callee);
  await parent.startSpan({name:'chord.method'},()=>{});
});
function ids(recorder){
  const {id,traceId,parentId,name}=recorder.take(true).spans[0];
  return {id,traceId,parentId,name};
}
const call=ids(caller),method=ids(callee);
assert.equal(call.id,method.parentId);
assert.equal(call.traceId,method.traceId);
const result={revision,principal,sample,instance,call,method,cases:[]};
for(const role of ['page','worker']) result.cases.push(await scenario(role));
const path=new URL('../hashish/internal/roomtelemetry/testdata/pi-telemetry-link.json',import.meta.url);
const payload=JSON.stringify(result,null,2)+'\n';
if(mode==='--write')writeFileSync(path,payload);
else assert.equal(readFileSync(path,'utf8'),payload);
console.log('Two Chord hosts, page and worker, six deliveries, two lost replies, trace propagation',mode);

// In the isolated comparison job run a real V peer in both directions.
// The process pipes carry complete text frames, without a codec adapter.
// Only the final non-frame line from a collector reports its private queue.
async function exchange({role,frames,stored},direction){
  const sending=direction==='send';
  let peer,sink,queue,sender,pending,recorded;
  if(sending){
    ({server:peer,sink}=await serving());
  }else{
    peer=createHost({onError:()=>{}});
    await peer.load([],context);
    queue=new TelemetryRecorder(()=>'local',8);
    sender=(role==='worker'?sendWorkerTelemetry:sendPageTelemetry)(peer,queue,context);
    const payload=JSON.parse(JSON.stringify(frames[5][4][1]).replaceAll(sample,peer.incarnation));
    assert.equal(queue.ingest({metrics:[],...payload}),1);
  }
  const incarnation=sending?sample:peer.incarnation;
  const [a,b]=memoryLinkPair();
  const proc=spawn(driver,[direction,role,incarnation],{timeout:12000,stdio:['pipe','pipe','inherit']});
  const lines=createInterface({input:proc.stdout,crlfDelay:Infinity});
  const closed=once(proc,'close');
  const received=[],sent=[];
  b.onMessage(bytes=>{
    const text=Buffer.from(bytes).toString('utf8');
    sent.push(JSON.parse(text)[0]);
    proc.stdin.write(text+'\n');
  });
  try{
    if(sending)peer.accept(a,{principal:{kind:role},codec:textCodec},context);
    else peer.connect(a,{principal:{kind:'server'},codec:textCodec},context);
    for await(const line of lines){
      const frame=JSON.parse(line);
      if(!Array.isArray(frame)){
        assert.ok(!sending && !recorded);
        recorded=frame;
        continue;
      }
      received.push(frame[0]);
      b.send(Buffer.from(line));
      await setImmediate();
      if(!sending && frame[0]==='b')pending=sender.send(true);
      if(!sending && frame[0]==='r'){
        assert.ok(pending);
        await pending;
        sender.stop();
      }
    }
    assert.deepEqual(await closed,[0,null]);
    const clientFrames=['h','H','a','c','R'],serverFrames=['h','b','r'];
    assert.deepEqual(received,sending?clientFrames:serverFrames);
    assert.deepEqual(sent,sending?serverFrames:clientFrames);
    const delivered=sending?sink.take(true):recorded;
    const expected={spans:[stored.spans[0]],metrics:frames[5][4][1].metrics??[]};
    assert.deepEqual(JSON.parse(JSON.stringify(delivered).replaceAll(incarnation,sample)),expected);
    console.log(role,sending?'V to Pi':'Pi to V','verified');
  }finally{
    if(proc.exitCode===null)proc.kill();
    b.close();
    await peer.close();
  }
}
if(driver)for(const item of result.cases)for(const direction of ['send','collect']){
  await exchange(item,direction);
}
