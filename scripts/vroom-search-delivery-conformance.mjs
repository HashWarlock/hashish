// Run the original worker callbacks against the pinned Indexer, Durable
// transactions, a local Chord link for the lost reply and Pi's SQLite server.
// Scheduling, faux model, workspaces and plugin lifecycle are host adapters.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFile} from 'node:fs/promises';
import {join} from 'node:path';
import {StatementSync} from 'node:sqlite';
import {setTimeout as sleep} from 'node:timers/promises';
import {evaluate,source,revision,save} from './lib-pinned-roam.mjs';
import {plugin,symbols,uuid,assertions,serverAdapter} from './lib-pinned-search.mjs';
import {sessionReference} from './vroom-session-reference.mjs';
const git=(...args)=>execFileSync('git',['--no-replace-objects','-C',process.argv[2],...args],
  {encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}});
const {SessionImpl,MemoryStorage,context,creation}=await sessionReference(git,revision,[
  'export * from "@earendil-works/chord/context";',
  'export {memoryLinkPair} from "../../../chord/src/link/link.ts";',
  'export {binaryCodec} from "../../../chord/src/link/binary.ts";',
].join('\n'));
const {memoryLinkPair,binaryCodec,withCancel,awaitWithContext}=creation;
const code=source('plugins/harness/contract.ts');
const senderText=evaluate(source('plugins/harness/own.ts').split('export function senderText').map(
  (piece,i)=>i?'function senderText'+piece:'').join(''),{},'senderText');
const input=evaluate(code.slice(code.indexOf('export function inputDraft('),
  code.indexOf('[];',code.indexOf('const NO_MENTIONS:'))+3),
  {senderText,INPUT_ENTRY:'pi.harness.input'},'{inputDraft,saidParts}');
const BATCH_SIZE=Number(plugin('own.ts').match(/export const BATCH_SIZE = (\d+)/)[1]);
const {SearchFeed,SearchIndex}=symbols;
const [WorkerBusy,SessionSettings,Things,Workspace,AgentConversation]=Array.from({length:5},()=>Symbol());
const ownerless={ownership:{kind:'ownerless'}};
const cases=[];
let trace,n=50;
const clock={};
const timers={
  enable(){clock.now=0;clock.enabled=true},
  tick(ms){clock.now+=ms;if(clock.at<=clock.now)clock.wake()},
  reset(){clock.enabled=false}
};
function delay(ms,value,{signal}){
  trace.timers.push(ms);
  if(!clock.enabled)return sleep(ms,value,{signal});
  clock.at=clock.now+ms;
  return new Promise((resolve,reject)=>{
    clock.wake=()=>resolve(value);
    signal.addEventListener('abort',()=>reject(signal.reason),{once:true});
  });
}
function readIndexer(text){
  assert.ok(text.includes('const SCAN_INTERRUPTED'));
  return evaluate(text.slice(text.indexOf('const SCAN_INTERRUPTED')),{
    ...input,INPUT_ENTRY:'pi.harness.input',delay,Buffer,withCancel,awaitWithContext,epochOf:Math.round,
    conversationKey:String,BATCH_SIZE,isChordError:()=>false,
    reportError(message,e){
      assert.equal(message,'search: indexing failed');
      assert.equal(e.message,'scan failed');
      trace.failures++;
    }
  },'Indexer');
}
const Indexer=readIndexer(plugin('worker.ts'));
class StoreStorage extends MemoryStorage {
  async scanEntries(query,...args){
    const page=await super.scanEntries(query,...args);
    if(query.order==='ascending')trace.pages.push([query.conversationId,query.minEntryId??0,page.items.length]);
    return page;
  }
}

