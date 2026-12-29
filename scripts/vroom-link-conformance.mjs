// Node 24. Build codec fixtures from the pinned Chord implementation and
// test/link/message.test.ts corpus. Holds use local fixture ports only.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';

const [repo, mode] = process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length !== 4)
  throw Error('Usage: node scripts/vroom-link-conformance.mjs <pi-repository> --check|--write');
const { revision, projects } = JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json', import.meta.url)));
assert.match(revision, /^[0-9a-f]{40}$/);
const git = (...args) => execFileSync('git', ['--no-replace-objects','-C',repo,...args], {
  encoding:'utf8', env:{...process.env, GIT_NO_LAZY_FETCH:'1'},
});
assert.equal(git('cat-file','-t',revision).trim(), 'commit');
const root = revision + ':packages/chord';
assert.equal(git('rev-parse','--verify',root).trim(), projects['packages/chord'].tree);
const source = path => git('cat-file','blob',root + '/' + path + '.ts');
function excerpt(text, first, last) {
  const start = text.indexOf(first);
  const end = text.indexOf(last,start);
  assert.ok(start >= 0 && end > start, 'Missing pinned declaration ' + first);
  return text.slice(start,end + last.length);
}
const binary = source('src/link/binary');
const text = source('src/link/text');
const message = source('src/link/message');
const values = source('src/link/values');
const tests = source('test/link/message.test');
const channel = source('src/link/channel');
const encoder = 'const UTF8 = new TextEncoder();';
assert.ok(binary.includes(encoder) && text.includes(encoder));
// Keep module-local helpers in separate scopes. Both codecs share the
// original value transforms and DeflatedPart class.
function codecModule(src, exports) {
  const body = src.slice(src.indexOf(encoder)).replace(/^export /gm, '');
  return 'export const {' + exports + '} = (() => {\n' + body + '\nreturn {' + exports + '}; })();';
}
const js = stripTypeScriptTypes([
  ...['CAUSE_KINDS','NO_RETIRED','NO_FRESH'].map(name => excerpt(message,'export const ' + name + ':',';')),
  excerpt(source('src/link/part'),'export class DeflatedPart','\n}'),
  excerpt(values,'const STRICT_UTF8 =',';'),
  ...['partText','textPart','parsePart','parseJson','readUtf8','base64','fromBase64'].map(name =>
    excerpt(values,'function ' + name + '(','\n}')),
  codecModule(text,'textCodec,describeMessage'),
  codecModule(binary,'binaryCodec'),
  excerpt(tests,'const incarnation =','\n];'),
  excerpt(tests,'const deflated = () =>','\n\t\t\t];'),
  'export { EVERY_KIND, messages as deflated, incarnation, parsePart };',
  excerpt(source('src/data/errors'),'export const PROTOCOL_VERSION =',';'),
  // Date is local to the imported fixture module, never a global override.
  'export const clock = { ms:0 }; const Date = { now:() => clock.ms };',
  excerpt(channel,'const SENT =','\n}'),
].join('\n'), {mode:'strip'});
const pi = await import('data:text/javascript;base64,' + Buffer.from(js).toString('base64'))
  .catch(error => { throw Error('Loading pinned Chord codecs: ' + error.message); });
assert.equal(new Set(pi.EVERY_KIND.map(m => m.kind)).size, 20);
assert.equal(pi.deflated.length, 6);

