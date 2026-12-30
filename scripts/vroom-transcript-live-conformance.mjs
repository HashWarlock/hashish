// Instrument the real pinned store and row cache. V replays object
// identities and deliveries, never the documents or their contents.
import assert from 'node:assert/strict';
import {source,evaluate,save} from './lib-pinned-roam.mjs';

const read = file => source('plugins/transcript/' + file + '.ts');
const original = evaluate(read('live-store'),{},'({LiveStore,showsQueuedInput})');
const Cached = evaluate(read('row-cache'),{},'RowCache');
const checks = [],sessions = [],rows = [],queue = [];
const refs = new WeakMap();
let serial = 0;
function ref(object) {
  if (object === undefined) return 0;
  if (!refs.has(object)) refs.set(object,++serial);
  return refs.get(object);
}
function input(docs) {
  const live = docs['pi.live'] ?? {};
  return {answer:ref(live.generation?.message),busy:live.run !== undefined,
    failure:ref(live.runFailure),compactions:ref(live.compactions),queued:ref(docs['pi.inbox']?.items),
    tools:(live.tools ?? []).map(s => ({key:s.callId,ref:ref(s)})),
    nested:(live.nestedTools ?? []).map(s => ({key:s.parentCallId,ref:ref(s)}))};
}
class LiveStore extends original.LiveStore {
  events = [];
  told = [];
  empty = this.get('queued');
  nextId = 0;
  serial = 0;
  constructor(schedule) {
    super(flush => {
      const ticket = ++this.serial;
      return schedule(() => {
        flush();
        this.record('frame',{ticket});
      });
    });
    sessions.push({events:this.events});
  }
  record(op,args) {
    const view = {answer:ref(this.get('answer')),busy:this.get('busy'),failure:ref(this.get('failure')),
      compactions:ref(this.get('compactions')),queued:this.get('queued') === this.empty ? 0 : ref(this.get('queued')),
      slots:Object.fromEntries([...this.get('slots')].map(([id,obj]) => [id,ref(obj)])),
      nested:Object.fromEntries([...this.get('nested')].map(([id,list]) => [id,list.map(ref)]))};
    this.events.push({op,...args,view,told:this.told.splice(0)});
  }
  set(docs) {
    const prior = this.serial;
    super.set(docs);
    this.record('publish',{input:input(docs),ticket:this.serial === prior ? 0 : this.serial});
  }
  subscribe(key,fn) {
    const id = ++this.nextId;
    const off = super.subscribe(key,() => {this.told.push(id); fn()});
    this.record('subscribe',{key,id});
    return () => {off(); this.record('unsubscribe',{id})};
  }
  settle() {super.settle(); this.record('settle',{})}
}
class RowCache extends Cached {
  row(key,inputs,build) {
    let made = 0;
    const result = super.row(key,inputs,() => {
      const row = build();
      made = ref(row);
      return row;
    });
    rows.push({op:'row',key,inputs:inputs.map(ref),made,output:ref(result)});
    return result;
  }
  sweep() {super.sweep(); rows.push({op:'sweep'})}
}
for (const [name,count] of [['live-store',5],['row-cache',1]]) {
  const start = checks.length;
  evaluate(read('test/' + name + '.test'),{assert,LiveStore,RowCache,
    describe:(_,run) => run(),it:(title,run) => {run();checks.push(title)}});
  assert.equal(checks.length - start,count);
}
// Two subscriptions of one callback retire independently. Removing a call
// invalidates both its group and the call-specific observer.
let flush;
const live = new LiveStore(run => {flush = run; return () => {flush = undefined}});
const noop = () => {};
const off = live.subscribe('answer',noop);
for (const key of ['nested:a','slot:a','slots','nested','answer','busy','failure','compactions','queued']) {
  live.subscribe(key,noop);
}
const a = {callId:'a'}, b = {callId:'b'}, child = {parentCallId:'a'};
const active = {run:{},generation:{message:{}},tools:[a,b],nestedTools:[child]};
live.set({'pi.live':active});
flush();
live.set({'pi.live':{...active,tools:[b,a],nestedTools:[child]}});
live.set({'pi.live':{...active,generation:{message:{}},nestedTools:[child,{parentCallId:'a'}]}});
off(); off();
live.settle();
live.set({'pi.live':{runFailure:{},compactions:[]}});
live.set({});
flush();
for (const mode of ['steer','followUp','write']) {
  for (const kind of ['','pi.user','pi.things.reply','pi.things.request-status','pi.things.elevation-ended']) {
    queue.push({mode,kind,show:original.showsQueuedInput({mode,entry:{kind}})});
  }
}
save('internal/roomtranscript/testdata/pi-live.json',{checks,sessions,rows,queue});
console.log('PASS',checks.length,'callbacks',sessions.length,'sessions',
  sessions.flatMap(s => s.events).length,'events',rows.length,'cache operations',queue.length,'visibility cases');