// Let the test intercept and close the actual byte link before the reply.
// The small adapter dispatches only the three operations of this feed.
const bytes=x=>new TextEncoder().encode(JSON.stringify(x));
const unpack=x=>JSON.parse(new TextDecoder().decode(x));
const methods=['bookmark','index','trim'];
function accept(t,down,{principal}){
  const service=t.bind(SearchFeed,principal);
  down.onMessage(async raw=>{
    const m=binaryCodec.decode(raw);
    if(m.kind==='hold'){assert.equal(m.type,SearchFeed.name);return}
    assert.equal(m.kind,'call');
    const answer=await service[methods[m.method]](unpack(m.args),context);
    down.send(binaryCodec.encode({kind:'result',call:m.call,value:bytes(answer)}));
  });
}
function connect(up,worker){
  const pending=new Map();
  let counter=0;
  up.onMessage(raw=>{
    const msg=binaryCodec.decode(raw);
    pending.get(msg.call).resolve(unpack(msg.value));
    pending.delete(msg.call);
  });
  up.onClose(()=>{
    worker.live.value={kind:'closed'};
    for(const call of pending.values())call.reject(Error('link closed'));
    pending.clear();
  });
  up.send(binaryCodec.encode({kind:'hold',type:SearchFeed.name,version:1,hold:1,
    fingerprint:'0000000000000000',address:{kind:'server',params:{}},params:bytes({})}));
  worker.invoke=(name,args)=>{
    const call=++counter,request=Promise.withResolvers();
    pending.set(call,request);
    up.send(binaryCodec.encode({kind:'call',hold:1,method:methods.indexOf(name),call,args:bytes(args)}));
    return request.promise;
  };
  worker.live.value={kind:'live'};
  worker.link=up;
  worker.indexer?.rediscover();
}

async function testServer(options){
  const t=await serverAdapter()(options);
  const get=t.host.get,client=t.client,archived=new Set();
  const workspace={
    async archiveWorkspace({workspace,archived:on}){if(on)archived.add(workspace);else archived.delete(workspace)},
    async removeWorkspace({workspace}){assert.ok(archived.has(workspace));await t.remove(workspace)}
  };
  t.host.get=async(kind,...args)=>kind===Things?{pi:()=>uuid(1)}:kind===Workspace?workspace:get(kind,...args);
  t.host.accept=(down,options)=>accept(t,down,options);
  t.shipped=options.shipped?.[0];
  if(!options.idleMs)return t;
  // The slow case uses elapsed wall time. A held conversation and a busy
  // scan each independently postpone retirement of this in-process worker.
  let h,timer,released=false,running=false;
  const retire=()=>{
    clearTimeout(timer);
    if(released&&!running)timer=setTimeout(async()=>{await h.stop();running=false},options.idleMs);
  };
  t.activity=count=>{running=count>0;retire()};
  t.workers=()=>h?.active()?{[h.session]:1}:{};
  t.client=async principal=>{
    const c=await client(principal);
    return {get:async(kind,args)=>{
      if(kind!==AgentConversation)return c.get(kind,args);
      released=false;
      retire();
      if(!h)h=await testHarness(t,{session:args.session});
      else await h.restart();
      return {submit:async({parts})=>{
        h.respond([{role:'assistant',content:'Ready now.',timestamp:1}]);
        await h.ask(parts.join(' '));
      },release(){released=true;retire()}};
    }};
  };
  const close=t.close;
  t.close=async()=>{released=false;clearTimeout(timer);await h?.close();await close()};
  return t;
}

