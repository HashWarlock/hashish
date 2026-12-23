// Node 24. Run the unmodified pinned keepConnected with an in-memory
// clock, sockets and promises. No package installation, network or sleeps.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';

const [repo,mode] = process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length !== 4)
  throw Error('Usage: node scripts/vroom-connection-conformance.mjs <pi-repository> --check|--write');
const {revision,projects} = JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[0-9a-f]{40}$/);
const git = (...args) => execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'},
});
assert.equal(git('cat-file','-t',revision).trim(),'commit');
const root = revision + ':packages/chord';
assert.equal(git('rev-parse','--verify',root).trim(),projects['packages/chord'].tree);
const ts = git('cat-file','blob',root + '/src/surfaces/connection.ts');
const js = stripTypeScriptTypes(ts,{mode:'strip'});
assert.doesNotMatch(js,/\bimport\s*[(.'"]|^\s*import\s/m);
const pi = await import('data:text/javascript;base64,' + Buffer.from(js).toString('base64'));
assert.deepEqual([pi.RETRY_INITIAL_MS,pi.RETRY_MAX_MS,pi.STABLE_MS,pi.CONNECT_TIMEOUT_MS,
  pi.STALE_MS,pi.WAKE_GRACE_MS],[250,5000,10000,20000,25000,1000]);

// The host assigns one increasing ID to each handle created by Pi.
// Only a live handle can be cancelled. A remote drop is an input, while
// a local close is an output followed immediately by its notification.
const cases = [];
async function run(name,script,start=0) {
  const steps = [], links = new Map(), timers = new Map(), questions = new Map();
  let now = start, offline = false, serial = 0, link = 0, question = 0;
  let wake, handle, status, intents;
  const emit = (kind,fields={}) => intents.push({kind,...fields});
  const options = {
    environment:{
      now:() => now,
      online:() => !offline,
      onWake(listener) {
        wake = listener;
        emit('watch');
        return () => { wake = undefined; emit('unwatch') };
      },
      after(ms,callback) {
        const id = ++serial, due_ms = now + ms;
        assert.ok(Number.isSafeInteger(due_ms) && ms >= 0);
        timers.set(id,{due_ms,callback});
        emit('schedule',{id,due_ms});
        return () => { if (timers.delete(id)) emit('cancel',{id}) };
      },
    },
    open(events) {
      assert.equal(link,0,name);
      const id = ++serial;
      link = id;
      let notify;
      const drop = () => {
        if (link !== id) return;
        link = 0;
        notify();
      };
      links.set(id,{events,drop});
      emit('open',{id});
      return {
        onClose(fn) { notify = fn },
        close() { emit('close',{id}); drop() },
      };
    },
    onState(state) { status = state; emit('report',{state}) },
    canRetry() {
      assert.equal(question,0,name);
      question = ++serial;
      const pending = Promise.withResolvers();
      questions.set(question,pending);
      emit('can_retry',{id:question});
      return pending.promise;
    },
  };
  // Script rows are event, absolute time, optional prior handle, offline.
  // Omitting the time on a timer delivers it precisely at its deadline.
  for (const row of [['start',start],...script,['stop']]) {
    let [kind,at_ms,id,disconnected=false] = typeof row === 'string' ? [row] : row;
    if (['opened','received','closed'].includes(kind)) id ??= link;
    if (kind === 'timer') id ??= timers.keys().next().value;
    if (kind.startsWith('retry_')) id ??= question;
    if (kind === 'timer') at_ms ??= timers.get(id)?.due_ms;
    now = at_ms ?? now;
    offline = disconnected;
    intents = [];
    assert.ok(now >= (steps.at(-1)?.event.at_ms ?? 0),name);
    const event = {kind,at_ms:now,...(id ? {id} : {}),...(offline ? {offline} : {})};
    switch (kind) {
      case 'start': handle = pi.keepConnected(options); break;
      case 'opened': links.get(id).events.opened(); break;
      case 'received': links.get(id).events.received(); break;
      case 'closed': links.get(id).drop(); break;
      case 'wake': wake?.(); break;
      case 'timer': {
        assert.ok(id > 0 && id <= serial,name);
        const timer = timers.get(id);
        if (timer && timer.due_ms <= now) {
          timers.delete(id);
          timer.callback();
        }
        break;
      }
      case 'retry_allowed':
      case 'retry_denied':
      case 'retry_rejected': {
        const answer = questions.get(id);
        if (question === id) question = 0;
        if (kind === 'retry_rejected') answer.reject(Error('offline'));
        else answer.resolve(kind === 'retry_allowed');
        break;
      }
      case 'stop': handle.stop(); break;
      default: throw Error('Unknown fixture event ' + kind);
    }
    await Promise.resolve();
    assert.ok(timers.size <= 1,name);
    const timer = timers.keys().next().value ?? 0;
    steps.push({event,intents,status,stopped:!wake,link,timer});
  }
  assert.equal(link,0,name);
  assert.equal(timers.size,0,name);
  assert.equal(wake,undefined,name);
  cases.push({name,steps});
}

// Pi's test/surfaces/connection.test.ts cases, plus boundary and race orders.
await run('growing pause and cap',Array.from({length:8},() => ['closed','retry_allowed','timer']).flat());
await run('one pending question across drops',[
  ...Array.from({length:8},() => ['closed','timer']).flat(),'retry_allowed','closed','retry_denied',
]);
for (const elapsed of [9999,10000,10001]) {
  await run('stable after opening ' + elapsed,[
    'closed','retry_allowed','timer',['opened',8000],['closed',8000+elapsed],'timer',
  ]);
}
await run('offline timer and next pause',[['closed',0,1,true],'retry_allowed','timer','closed','timer']);
await run('wake bypasses offline delay',[
  ['closed',0,1,true],['wake',1000],['timer',5000,3],'closed','timer','closed','timer',
]);
await run('handshake deadline',[['timer',19999],'timer','retry_allowed','timer','opened']);
await run('open wins at deadline',[['opened',20000],['timer',20000,2],'received']);
await run('timeout wins at deadline',['timer',['opened',20000,1],'timer',['received',20251,1],'opened']);
await run('offline handshake timeout',[['timer',20000,2,true],'timer']);
await run('permission denied while waiting',['closed','retry_denied',['timer',250,3],'wake']);
await run('permission denied during reconnect',['closed','timer','retry_denied','wake']);
await run('permission denied after reconnect',['closed','timer','opened','wake','retry_denied']);
await run('permission check rejected',['closed','retry_rejected','timer','closed','retry_allowed','timer']);
await run('earlier answer cannot stop later question',[
  'closed','retry_allowed','timer','closed',['retry_denied',250,4],'timer','retry_denied',
]);
await run('wake buys one immediate retry',[
  'opened',['wake',10000],'closed','timer','closed','timer',
]);
await run('wake during handshake',['wake','timer','timer','opened']);
await run('wake grace for overdue ping',['opened',['wake',30000],['timer',30999],'timer','timer']);
await run('frame during wake grace',['opened',['wake',30000],['received',30999],'timer']);
await run('ping still fresh at exact boundary',['opened','wake',['received',1],'timer']);
await run('silence beyond boundary',['opened','wake',['timer',25000],'timer','timer']);
await run('second wake replaces earlier timer',[
  'opened',['received',10000],'wake',['wake',35000],['timer',35001,3],'timer','timer',
]);
for (const elapsed of [25999,26000,26001]) {
  await run('drop after wake ' + elapsed,[
    'opened','wake',['received',10000],'timer',['closed',elapsed],'timer',
  ]);
}
await run('old frames cannot refresh a new link',[
  'closed','timer','opened','wake',['opened',2000,1],['received',23000,1],['closed',23000,1],'timer','timer',
]);
await run('timer cancellation on stop',['stop',['opened',1,1],['timer',20000,2],'wake']);
await run('stop during stale check',['opened','wake','stop',['timer',25001,3],'wake']);
await run('stop during retry',['closed','stop','retry_denied',['timer',250,3]]);
await run('deny before zero delay callback',['wake','closed','retry_denied',['timer',0,3]]);
await run('late timer at large time',['opened','wake',['timer',1_900_000_060_000],'timer'],1_900_000_000_000);

const steps = cases.flatMap(c => c.steps);
const actions = steps.flatMap(step => step.intents);
const pauses = cases[0].steps.filter(s => s.event.kind === 'closed')
  .map(s => s.intents.find(i => i.kind === 'schedule').due_ms - s.event.at_ms);
assert.deepEqual(pauses,[250,500,1000,2000,4000,5000,5000,5000]);
assert.equal(cases[1].steps.flatMap(s => s.intents).filter(i => i.kind === 'can_retry').length,2);
const path = new URL('../hashish/internal/chord/testdata/pi-connection.json',import.meta.url);
const content = JSON.stringify({revision,cases},null,2) + '\n';
if (mode === '--write') writeFileSync(path,content);
else assert.equal(readFileSync(path,'utf8'),content,'Chord connection fixture differs from pinned Pi');
console.log('Chord connection:',cases.length,'traces,',steps.length,'events,',actions.length,'intents',mode);