const bytes = (...data) => Uint8Array.from(data);
const hex = data => Buffer.from(data).toString('hex');
const hold = pi.EVERY_KIND.find(m => m.kind === 'hold');
const error = {kind:'plugin',code:'review',message:'Résumé 🔧\nnext',details:{z:true,a:null}};
const trace = {'pi-memory-span':'1','pi-memory-trace':'s:1'};
const textValue = JSON.stringify({z:'\ufeff漢字 😀',a:'\"\\\t\n\r\b\f\u0001 <>&',accent:'e\u0301'});
const chunks = [bytes(0,10,255),bytes(),bytes(195,169)];
const extensions = [
  {kind:'release',hold:Number.MAX_SAFE_INTEGER},
  {kind:'abort',origin:2**32,call:2**49},
  {kind:'follow',origin:129,hold:16384,members:[127,128,16383,16384],n:2**40},
  {kind:'ack',origin:7,events:2**32+1},
  {...hold,origin:5,type:'\ufeffnotes.東京',params:textValue,principal:{kind:'guest',alias:'Élodie'},
    incarnation:pi.incarnation,chain:[pi.incarnation],limit:65536,trace,follows:{members:[1,4],n:129},rebind:true},
  {kind:'call',call:1,hold:7,method:0,old:true},
  {kind:'call',call:128,hold:16383,method:127,origin:2,old:true,trace,
    args:'{"blobs":[{"$bytes":0},{"$bytes":1},{"$bytes":2}]}',segments:chunks},
  {kind:'call',call:4,hold:1,method:0,args:'{}',segments:[],trace:{}},
  {kind:'result',call:5,value:'null',segments:[]},
  {kind:'result',call:6,value:'{"$bytes":0}',segments:[bytes()]},
  {kind:'result',call:7,value:'{"$bytes":0}',segments:[new Uint8Array(128).fill(10)]},
  {kind:'result',call:8,origin:11,value:new TextEncoder().encode(textValue)},
  {kind:'result',call:9,value:new pi.DeflatedPart(bytes(1,2,3,4,5,6)),segments:chunks},
  {kind:'state',holds:[{hold:9,members:[{member:2,ops:'[]'}],failed:[{member:1,error}],
    retired:[4],fresh:[{member:2,n:3}]}]},
  {kind:'failed',hold:4,cause:{kind:'transient',error},retryIn:2**32},
  {kind:'event',origin:11,events:[{hold:8,member:0,at:Number.MAX_SAFE_INTEGER,value:textValue}]},
];

// Include exact text and binary representations. Segment bytes are
// separate because a tuple is UTF-8 JSON but the bytes after LF need not be.
const frames = [...pi.EVERY_KIND, ...pi.deflated, ...extensions].map(m => {
  const tuple = pi.describeMessage(m);
  const wire = pi.textCodec.encode(m);
  const bin = pi.binaryCodec.encode(m);
  const tail = m.segments === undefined ? [] : [bytes(10),...m.segments];
  assert.deepEqual(Buffer.from(wire),Buffer.concat([Buffer.from(tuple),...tail]));
  assert.deepEqual(pi.textCodec.encode(pi.binaryCodec.decode(bin)),wire);
  assert.deepEqual(pi.binaryCodec.encode(pi.textCodec.decode(wire)),bin);
  // Every proper prefix of the tuple or binary frame must be rejected.
  // LF itself is optional to Pi when all segment lengths total zero.
  for (let n=0;n<Buffer.byteLength(tuple);n++)
    assert.throws(() => pi.textCodec.decode(wire.subarray(0,n)));
  for (let n=0;n<bin.length;n++)
    assert.throws(() => pi.binaryCodec.decode(bin.subarray(0,n)));
  return {kind:m.kind,tuple,binary:hex(bin),...(m.segments === undefined ? {} :
    {split:true,segments:m.segments.map(hex)})};
});

// Writer.#text reserves a five-byte prefix from 4096 UTF-16 units.
// Capture just the variable headers rather than duplicate long bodies.
const lengths = [['x',4093],['x',4094],['😀',2046],['😀',2047]].map(([unit,count]) => {
  const value = JSON.stringify(unit.repeat(count));
  const bin = pi.binaryCodec.encode({kind:'result',call:7,value});
  const tuple = '["r",7,[0,' + value + ']]';
  assert.equal(pi.describeMessage(pi.binaryCodec.decode(bin)),tuple);
  const offset = bin.length - Buffer.byteLength(value);
  assert.equal(Buffer.from(bin.subarray(offset)).toString(),value);
  return {unit,count,prefix:hex(bin.subarray(0,offset))};
});