async function testHarness(t,options={}){
  const session=options.session??uuid(n++);
  const identity={kind:'worker',session};
  const store=new StoreStorage(),db=new SessionImpl(store,()=>1);
  const commit=(fn,ctx=context)=>db.commit(fn,ctx);
  const root=await commit(tx=>tx.createRootConversation());
  assert.equal(root.id,1);
  const room=id=>({id,commit,
    entries:(q,limit,cursor,ctx)=>commit(tx=>tx.scanEntries({conversationId:id,...q},limit,cursor),ctx),
    fork:async(at,opts)=>room((await commit(tx=>tx.forkConversation(id,at,opts))).id)
  });
  const durable={commit,root:()=>room(root.id),conversation:room,observeCommits:obs=>db.observeCommits(obs),
    createConversation:async opts=>room((await commit(tx=>tx.createConversation(opts))).id)};
  const open={durable},settings={value:{known:true,main:String(root.id),conversations:new Map()}};
  const local=t.bind(SearchFeed,identity);
  const worker={live:{value:{kind:'live'}},invoke:(name,args)=>local[name](args,context)};
  if(trace.wire){
    const [up,down]=memoryLinkPair();
    connect(up,worker);
    t.host.accept(down,{principal:identity},context);
  }
  const feed={...local,state:worker.live};
  for(const name of methods)feed[name]=async(args)=>{
    const row=[name,Number(args.conversation),args.after??-1,args.through??-1];
    trace.ops.push(row);
    const reply=await worker.invoke(name,args);
    row.push(reply?.through??-1);
    return reply;
  };
  let listener,scope,job,script=[],ctor=Indexer;
  const busy={value:0,watch:()=>({start:fn=>{listener=fn},stop:()=>{listener=undefined}})};
  function count(value){
    busy.value=value;
    trace.busy.push(value);
    const observed=listener;
    if(observed)setImmediate(()=>observed({kind:'value',value}));
    t.activity?.(value);
  }
  async function stop(){
    if(!scope)return;
    scope.cancel();
    worker.indexer.close();
    try{await job}catch(e){if(!scope.context.abortSignal.aborted)throw e}
    scope=undefined;
  }
  async function restart(){
    await stop();
    scope=withCancel(context);
    worker.indexer=new ctor(feed,count);
    worker.indexer.attach(open);
    job=worker.indexer.run({value:open},settings,scope.context);
    trace.starts++;
  }
  if(t.shipped)t.workerApply=async()=>{
    const body=await readFile(join(t.shipped,'worker.ts'),'utf8');
    assert.notEqual(body,plugin('worker.ts'));
    ctor=readIndexer(body);
    await stop();
  };
  await restart();
  // The scripted model requests one named fork via a literal tool call.
  // Interpret the fixture arguments as data. Never execute the model text.
  async function ask(text){
    const user={role:'user',content:text,timestamp:0};
    const reply=script.shift();
    const answer=typeof reply==='function'?reply({messages:[user]}):reply;
    const entry=await commit(tx=>tx.appendEntry(root.id,{kind:'pi.user',model:[user]}));
    await commit(tx=>tx.appendEntry(root.id,{kind:'pi.assistant',model:[answer]}));
    const call=Array.isArray(answer.content)&&answer.content.find(x=>x.type==='toolCall');
    if(call){
      const request=/spawn\(\{ name: "([^"]+)", task: "([^"]+)", context: "fork" \}\)/.exec(call.arguments.code);
      assert.ok(request);
      const child=await room(root.id).fork(entry.id,ownerless);
      settings.value.conversations.set(String(child.id),{name:request[1]});
      worker.indexer.rediscover();
      await commit(tx=>tx.appendEntry(child.id,{kind:'pi.user',model:[{...user,content:request[2]}]}));
    }
    return {status:'done'};
  }
  const host={connect:up=>connect(up,worker),get:async kind=>{assert.equal(kind,SearchFeed);return feed},
    registry:kind=>{if(kind===WorkerBusy)return busy;assert.equal(kind,SessionSettings);return settings}};
  return {host,harness:()=>open,session,errors:[],respond:items=>{script=[...items]},ask,restart,stop,
    reload:restart,active:()=>!!scope,close:async()=>{await stop();worker.link?.close();await db.close(context)}};
}

const imports={...input,context,memoryLinkPair,binaryCodec,WorkerBusy,SessionSettings,Things,Workspace,
  AgentConversation,awaitWithContext,StoreStorage,StatementSync,testServer,testHarness,timers,
  TEST_MODEL_PROVIDER:{},BATCH_SIZE,ROOT_CONVERSATION_ID:1,ROOT_CONVERSATION:'1',
  harnessBuiltIns:()=>[],conversationKey:String,conversationId:Number,WorkspaceMention:{name:'workspace'},
  fauxAssistantMessage:(content,options={})=>({role:'assistant',timestamp:1,content,...options}),
  fauxToolCall:(name,args)=>({type:'toolCall',name,arguments:args,id:'script'}),
  fauxText:text=>({type:'text',text}),fauxThinking:thinking=>({type:'thinking',thinking}),
  owner:()=>({kind:'person',person:'owner',name:'Owner'}),warmWorkers:()=>{},testModelProvider:()=>uuid(2),
  makeWorkspace:()=>({workspace:uuid(3)}),uuidv7:()=>uuid(4)};
for(const file of ['worker.test.ts','worker-reload.test.ts']){
  await assertions(file,imports,(_,title,i)=>{
    trace={file,title,wire:file==='worker.test.ts'&&i===2,starts:0,timers:[],failures:0,busy:[],ops:[],pages:[]};
  },()=>cases.push(trace));
}
assert.equal(cases.length,8);
save('internal/roomsearch/testdata/pi-search-delivery.json',{batchSize:BATCH_SIZE,cases});
console.log('Pi Indexer',cases.length,'groups including timer, interrupted reply, idle and reload');
