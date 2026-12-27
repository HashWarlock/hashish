// Node 24. Compare worker decisions and control messages against three
// reviewed Chord modules. The script never loads a plugin or starts a worker.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';

const [repo, mode] = process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length !== 4)
  throw Error('Usage: node scripts/vroom-worker-conformance.mjs <pi-repository> --check|--write');
const { revision, projects } = JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json', import.meta.url)));
assert.match(revision, /^[0-9a-f]{40}$/);
const git = (...args) => execFileSync('git', ['--no-replace-objects','-C',repo,...args], {
  encoding:'utf8', env:{...process.env, GIT_NO_LAZY_FETCH:'1'},
});
assert.equal(git('cat-file','-t',revision).trim(), 'commit');
const root = revision + ':packages/chord';
assert.equal(git('rev-parse','--verify',root).trim(), projects['packages/chord'].tree);

// Check both published entry points. Listing an export here verifies its
// location and cited evidence. Only the fixtures below compare behavior.
const ledger = JSON.parse(readFileSync(new URL('../docs/vroom/worker-api.json', import.meta.url)));
assert.equal(ledger.revision, revision);
const packageExports = JSON.parse(git('cat-file','blob',root + '/package.json')).exports;
const mainPath = './workers', childPath = './workers/child';
function entry(path, file, expected) {
  assert.equal(file, 'packages/chord/src/node/workers/' + expected);
  assert.equal(packageExports[path].source, './src/node/workers/' + expected);
  return git('cat-file','blob',revision + ':' + file).replace(/^\/\/.*$/gm,'').trim();
}
// Accept only the named re-exports and the one explicit child barrel in
// the reviewed sources. Fail if a new export form would be skipped.
function named(text, entries) {
  const rows = [];
  const remainder = text.replace(/^export \{([^}]+)\} from "\.\/(\w+\.ts)";$/gm, (_,names,file) => {
    const module = git('cat-file','blob',root + '/src/node/workers/' + file);
    for (const name of names.split(',').map(s => s.trim()).filter(Boolean)) {
      assert.match(name,/^(?:type )?\w+$/);
      const symbol = name.replace(/^type /,'');
      const kind = name === symbol ? '(?:async )?function' : '(?:interface|type)';
      assert.match(module,new RegExp('^export ' + kind + ' ' + symbol + '\\b','m'));
      rows.push({symbol,file,entries});
    }
    return '';
  });
  assert.equal(remainder.trim(),'');
  return rows;
}
const child = named(entry(childPath,ledger.child,'child.ts'), [mainPath,childPath]);
const main = entry(mainPath,ledger.entry,'index.ts');
const include = 'export * from "./child.ts";';
assert.ok(main.startsWith(include));
const index = [...child,...named(main.slice(include.length), [mainPath])];
assert.equal(child.length,20);
assert.equal(index.length,26);
assert.equal(new Set(index.map(item => item.symbol)).size,index.length);
assert.deepEqual(ledger.api.map(({symbol,file,entries}) => ({symbol,file,entries})),index);
const local = path => readFileSync(new URL('../hashish/internal/chord/' + path,import.meta.url),'utf8');
for (const row of ledger.api) {
  const {implementation,source,test,check,status,behavior,scope} = row;
  assert.ok(behavior.trim() && scope.trim());
  if (status === 'Open') {
    for (const key of ['implementation','source','test','check']) assert.ok(!Object.hasOwn(row,key));
    continue;
  }
  assert.ok(['Matched','Adapted','Partial'].includes(status));
  assert.match(implementation,/^\w+$/);
  if (row.symbol === 'workerMain' || row.symbol === 'createWorkers') {
    const parent = row.symbol === 'createWorkers';
    assert.equal(source, parent ? '../engine/supervisor.v' : '../engine/room_worker.v');
    assert.equal(test, parent ? '../../../test/integration/vroom-supervisor.mjs' : '../../../test/integration/vroom-worker.mjs');
    assert.equal(check, parent ? 'exerciseRoomSupervisor' : 'exerciseRoomWorker');
    assert.match(local(source),new RegExp('^fn ' + implementation + '\\(','m'));
    assert.match(local(test),new RegExp('^export async function ' + check + '\\(','m'));
  } else {
    if (row.symbol === 'WorkersBuilt') {
      assert.equal(source,'../extensions/base.v');
      assert.equal(test,'../extensions/base_test.v');
    } else {
      assert.match(source,/^worker_(?:control|runs|lock|slot|route)\.v$/);
      assert.match(test,/^worker_\w+_test\.v$/);
    }
    assert.match(check,/^test_\w+$/);
    assert.match(local(source),new RegExp('^pub (?:fn|struct|enum) ' + implementation + '\\b','m'));
    assert.match(local(test),new RegExp('^fn ' + check + '\\(','m'));
  }
}
console.log('Chord workers API:',index.length,'public symbols checked, including',child.length,'shared child exports');

