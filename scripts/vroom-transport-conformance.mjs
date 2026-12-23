// Node 24. Replay the pinned Chord link endpoints against in-process test
// ports. No code from the supplied working tree, host, sockets or child IPC.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { queryObjects } from 'node:v8';

const [repo, mode] = process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length !== 4)
  throw Error('Usage: node scripts/vroom-transport-conformance.mjs <pi-repository> --check|--write');
const { revision, projects } = JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json', import.meta.url)));
assert.match(revision, /^[0-9a-f]{40}$/);
const git = (...args) => execFileSync('git', ['--no-replace-objects','-C',repo,...args], {
  encoding:'utf8', env:{...process.env, GIT_NO_LAZY_FETCH:'1'},
});
assert.equal(git('cat-file','-t',revision).trim(), 'commit');
const root = revision + ':packages/chord';
assert.equal(git('rev-parse','--verify',root).trim(), projects['packages/chord'].tree);

// Fail on a new or missing public link export, on a renamed native
// declaration, or when its test disappears. Semantic evidence is separate.
const ledger = JSON.parse(readFileSync(new URL('../docs/vroom/transport-api.json', import.meta.url)));
assert.equal(ledger.revision, revision);
assert.equal(ledger.entry, 'packages/chord/src/link/index.ts');
const entry = git('cat-file','blob',revision + ':' + ledger.entry);
const index = entry.split('\n').filter(l => l.startsWith('export ')).flatMap(line => {
  const [, names, file] = /^export (?:type )?\{ (.*) \} from "\.\/(\w+\.ts)";$/.exec(line);
  return names.split(', ').map(s => ({symbol:s.replace(/^type /,''),file}));
});
assert.equal(index.length,16);
assert.deepEqual(ledger.api.map(({symbol,file}) => ({symbol,file})),index);
for(const {implementation,source,test,status,behavior,scope} of ledger.api) {
  assert.match(implementation,/^\w+$/);
  assert.match(source,/^link_\w+\.v$/);
  assert.match(test,/^link_\w+_test\.v$/);
  assert.ok(['Matched','Adapted','Partial'].includes(status) && behavior && scope);
  const local = file => readFileSync(new URL('../hashish/internal/chord/' + file,import.meta.url),'utf8');
  assert.match(local(source),new RegExp('^pub (?:fn|interface|enum|struct) '+implementation+'\\b','m'));
  assert.match(local(test),/^fn test_/m);
}
console.log('Chord link API:',index.length,'public symbols checked');

