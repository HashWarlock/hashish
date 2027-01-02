// Pi (MIT, docs/vroom/PI-LICENSE). Execute the original parser and
// draft tests, the make-state calculation and the actual save callback.
// React scheduling, account calls and writes use synchronous stand-ins.
import assert from 'node:assert/strict';
import {evaluate, save, source} from './lib-pinned-roam.mjs';

const read = name => source('plugins/mcp/' + name);
const paths = evaluate(source('src/api/v1/shared/full-paths.ts'), {}, '{isFullPath,lastName}');
const commands = evaluate(read('command-line.ts'), {}, '{parseCommandLine,formatCommandLine}');
const draft = evaluate(read('transport-draft.ts'), {...paths, ...commands},
  '{checkedTransport,draftOf,NO_DRAFT,nameOf}');
const own = read('own.ts');
const sameTransport = evaluate(own.slice(own.indexOf('export function sameTransport'),
  own.indexOf("/** The MCP server's sign-in flow")), {}, 'sameTransport');
const parsed = [], checked = [], names = [], tests = [];
const harness = {assert, ids: {folder: v => v}, describe: (_, run) => run(),
  it: (name, run) => { run(); tests.push(name); }, sameTransport, ...commands, ...draft,
  parseCommandLine(line) {
    const result = commands.parseCommandLine(line);
    parsed.push({line, valid: !!result, ...result, formatted: result && commands.formatCommandLine(result)});
    return result;
  },
  checkedTransport(input) {
    const result = draft.checkedTransport(input);
    checked.push({input, ...result});
    return result;
  },
  nameOf(transport) {
    const name = draft.nameOf(transport);
    names.push({transport, name});
    return name;
  }
};
for (const name of ['command-line', 'transport-draft']) evaluate(read('test/' + name + '.test.ts'), harness);
assert.equal(tests.length, 7);
for (const line of ['run $HOME * a|b ; echo', "run　'' a\\ b", 'run "C:\\data\\file"'])
  harness.parseCommandLine(line);
for (const folder of ['\\\\host\\share', '\\\\host', 'C:/folder', 'C:relative'])
  harness.checkedTransport({...draft.NO_DRAFT, kind: 'stdio', folder, command: 'server'});
for (const url of ['https://www.example.org/test','http://[::1]:4080/mcp','https://api.docs.net/'])
  harness.nameOf({kind: 'http', url});

const text = read('server-make.tsx');
const make = evaluate('function make(prefill) { let state; const onState = v => {state = v};\n' +
  text.slice(text.indexOf('const [draft,'), text.indexOf('\n\treturn (\n')) + '\nreturn state; }',
  {...draft, useMemo: f => f(), useState: f => [f()], useMakeState: (set, f) => set(f()), t: x => x}, 'make');
const web = {kind: 'http', url: 'https://mcp.acme.dev/mcp'};
const other = {kind: 'http', url: 'https://second.example.org/mcp'};
const local = {kind: 'stdio', command: 'server', args: ['--local'], folder: '/work'};
const made = [undefined, web, other, local].map(transport => {
  const state = make({transport, source: 'internal'});
  if (transport) assert.deepEqual(state.input, {transport});
  return {draft: transport ? draft.draftOf(transport) : draft.NO_DRAFT, ...state};
});

const src = read('server-settings.tsx');
const body = src.slice(src.indexOf('const saved = useMemo('), src.indexOf('\n\treturn (\n', src.indexOf('const saved = useMemo(')));
assert.match(body, /await edit\.setAlias[\s\S]*await edit\.setTransport/);
const runSave = evaluate('async function run({transport, alias, editedAlias, editedTransport, kept, edit, setShowTransportError, setEditedAlias, setEditedTransport}) {\n'
  + body + '\nawait save(); }', {...draft, sameTransport, disabled: false, action: {pending: false, run: f => f({})},
    useMemo: f => f()}, 'run');
const saves = [];
async function sample(transport, alias, editedAlias, editTransport, fail = false, kept = null) {
  const actions = [];
  const entered = editTransport?.url === '' ? draft.NO_DRAFT : editTransport && draft.draftOf(editTransport);
  const request = {transport, alias, editedAlias, editedTransport: entered, kept};
  const state = {...request, setShowTransportError: bad => {if (bad) actions.push('invalid')},
    setEditedAlias: f => {state.editedAlias = f(state.editedAlias)},
    setEditedTransport: f => {state.editedTransport = f(state.editedTransport)},
    edit: {setAlias: async () => {actions.push('alias')},
      setTransport: async () => {actions.push(fail ? 'refused' : 'route'); if (fail) throw Error('refused')}}};
  try {await runSave(state)} catch (err) {assert.ok(fail); assert.equal(err.message,'refused')}
  saves.push({...request, fail, actions, pending: !!state.editedTransport});
  return state;
}
await sample(web, '', undefined, undefined);
await sample(other, '', ' notes ', undefined);
await sample(web, 'notes', ' notes ', web);
await sample(web, 'notes', ' notes ', other);
await sample(web, 'notes', 'data', other);
await sample(web, 'notes', 'new', {url: ''});
await sample(web, 'notes', 'new', undefined, false, 'file');
const partial = await sample(web, 'notes', 'local', local, true);
assert.equal(partial.editedAlias, undefined);
assert.ok(partial.editedTransport);
await sample(web, 'local', partial.editedAlias, local);
await sample(local, 'local', '', web);
assert.deepEqual(saves[7].actions, ['alias','refused']);
assert.deepEqual(saves[8].actions, ['route']);
save('internal/mcpclient/testdata/pi-mcp-settings.json', {tests, parsed, checked, names, made, saves});
console.log(tests.length, 'Pi tests,', parsed.length, 'commands,', checked.length, 'drafts,', names.length,
  'names,', made.length, 'make states,', saves.length, 'save sequences');