// Only the error helpers are runtime dependencies. Keep their definitions
// in the same module and remove the corresponding imports, without resolving
// files through the working tree or running package initialization.
const sources = ['data/errors','node/workers/control','node/workers/runs'].map(name => {
  const ts = git('cat-file','blob',root + '/src/' + name + '.ts');
  assert.deepEqual(ts.match(/^import (?!type ).*$/gm) ?? [],name === 'node/workers/control' ? [
    'import { ChordError, type FailureCause, isChordError } from "../../data/index.ts";',
    'import { chordErrorFromJson, thrownMessage } from "../../data/internal.ts";',
  ] : []);
  return ts.replace(/^import .*$/gm,'');
});
const js = stripTypeScriptTypes(sources.join('\n'), {mode:'strip'});
assert.doesNotMatch(js, /\bimport\s*[(.'"]|^\s*import\s/m);
const pi = await import('data:text/javascript;base64,' + Buffer.from(js).toString('base64'))
  .catch(error => { throw Error('Loading pinned Chord worker decisions: ' + error.message); });
assert.equal(pi.PROTOCOL_VERSION,5);

// Script digests are opaque to these decisions. Build a fresh script object
// per use. A repeated failure ID alone reuses the exact same failed object.
const scripts = [
  ['p','d1','one/p'], ['q','d2','one/q'], ['r','d2','one/r'], ['p','d3','one/p'],
  ['p','d1','two/p'], ['q','d2','two/q'], ['p','d1','one/P'], ['p','d1','one/p/'],
  ['broken','','one/broken',1], ['broken','','one/broken',2],
  ['broken','fixed','one/broken'], ['q','','one/q',4294967297],
  ['@team/東京','d4','dir with space/東京'], ['p','d1',''],
].map(([name,digest,dir,failed_id=0]) => ({name,digest,dir,failed_id}));
const failures = new Map();
function toScript(index) {
  const {name,digest,dir,failed_id} = scripts[index];
  if (failed_id && !failures.has(failed_id))
    failures.set(failed_id,{kind:'failed',plugin:name,error:new Error('Build refused')});
  const built = failed_id ? failures.get(failed_id) : {kind:'script',digest};
  return {plugin:{name,dir},built};
}
const groups = {
  empty:[], p:[0], q:[1], pair:[0,1], reversed:[1,0], added:[0,1,2], changed:[3,1],
  otherRoot:[4,5], moved:[4,1], caseChange:[6,1], trailingSlash:[7,1], renamed:[0,2],
  failed:[8], rebuilt:[9], mixed:[0,1,8], reordered:[8,1,0], retried:[0,1,9],
  repaired:[0,1,10], twoFailures:[8,11], samePluginTwice:[8,9], sparse:[0,11],
  duplicate:[0,0], overwritten:[0,3], repeatedFailure:[8,8], scoped:[12], emptyDir:[13],
};
const starts = Object.entries(groups).map(([name,indices]) => {
  const start = pi.startSetOf(indices.map(toScript));
  const loaded = Array.from(start.scripts,([name,record]) => ({name,...record}));
  const failed = Array.from(start.failed,build => {
    const [id] = Array.from(failures).find(([,object]) => build === object);
    return id;
  });
  const unbound = new Map(loaded.map(({name,digest}) => [name,{digest,dir:undefined}]));
  // Each vector follows the group order, including duplicates and failures.
  const compare = check => Object.values(groups).map(group => check(group.map(toScript)));
  return {name,indices,loaded,failed,same:compare(set => pi.sameStart(start,set)),
    runs:compare(set => pi.runsAll(start.scripts,set)),unbound:compare(set => pi.runsAll(unbound,set))};
});
assert.notEqual(failures.get(1),failures.get(2));

// Materialize an actual ChordError with private fields so a leak into a
// crossed error will break the comparison, even on nested report causes.
function makeError(record) {
  const options = {cause:new Error('private cause')};
  return record.code === undefined ? new Error(record.message,options)
    : new pi.ChordError({...record,details:{private:true}},options);
}
function errorFields(error) {
  assert.ok(error instanceof Error);
  const fields = {message:error.message};
  if (pi.isChordError(error)) {
    fields.code = error.code;
    if (error.reason !== undefined) fields.reason = error.reason;
  }
  return fields;
}
const reasons = [...new Set(Object.values(pi.CHORD_ERROR_REASONS).flat())];
const inputs = [{message:'plain'}, {message:''}, {message:'Line one\nRésumé 🧭'}];
for (const code of [...Object.keys(pi.CHORD_ERROR_REASONS),'no-such-code','constructor','__proto__']) {
  for (const reason of [undefined,...reasons,'unknown']) {
    inputs.push({message:'E',code,...(reason === undefined ? {} : {reason})});
  }
}
const errors = inputs.map(input => {
  const wire = pi.crossed(makeError(input));
  assert.deepEqual(wire,input);
  return {wire,back:errorFields(pi.uncrossed(wire))};
});

// The V API accepts typed errors. Check JS-only thrown values against Pi
// separately so these cases never masquerade as V object-model coverage.
const bad = {message:'bad',code:'invalid',reason:'args'};
const {proxy,revoke} = Proxy.revocable({},{});
revoke();
for (const value of [proxy,Object.create(null)])
  assert.deepEqual(pi.crossed(value),{message:'[an unprintable object]'});
assert.deepEqual(pi.crossed('text'),{message:'text'});
for (const key of ['message','code','reason']) {
  const value = makeError(bad);
  Object.defineProperty(value,key,{get() { throw Error('Unreadable'); }});
  assert.deepEqual(pi.crossed(value),key === 'message'
    ? {...bad,message:'[an unprintable object]'} : {message:'bad'});
}
const symbolic = makeError(bad);
Object.defineProperty(symbolic,'reason',{value:Symbol('args')});
assert.deepEqual(pi.crossed(symbolic),{message:'bad',code:'invalid'});

const none = {plugins:{added:[],changed:[],removed:[]},failed:[],objects:[]};
const changes = {added:['@team/a','@team/b'],changed:['core'],removed:['old']};
const waiting = {message:'wait',code:'unavailable',reason:'locked'};
const reports = [
  none,
  {plugins:{added:['@a/x'],changed:[],removed:[]},failed:[{plugin:'@a/y',error:{message:'broken'}}],
    objects:[{object:'a.one',kind:'restarted'},{object:'a.two',kind:'parked',
      cause:{kind:'waiting',error:{code:'unavailable',message:'w'}}}]},
  {plugins:changes,failed:[{plugin:'a',error:bad},{plugin:'b',error:{message:'odd',code:'unknown'}}],
    objects:['restarted','ended','retried'].map(kind => ({object:'example.'+kind,kind}))},
  ...['waiting','transient','broken','denied'].flatMap(kind =>
    [waiting,{message:'plain'},{message:'missing reason',code:'invalid'},
      {message:'revoked',code:'forbidden',reason:'revoked'}].map(error => ({
        plugins:changes,failed:[{plugin:'synthetic',error}],
        objects:[{object:'app.item',kind:'parked',cause:{kind,error}}],
      }))),
].map(input => {
  const wire = pi.crossedReport({
    plugins:input.plugins,
    failed:input.failed.map(f => ({...f,error:makeError(f.error)})),
    objects:input.objects.map(o => o.cause
      ? {...o,cause:{...o.cause,error:makeError(o.cause.error)}} : o),
  });
  assert.deepEqual(wire,input);
  const restored = pi.uncrossedReport(wire);
  const back = {
    plugins:restored.plugins,
    failed:restored.failed.map(f => ({...f,error:errorFields(f.error)})),
    objects:restored.objects.map(o => o.cause
      ? {...o,cause:{...o.cause,error:errorFields(o.cause.error)}} : o),
  };
  return {wire,back};
});

// Envelopes are transparent. Use JSON projections for the V API. Pi keeps
// an opaque JS Map by identity in its own process, checked independently.
const runs = new Map([['p',{digest:'d1',dir:'one/p'}]]);
assert.equal(pi.controlOf(pi.envelope({kind:'ready',idle:true,report:none,runs})).runs,runs);
assert.equal(pi.controlOf(new Uint8Array(1)),undefined);
const projected = Object.fromEntries(runs);
const envelopes = [
  {kind:'start',address:{kind:'worker',params:{}},start:{initial:true},scripts:[],lock:'sample'},
  {kind:'shutdown'}, {kind:'reload',scripts:[]}, {kind:'started'},
  {kind:'ready',idle:false,report:none,runs:projected}, {kind:'idle',idle:true}, {kind:'idle',idle:false},
  {kind:'fatal',error:bad}, {kind:'reloaded',report:reports[1].wire,runs:projected},
  {kind:'reload_failed',error:waiting,runs:projected},
].map(message => {
  const wire = pi.envelope(message);
  assert.equal(pi.controlOf(wire),message);
  return {message,wire};
});
const probes = [
  null,false,true,0,'started',[],['chord.workers'],{},{kind:'started'},
  {'chord.worker':{}},{'CHORD.WORKERS':{}},{'chord.workers':null},{'chord.workers':false},
  {'chord.workers':'opaque'},{'chord.workers':[]},{'chord.workers':{kind:'other'},extra:true},
].map(raw => {
  const message = pi.controlOf(raw);
  return {raw,present:message !== undefined,message:message ?? null};
});

const tables = Object.entries({scripts,starts,errors,reports,envelopes,probes}).map(([key,rows]) =>
  '  "' + key + '": [\n' + rows.map(row => '    ' + JSON.stringify(row)).join(',\n') + '\n  ]');
const output = '{\n  "revision": "' + revision + '",\n' + tables.join(',\n') + '\n}\n';
const target = new URL('../hashish/internal/chord/testdata/worker-conformance.json',import.meta.url);
if (mode === '--write') writeFileSync(target,output);
else assert.ok(readFileSync(target,'utf8') === output,'Chord worker fixture changed');
console.log('Chord workers:',starts.length,'start sets,',starts.length ** 2 * 3,'decisions,',
  errors.length,'errors,',reports.length,'reports,',envelopes.length,'envelopes,',probes.length,'probes',mode);