// Compare codec-level refusals only. Schema validation, decompression
// and interpreting a plain part's JSON at its destination are separate.
const badText = [
  '', '{}','[1]','["?"]','["p",1]','["P"]x','["p"]\nX',
  '["@",1]','["@",1,["@",2,["p"]]]','["@",1,[]]',
  '["b",[[0,[]]]]','["b",[[1,[],[[2]]]]]','["s",[[1,[],[],[],[[1]]]]]',
  '["E",[[1,2,3]]]','["F",1,{},2]','["f",1,"x",{}]',
  '["r",1,{}]','["r",1,[1,1]]','["r",1,[2,"AQID"]]','["r",1,[1,"%%%"]]',
  '["r",1,[0,42],[-1]]','["r",1,[0,42],[0.5]]','["r",1,[0,42],[1]]',
  '["r",1,[0,42],[0]]\na','["r",1,[0,42]]\na','["c",0,0,0]\na',
  '["H",0,"t",1,"0123456789abcdef",[0,{}],["x"]]',
  bytes(91,34,255,34,93),bytes(239,187,191,91,34,112,34,93),
];
const flags = pi.binaryCodec.encode(hold);
flags[flags.length-1] = 64;
const badBinary = [
  [],[255],[20],[15,0],[2,0,0],[0x22,1],[0x80],[0x43,1,0xff],
  [2,...new Array(8).fill(0xff),127],[2,...new Array(7).fill(128),16],
  [6,...new Array(150).fill(128),0],[1,0,9,0x61],[1,0,1,0xff],
  [5,2,1],[7,1,4],[8,0,2],[8,0,4],[8,0,3,2,48,1,2,1],[17,1,123],flags,
];
function rejected(codec,inputs) {
  return inputs.map(raw => {
    const data = typeof raw === 'string' ? new TextEncoder().encode(raw) : Uint8Array.from(raw);
    assert.throws(() => codec.decode(data), 'Pi accepted ' + codec.name + ' ' + hex(data));
    return hex(data);
  });
}
const rejected_text = rejected(pi.textCodec,badText);
const rejected_binary = rejected(pi.binaryCodec,badBinary);

// A binary relay can carry a malformed plain part as opaque bytes. The
// tuple API in V opens plain parts immediately. Compare its rejection at
// that boundary with Pi's parsePart rejection, separately from wire errors.
const malformed_parts = [bytes(123,33),bytes(255)].map(value => {
  const data = pi.binaryCodec.encode({kind:'result',call:1,value});
  const decoded = pi.binaryCodec.decode(data);
  assert.deepEqual(decoded.value,value);
  assert.throws(() => pi.parsePart(decoded.value));
  return hex(data);
});