// The only imports in these four files refer to link.ts. Keep the pinned
// classes intact in one module so no filesystem import resolution is needed.
const sources = ['link','telling','ipc','websocket'].map(name => {
  const ts = git('cat-file','blob',root + '/src/link/' + name + '.ts');
  const imports = ts.match(/^import .*$/gm) ?? [];
  assert.deepEqual(imports, name === 'link' ? [] : name === 'telling'
    ? ['import type { Link } from "./link.ts";'] : ['import { type Link, LinkEnd } from "./link.ts";']);
  return ts.replace(/^import .*$/gm,'');
});
const js = stripTypeScriptTypes(sources.join('\n'), {mode:'strip'});
assert.doesNotMatch(js, /\bimport\s*[(.'"]|^\s*import\s/m);
const pi = await import('data:text/javascript;base64,' + Buffer.from(js).toString('base64'))
  .catch(error => { throw Error('Loading pinned Chord transports: ' + error.message); });
const turn = () => new Promise(resolve => setImmediate(resolve));
const bytes = data => Uint8Array.from(Buffer.from(data,'hex'));
const hex = data => Buffer.from(data).toString('hex');

// Capture registrations, removals and send attempts, including calls that
// throw. Peer events are inputs. Only an adapter can disconnect the port or
// request socket closure. IPC completions are FIFO in this fixture.
function fakePort(kind, state, events) {
  const ipc = kind === 'ipc';
  const callbacks = [], listeners = new Map();
  function listen(type, fn) {
    assert.ok(!listeners.has(type));
    listeners.set(type,fn);
    events.push('listen/' + type);
  }
  function remove(type, fn) {
    // An initially disconnected IPC port has no listener tokens. Record
    // only effective IPC removals. WebSocket always requests remove/open.
    if (ipc && !listeners.has(type)) return;
    if (listeners.has(type)) assert.equal(listeners.get(type),fn);
    listeners.delete(type);
    events.push('remove/' + type);
  }
  const emit = (type, data) => listeners.get(type)?.(ipc ? data : {data});
  return {
    connected:state === 'open', readyState:['connecting','open','closing','closed'].indexOf(state),
    on:listen, removeListener:remove, addEventListener:listen, removeEventListener:remove,
    set binaryType(value) { events.push('binary/' + value); },
    send(data, callback) {
      events.push('send/' + hex(data));
      if (this.outcome === 'throw') throw Error('Synthetic send failure');
      if (ipc) callbacks.push(callback);
      return this.outcome !== 'blocked';
    },
    disconnect() {
      assert.ok(this.connected);
      events.push('disconnect');
      this.connected = false;
      emit('disconnect');
    },
    close() {
      events.push('close');
      this.readyState = 3;
    },
    input(op, arg) {
      if (op === 'receive') {
        const data = bytes(arg);
        emit('message', ipc ? data : data.buffer);
      } else if (op === 'other') emit('message', ipc ? {start:true} : 'text');
      else if (op === 'callback') callbacks.shift()(arg === 'ok' ? null : Error('Synthetic IPC failure'));
      else if (op === 'open') {
        this.readyState = 1;
        this.outcome = arg;
        emit('open');
      } else if (op === 'error') emit('error');
      else {
        assert.equal(op,'peer');
        this.connected = false;
        this.readyState = 3;
        emit(ipc ? 'disconnect' : 'close');
      }
    },
    check() { assert.equal(listeners.size,0); },
  };
}

// MemoryLink uses the actual queueMicrotask. All operations between flushes
// run in the same turn, including reentrant user callbacks. A flush drains
// deliveries and any new microtasks enqueued by those callbacks.
async function replay(kind, name, schedule) {
  const events = [], steps = [], ends = {};
  let port, inner;
  for (const command of schedule.split(' ')) {
    const [op,side,arg,result] = command.split('/');
    const end = ends[side];
    if (op === 'init') {
      if (kind === 'memory' || kind === 'telling') {
        [inner,ends.b] = pi.memoryLinkPair();
        ends.a = kind === 'memory' ? inner : new pi.TellingLink(inner,{
          linkLost:() => events.push('lost'), linkClosed:() => events.push('peer'),
        });
      } else {
        port = fakePort(kind,side,events);
        ends.a = kind === 'ipc' ? pi.ipcLink(port) : pi.webSocketLink(port);
      }
    } else if (op === 'messages') {
      end.onMessage(data => {
        events.push('message/' + side + '/' + hex(data));
        if (arg === 'close') end.close();
      });
    } else if (op === 'closes') {
      end.onClose(() => {
        events.push('closed/' + side);
        if (arg === 'close') end.close();
        if (arg === 'end') end.end();
      });
    } else if (op === 'send') {
      if (port) port.outcome = result;
      end.send(bytes(arg));
    } else if (op === 'close') end.close();
    else if (op === 'end') end.end();
    else if (op === 'flush') await turn();
    else port.input(op,side);
    steps.push({op:command,events:events.splice(0)});
  }
  if (port) {
    port.check();
    assert.equal(ends.a.closed,true);
  } else {
    assert.ok(inner.closed && ends.b.closed);
    await turn();
    assert.deepEqual(events,[]);
  }
  return {name,kind,steps};
}

// Schedules from the upstream link, telling, IPC and WebSocket unit cases,
// extended with late callbacks, listener replacement and reentrant closure.
const twoDeep = Array.from({length:40}, (_,i) =>
  'send/a/' + hex([2*i+1]) + ' send/a/' + hex([2*i+2]) + ' flush').join(' ');
const schedules = {
  memory:{
    ordered:'init send/a/01 send/a/02 flush messages/b send/a/03 flush close/a flush',
    streaming:'init messages/b ' + twoDeep + ' close/a flush',
    closeDelay:'init closes/a closes/b messages/b close/a send/a/01 flush send/b/02 flush closes/a',
    inFlight:'init messages/a send/b/01 close/a flush',
    listenerCloses:'init closes/a closes/b send/a/01 send/a/02 flush messages/b/close flush',
    detach:'init messages/a closes/a close/a flush send/b/01 flush',
    alreadyClosed:'init close/a flush messages/a closes/a send/b/01 flush',
    replace:'init messages/b/close messages/b closes/a closes/b send/a/00ff send/b/0708 flush messages/a close/b flush',
    concurrentClose:'init closes/a closes/b send/a/01 send/b/02 close/b close/a flush',
  },
  telling:{
    local:'init closes/a close/a close/a close/b flush closes/a',
    remote:'init closes/a close/b flush close/a closes/a',
    silent:'init closes/a end/a close/a close/b flush closes/a',
    late:'init close/a closes/a flush',
    bothWays:'init messages/a messages/b send/b/01 send/a/02 flush close/a flush',
    reenterPeerClose:'init closes/a/close close/b flush close/a',
    reenterPeerEnd:'init closes/a/end close/b flush end/a',
    reenterLocalClose:'init closes/a/close close/a flush',
    reenterSilentClose:'init closes/a/close end/a flush',
    peerPending:'init closes/a closes/b close/b close/a flush closes/a',
  },
  ipc:{
    queued:'init/open receive/01 other receive/02 messages/a receive/03 close/a',
    backpressure:'init/open closes/a send/a/01/blocked send/a/02/blocked callback/ok callback/ok close/a',
    thrown:'init/open closes/a messages/a send/a/01 send/a/02/throw peer receive/03 callback/ok',
    callbackError:'init/open closes/a messages/a send/a/01 callback/error send/a/02 peer receive/03',
    delayedError:'init/open closes/a messages/a send/a/01 send/a/02/blocked callback/ok receive/000aff send/a/03 callback/error callback/error peer',
    remote:'init/open closes/a messages/a send/a/01 peer send/a/02 peer receive/03 callback/error',
    local:'init/open closes/a close/a close/a peer',
    disconnected:'init/closed closes/a messages/a send/a/01 close/a',
    lateCallback:'init/open send/a/01 closes/a close/a callback/error closes/a',
    listenerCloses:'init/open receive/01 receive/02 closes/a messages/a/close receive/03 peer',
  },
  websocket:{
    buffered:'init/connecting send/a/01 send/a/02 open messages/a receive/07 close/a peer',
    closing:'init/closing closes/a send/a/01 close/a',
    closed:'init/closed closes/a send/a/01 close/a',
    remote:'init/open closes/a peer peer send/a/01',
    error:'init/open closes/a error peer send/a/01',
    text:'init/open closes/a other peer send/a/01',
    closeWhileConnecting:'init/connecting closes/a send/a/01 close/a error open peer close/a',
    errorWhileConnecting:'init/connecting closes/a send/a/01 error open peer',
    thrown:'init/open closes/a send/a/01/throw send/a/02 error peer',
    bufferedThrow:'init/connecting closes/a send/a/01 send/a/02 open/throw send/a/03 error peer',
    listenerCloses:'init/open receive/00ff receive/03 closes/a messages/a/close receive/04 peer',
    remoteWhileConnecting:'init/connecting closes/a send/a/01 peer open send/a/02',
  },
};

// Interleave actions reproducibly without a clock, global mocks or random
// input. Keep the exact sequence in the fixture for independent V replay.
let seed = 0x24110871;
function pick(values) {
  seed = (Math.imul(seed,1664525) + 1013904223) >>> 0;
  return values[Math.floor(seed * values.length / 2**32)];
}
function generated(kind) {
  const pair = kind === 'memory' || kind === 'telling';
  const init = pair ? 'init' : kind === 'ipc' ? 'init/open' : pick(['init/connecting','init/open']);
  const pool = pair ? ['messages/a','messages/b','send/a/0102','send/b/00ff','closes/a','closes/b','flush']
    : ['messages/a','receive/0102','receive/ff','send/a/0a','closes/a',kind === 'ipc' ? 'other' : 'open'];
  const exits = pair ? ['close/a','close/b',kind === 'telling' ? 'end/a' : 'close/b']
    : ['peer','close/a','send/a/ff/throw',kind === 'ipc' ? 'peer' : 'error'];
  const trace = [init,'closes/a'];
  for (let i=0; i<12; i++) trace.push(pick(pool));
  trace.push(pick(exits));
  for (let i=0; i<4; i++) trace.push(pick(pool));
  trace.push(...(pair ? ['flush','closes/a'] : ['peer','closes/a']));
  return trace.join(' ');
}

// Source-only checks for the upstream retention cases. Node 24 queryObjects
// forces a full collection before counting instances of a local class. This
// avoids GC scheduling assumptions, heap-size baselines and exposed gc flags.
// A tagged owner models a closed link's host without loading the host runtime.
async function checkRetention() {
  class Page extends Uint8Array {}
  const [sender,receiver] = pi.memoryLinkPair();
  const page = () => new Page(1024 * 1024);
  let delivered = 0, alive;
  receiver.onMessage(data => {
    assert.ok(data instanceof Page);
    if (++delivered < 80) sender.send(page());
    else if (delivered === 80) alive = queryObjects(Page);
  });
  sender.send(page());
  sender.send(page());
  await turn();
  assert.equal(delivered,81);
  assert.ok(alive >= 1 && alive < 40, 'Delivered pages retained while a later one waits');
  sender.close();
  await turn();

  class Owner { heard = 0; }
  function callback() {
    const owner = new Owner();
    return () => { owner.heard++; };
  }
  function attach(link) {
    const listener = callback();
    link.onMessage(listener);
    link.onClose(listener);
  }
  const [a,b] = pi.memoryLinkPair();
  attach(a);
  const pairs = ['peer','local','end'].map(() => {
    const [inner,peer] = pi.memoryLinkPair();
    const tell = callback();
    const link = new pi.TellingLink(inner,{linkLost:tell,linkClosed:tell});
    link.onClose(callback());
    return {link,peer};
  });
  assert.equal(queryObjects(Owner),7);
  a.close();
  pairs[0].peer.close();
  pairs[1].link.close();
  pairs[2].link.end();
  await turn();
  attach(a);
  for (const {link} of pairs) link.onClose(callback());
  await turn();
  assert.equal(queryObjects(Owner),0);
  // Keep the closed links reachable across the preceding collection.
  assert.ok(a.closed && b.closed);
  for (const {link,peer} of pairs) {
    assert.ok(peer.closed);
    let notified = false;
    link.onClose(() => { notified = true; });
    assert.ok(notified);
  }
}

await checkRetention();
const cases = [];
for (const [kind, examples] of Object.entries(schedules)) {
  for (const [name,schedule] of Object.entries(examples)) cases.push(await replay(kind,name,schedule));
  for (let i=1; i<=12; i++) cases.push(await replay(kind,'seeded' + i,generated(kind)));
}
const output = '{\n  "revision": "' + revision + '",\n  "cases": [\n'
  + cases.map(item => '    ' + JSON.stringify(item)).join(',\n') + '\n  ]\n}\n';
const target = new URL('../hashish/internal/chord/testdata/pi-transports.json',import.meta.url);
if (mode === '--write') writeFileSync(target,output);
else assert.ok(readFileSync(target,'utf8') === output,'Chord transport fixture changed');
const steps = cases.flatMap(item => item.steps);
console.log('Chord transports:',cases.length,'traces,',steps.length,'steps,',
  steps.reduce((n,step) => n+step.events.length,0),'events',mode);