// Replay Chord Channel on an ordered in-memory transport. The trusted
// branch skips the host's separate schema compiler. All valid messages
// here have well-formed envelopes. Broken bytes exercise the codec directly.
const peer = '12345678-1234-7123-8123-123456789abc';
const greeting = {kind:'hello',protocol:pi.PROTOCOL_VERSION,incarnation:peer};
const traffic = {
  hello:{...greeting,calls:9}, unbounded:greeting, outdated:{...greeting,protocol:3},
  ping:{kind:'ping'}, pong:{kind:'pong'}, release:{kind:'release',hold:300},
  call:{kind:'call',call:1,hold:0,method:2,args:'{"$bytes":0}',segments:[bytes(10,0,255)]},
  event:{kind:'event',events:[{hold:1,member:0,at:1234,value:'"hello"'}]},
};
const scenarios = {
  greeting:['send release','send call','receive hello','send event','close','send release','close'],
  unbounded:['receive unbounded','receive ping','receive ping','peer','close'],
  beforeHello:['send release','receive ping'],
  wrongVersion:['receive outdated'],
  duplicateHello:['receive hello','receive unbounded'],
  badGreeting:['receive malformed'],
  badMessage:['receive hello','receive malformed'],
  noHello:['tick 15000','tick 29999','tick 30000'],
  heartbeat:['receive hello','tick 14999','tick 15000','tick 29999','tick 30000'],
  paused:['receive hello','tick 100000 98000','tick 114999','tick 115000'],
  recovered:['receive hello','tick 15000','receive pong 15001','tick 30000','tick 30001','peer'],
  livenessFence:['receive hello','tick 15000','fence 11','receive pong 15001','receive pong 15002','close'],
  cancelledFence:['fence 1','receive hello','fence 2','cancel 1','receive pong','receive pong','fence 3','peer'],
  queued:['receive hello','receive call','receive ping','receive event','receive release',
    'resume 1','resume 2','resume 3','close'],
  queuedFence:['receive hello','receive call','fence 4','receive pong','receive ping','resume 1','close'],
  queuedHeartbeat:['receive hello','receive call','receive ping 14000','tick 15000','resume 1','tick 29000','close'],
  queuedInvalid:['receive hello','receive call','receive malformed','receive event','resume 1'],
  rejectedHandler:['receive hello','receive call','receive ping','reject 1'],
  dropped:['receive hello','receive call','receive release','peer','resume 1'],
};
async function replay(codec, name, commands) {
  pi.clock.ms = 0;
  let receive, closed, pending, delivery = 0, problems = 0;
  const events = [], steps = [], cancel = new Map();
  const transport = {
    onMessage(fn) { receive = fn; }, onClose(fn) { closed = fn; },
    send(data) { events.push('write/' + hex(data)); }, close() { closed(); },
  };
  const handler = {
    opened() { events.push('opened'); },
    closed(reason) { events.push('closed/' + reason); },
    message(message) {
      assert.equal(pending,undefined);
      pending = Promise.withResolvers();
      events.push('message/' + ++delivery + '/' + hex(codec.encode(message)));
      return pending.promise;
    },
  };
  const channel = new pi.Channel(transport, handler, {
    codec,incarnation:pi.incarnation,calls:4,trusted:true,
    metrics:{counter:() => ({add() {}})}, report:() => { problems++; },
  }, {});
  for (const command of ['start',...commands]) {
    const [op,arg,extra] = command.split(' ');
    const step = {op};
    problems = 0;
    if (op === 'start') channel.start();
    else if (op === 'receive' || op === 'send') {
      const wire = arg === 'malformed' ? bytes(255) : codec.encode(traffic[arg]);
      step.data = hex(wire);
      if (op === 'send') channel.send(traffic[arg]);
      else {
        if (extra) pi.clock.ms = Number(extra);
        step.now = pi.clock.ms;
        receive(wire);
      }
    } else if (op === 'tick') {
      step.now = pi.clock.ms = Number(arg);
      step.paused = Number(extra ?? 0);
      channel.tick(step.now,step.paused,15000,30000);
    } else if (op === 'close') channel.close();
    else if (op === 'peer') closed();
    else {
      step.token = Number(arg);
      if (op === 'fence') cancel.set(arg,channel.fence(() => events.push('fenced/' + arg)));
      else if (op === 'cancel') cancel.get(arg)();
      else {
        assert.ok(op === 'resume' || op === 'reject');
        assert.equal(step.token,delivery);
        const previous = pending;
        pending = undefined;
        if (op === 'resume') previous.resolve();
        else previous.reject(new Error('synthetic handler rejection'));
        // Await the queued continuation of this exact promise. No timers.
        await Promise.resolve();
      }
    }
    const state = channel.closed ? 'closed' : channel.opened ? 'open' : 'greeting';
    assert.equal(channel.peer, state === 'open' ? peer : '');
    assert.equal(problems, Number(events.includes('closed/protocol')));
    steps.push({...step,events:events.splice(0),state,
      ...(channel.peerCalls === undefined ? {} : {calls:channel.peerCalls}),
      ...(pending && !channel.closed ? {waiting:true} : {})});
  }
  assert.ok(channel.closed);
  return {name,codec:codec.name,local:pi.incarnation,peer,steps};
}
const channels = [];
for (const codec of [pi.textCodec,pi.binaryCodec])
  for (const [name, commands] of Object.entries(scenarios)) channels.push(await replay(codec,name,commands));

const tables = Object.entries({frames,lengths,rejected_text,rejected_binary,malformed_parts,channels}).map(([name,rows]) =>
  '  "' + name + '": [\n' + rows.map(row => '    ' + JSON.stringify(row)).join(',\n') + '\n  ]');
const output = '{\n  "revision": "' + revision + '",\n' + tables.join(',\n') + '\n}\n';
const target = new URL('../hashish/internal/chord/testdata/pi-link.json', import.meta.url);
if (mode === '--write') writeFileSync(target,output);
else assert.ok(readFileSync(target,'utf8') === output, 'Chord link fixture changed');
console.log('Chord link:',pi.EVERY_KIND.length,'pinned messages,',pi.deflated.length,'deflated,',
  extensions.length,'additional,',lengths.length,'length thresholds,',rejected_text.length,'bad text,',
  rejected_binary.length,'bad binary,',frames.reduce((n,f) => n+Buffer.byteLength(f.tuple)+f.binary.length/2,0),
  'truncated tuples and binary frames',mode);
console.log('Chord Channel:',channels.length,'replays,',
  channels.reduce((total,c) => total+c.steps.length,0),'steps',mode);

// A small fixture endpoint over the real Pi codecs. The application
// supplies the grants and outcomes, Chord supplies all wire bytes.
const fixtureError={kind:'plugin',code:'unavailable',message:'Vroom test fixture unavailable'};
const open=(i,key)=>['H',i,'demo.product',1,'0123456789abcdef',[0,key],['server',{}]];
const bound=(i,key)=>['b',[[i,[0,2],[[0,[0,key]],[2,[0,'owner']]]]]];
const wireFrame=tuple=>{
  if(!tuple)return '';
  const input=Buffer.from(JSON.stringify(tuple));
  const encoded=pi.binaryCodec.encode(pi.textCodec.decode(input));
  const decoded=pi.binaryCodec.decode(encoded);
  assert.deepEqual(JSON.parse(pi.describeMessage(decoded)),tuple);
  return hex(encoded);
};
const objectPairs=[
  [open(2,'billing'),bound(2,'billing')],
  [open(3,'private'),['f',3,'d',fixtureError]],
  [['c',1,2,2,[0,'blocked']],['e',1,fixtureError]],
  [['c',2,2,1,[0,'ok']],['r',2,[0,'billing ok']]],
  [['R',2],null],
  [['p'],['P']],
  [['c',3,2,1,[0,'stale']],['e',3,fixtureError]],
  [open(4,'review'),bound(4,'review')],
  [['c',4,4,3,[0,'revoke']],['e',4,fixtureError]],
  [['R',4],null]
].map(([tx,rx])=>({tx:wireFrame(tx),rx:wireFrame(rx),call:tx[0]==='c'}));
const remoteTarget=new URL('../hashish/testing/testdata/pi-object-binding.json',import.meta.url);
const remoteBody=JSON.stringify({revision,object_pairs:objectPairs},null,2)+'\n';
if(mode==='--write')writeFileSync(remoteTarget,remoteBody);
else assert.equal(readFileSync(remoteTarget,'utf8'),remoteBody,'Chord binding frames changed');
console.log('Chord bound objects',objectPairs.length,'requests',objectPairs.filter(p=>p.rx).length,'responses',mode);

// Exercise Pi Hold, including its actual follow, failure, recovery and
// event tap logic. The supporting object, clock and signals are local.
// ProviderSide's event queue and flush run against a recording link.
{
  const holdSource=source('src/remote/hold').replace(/^import [^;]+;$/gm,'');
  const provider=source('src/remote/provider');
  const ports=`
    const NO_FOLLOW_SET={members:[],n:0}, NO_FRESH=[],NO_ITEMS=[],NO_RETIRED=[],LOCAL={};
    const appended=(list,item)=>[...list,item],wireError=e=>e;
    const chordMetrics=()=>({counter:()=>({add(){}})}),oversized=()=>undefined;
    const grantIndexes=()=>[0],grantedAt=()=>[],grantedMembers=c=>c.members;
    const memberOrder=m=>({state:[...m.state].sort(),events:['activity']});
    const sortedState=v=>memberOrder(v.members).state,versionAt=c=>c;
    const encoder=()=>({encode:ops=>ops}),jsonPart=value=>value;
    export class Source {
      sinks=new Set();
      constructor(value){this.value=value}
      start(){return {kind:'value',value:this.value}}
      subscribe(s){this.sinks.add(s)}
      unsubscribe(s){this.sinks.delete(s)}
      replace(value){
        this.value=value;
        for(const s of this.sinks)s.advance({kind:'value',value,ops:[['r',value]],retired:false});
      }
      fail(error){for(const s of this.sinks)s.advance({kind:'failed',error})}
    }
    export class Events {
      #events=NO_ITEMS; #tickets=[]; #eventsInFlight=0;
      sent=[]; send(message){this.sent.push(message)}
      ${excerpt(provider,'\tqueueEvent(hold:', '\n\t}')}
      ${excerpt(provider,'\tsendEvents():', '\n\t}')}
    }
  `;
  const program=stripTypeScriptTypes(ports+'\n'+holdSource,{mode:'strip'});
  assert.doesNotMatch(program,/\bimport\s*[(.'"]|^\s*import\s/m);
  const {Hold,Source,Events}=await import('data:text/javascript;base64,'+Buffer.from(program).toString('base64'));
  const signals={a:{value:'billing'},b:new Source(1),c:new Source('review')};
  const contract={name:'demo.product',fingerprint:'0123456789abcdef',followed:new Set(['b','c']),
    members:{state:new Set(['c','a','b'])}};
  const taps=new Set(),node={tap:t=>taps.add(t),untap:t=>taps.delete(t)};
  const instance={served:{contract},memberAt:key=>signals[key],eventNode:()=>node};
  const counts=new Map();
  const object={instance,served:instance.served,stateFor:()=>({kind:'live'}),hydratedFor:()=>true,
    bindingServed:()=>instance.served,
    hold(h){for(const k of h.followedMembers())this.memberFollowed(k,true)},
    unhold(h){for(const k of h.followedMembers())this.memberFollowed(k,false)},
    memberFollowed(k,add){counts.set(k,(counts.get(k)??0)+(add?1:-1))}};
  const context={telemetry:{metrics:{}}};
  const host={published:true,count(){},place:()=>({kind:'local'}),serving:()=>({object}),events:{counter:0},
    batch:{within:fn=>fn()},eventWindow:32,metrics:{counter:()=>({add(){}}),upDownCounter:()=>({add(){}})}};
  const events=new Events();
  events.link={host,context,limits:{part:16384},openPart:()=>'{}',part:value=>JSON.stringify(value)};
  events.answer=()=>{};
  events.touched=()=>{};
  const remote=new Hold(2,events,{principal:{kind:'person'}},{},{members:[1],n:1});
  remote.start({type:contract.name,fingerprint:contract.fingerprint,version:1,params:'{}'});
  const steps=[];
  function step(action,tx,rx,...pushes){
    steps.push({action,tx:wireFrame(tx),rx:wireFrame(rx),pushes:pushes.map(wireFrame)});
  }
  function applied(message){
    return JSON.parse(pi.describeMessage({kind:message,holds:[message==='bound'?
      remote.boundEntry(context):remote.entry(context)]}));
  }
  step('hold',[...open(2,'billing'),null,null,null,null,null,[[1],1]],applied('bound'));
  step('bound ack',['a']);
  function follow(ids,n,changed){
    remote.follow(ids,n);
    step('follow',['F',2,ids,n],null,...(changed?[applied('state')]:[]));
    if(changed)step('state ack',['a']);
  }
  follow([2,1],2,true);
  signals.b.replace(2);
  step('count',null,null,applied('state'));
  signals.c.fail(fixtureError);
  step('failure',null,null,applied('state'));
  for(const tap of taps)tap.deliver({at:173,value:'saved'},{sending(){}});
  events.sendEvents();
  assert.equal(events.sent.length,1);
  step('event',null,null,JSON.parse(pi.describeMessage(events.sent[0])));
  step('event ack',['a',1]);
  step('state ack',['a']);
  step('state ack',['a']);
  signals.c.replace('ready');
  step('healed',null,null,applied('state'));
  step('state ack',['a']);
  follow([2],3,false);
  signals.b.replace(3);
  assert.equal(signals.b.sinks.size,0);
  step('ignored');
  follow([1,2],4,true);
  follow([],5,false);
  remote.release();
  step('release',['R',2]);
  assert.deepEqual([signals.b.sinks.size,signals.c.sinks.size,taps.size,...counts.values()],[0,0,0,0,0]);
  const target=new URL('../hashish/testing/testdata/pi-object-stream.json',import.meta.url);
  const encoded=JSON.stringify({revision,steps},null,2)+'\n';
  if(mode==='--write')writeFileSync(target,encoded);
  else assert.equal(readFileSync(target,'utf8'),encoded,'Chord object pushes changed');
  console.log('Chord object stream',steps.length,'steps',steps.flatMap(step=>step.pushes).length,'pushes',mode);
}
