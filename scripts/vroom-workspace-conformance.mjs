// Node 24. Only the pinned Chord decision functions run. No npm install,
// plugin code or filesystem discovery is involved in these fixtures.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { posix } from 'node:path';

const [repo, mode] = process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length !== 4)
  throw Error('Usage: node scripts/vroom-workspace-conformance.mjs <pi-repository> --check|--write');
const { revision, projects } = JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json', import.meta.url)));
assert.match(revision, /^[0-9a-f]{40}$/);
const git = (...args) => execFileSync('git', ['--no-replace-objects','-C',repo,...args], {
  encoding: 'utf8', env: {...process.env, GIT_NO_LAZY_FETCH: '1'},
});
assert.equal(git('cat-file','-t',revision).trim(), 'commit');
const root = revision + ':packages/chord';
assert.equal(git('rev-parse','--verify',root).trim(), projects['packages/chord'].tree);
const source = name => git('cat-file','blob',root + '/src/node/plugins/' + name + '.ts');
const discovery = source('discover');

function extract(text, name) {
  const start = text.search(new RegExp('^(?:export )?(?:async )?(?:function|class) ' + name + '\\b', 'm'));
  const end = text.indexOf('\n}', start);
  assert.ok(start >= 0 && end > start, 'Missing pinned function ' + name);
  return text.slice(start, end + 2);
}
const js = stripTypeScriptTypes([
  'import { createHash } from "node:crypto";',
  'import { dirname, isAbsolute, relative, sep, join } from "node:path/posix";',
  extract(source('base-inputs'), 'contentHash'),
  ...['posix','inside','leaves','matchesGlob','alternativesOf','globExpression',
    'workspaceMember','installTop','packageHash','UnknownRead','Manifests','manifestOf','packageOf']
    .map(name => extract(discovery, name)),
  'export { workspaceMember, installTop, Manifests, packageOf };',
].join('\n'), {mode:'strip'});
const pi = await import('data:text/javascript;base64,' + Buffer.from(js).toString('base64'));

// Ordered workspace lists have distinct semantics from chord.plugins.
// An exact later inclusion can lift an earlier exclusion. A broader
// pattern does not necessarily do so. Keep the path corpus portable.
const paths = [
  'plugins','plugins/reader','plugins/parser','plugins/draft','plugins/sub/reader',
  'apps/ui','apps/reader','packages/@acme/reader','packages/reader','..generated',
];
const lists = [
  [], ['*'], ['plugins/*'], ['./plugins/*/'], ['///plugins/*///'], ['.//plugins/*//'],
  ['././plugins/*'], ['plugins//reader'], ['plugins/./reader'], ['..generated'],
  ['{apps,plugins}/*','!plugins/draft'], ['**/reader','!./plugins/**'],
  ['plugins/*','!plugins/reader','plugins/reader'], ['!plugins/draft','plugins/*'],
  ['plugins/*','!plugins/*','plugins/reader'], ['plugins/reader','!plugins/*'],
  ['plugins/*','!!plugins/draft'], ['!!plugins/*','!!!plugins/draft'],
  ['!!!!plugins/*','!/plugins/reader/','!!./plugins/reader/'],
  ['!plugins/*'], ['**','!plugins/**','!apps/*','apps/ui'],
  ['{plugins/{reader,parser},apps/ui}'], ['packages/@*/*','plugins/[!d]*'],
  ['**','!**/reader','packages/@acme/reader','!apps/*'],
];
const memberships = lists.map(globs => ({
  globs, members: paths.filter(path => pi.workspaceMember(path, globs)),
}));

// Model the manifest cache under one synthetic POSIX repository. Run the
// actual ancestor walk for both accepted package.json workspace shapes.
const repository = '/fixture';
const relative = dir => posix.relative(repository, dir) || '.';
const installs = [];
async function install(dir, workspaces) {
  const results = [];
  for (const objectForm of [false, true]) {
    const manifests = {
      async of(above) {
        const key = relative(above);
        assert.ok(key === '.' || !key.startsWith('../'));
        const globs = workspaces[key];
        if (!globs) return {kind:'missing'};
        return {kind:'read', value:{workspaces:objectForm ? {packages:globs} : globs}};
      },
    };
    const top = await pi.installTop(posix.join(repository, dir), repository, manifests);
    results.push(relative(top));
  }
  assert.equal(results[0], results[1]);
  installs.push({dir, workspaces, top:results[0]});
}
await install('.', {'.':['**']});
await install('plugins/reader', {});
await install('plugins/reader', {'.':['plugins/*/']});
await install('plugins/draft', {'.':['!plugins/draft','plugins/*']});
await install('plugins/reader', {'.':['plugins/*','!plugins/reader','plugins/reader']});
await install('plugins/reader', {'.':['apps/*'], plugins:['*']});
await install('plugins/reader', {'plugins/reader':['**'], '.':['apps/*']});
await install('..generated', {'.':['..generated']});
await install('packages/@acme/reader', {'.':['**'], packages:['@*/*'], 'packages/@acme':['reader']});
await install('packages/@acme/reader', {'.':['**'], packages:['@*/*'], 'packages/@acme':['*','!reader']});
await install('packages/@acme/reader', {'.':['packages/**'], packages:[], 'packages/@acme':['apps/*']});
await install('suite/plugins/reader', {'.':['suite/*'], suite:['{plugins,apps}/*']});
await install('suite/plugins/draft', {'.':['**'], suite:['plugins/*','!plugins/draft']});
await install('suite/plugins/draft', {'.':['**','!**/draft'], suite:['plugins/*','!plugins/draft']});

// The V boundary takes the two lowercase digests. A missing parent
// preserves the own digest, even for a manifest with trailing whitespace.
const ownText = '{"name":"reader"}';
const topText = '{"workspaces":["plugins/*"]}';
const hashes = [
  [ownText], [ownText+'\n'], [ownText,topText], [ownText,topText+'\n'],
  [ownText+'\n',topText], [topText,ownText], [ownText,ownText],
  ['{"description":"Équipe 🚲"}','{"overrides":{"library":"1"}}'],
].map(([text,parent]) => {
  const own = pi.contentHash(Buffer.from(text));
  const above = parent === undefined ? '' : pi.contentHash(Buffer.from(parent));
  return {own, above, expected:pi.packageHash(own, above || undefined)};
});

// Keep Chord's manifest cache, JSON parser and byte hashing. Only reads
// come from memory. V materializes the exact same bytes under a temp dir.
// Normalize names to counts and digests to the scanner's external format.
const packages = [];
const layer = '/fixture/repo';
async function packageCase(files, source = 'repo/modules/plugin/src', boundary = 'repo') {
  const texts = Object.fromEntries(Object.entries(files).map(([dir,item]) =>
    [dir,typeof item === 'string' ? item : JSON.stringify(item)]));
  const manifests = new pi.Manifests({
    async readFile(path) {
      assert.equal(posix.basename(path), 'package.json');
      const key = relative(posix.dirname(path));
      if (!Object.hasOwn(texts, key)) throw Object.assign(new Error('missing'), {code:'ENOENT'});
      return Buffer.from(texts[key]);
    },
  });
  const result = await pi.packageOf(posix.join(repository, source), posix.join(repository, boundary), manifests);
  const item = result.package;
  const expected = item ? {
    dir:posix.relative(layer,item.dir) || '.', top:posix.relative(layer,item.top) || '.',
    digest:'sha256:' + item.hash, dependencies:item.dependencies.length, external:item.external.length,
  } : {};
  packages.push({source, boundary, files:texts, refused:result.kind === 'problem', expected});
}
const pluginDir = 'repo/modules/plugin';
const own = {name:'reader',dependencies:{a:'1',b:'2'},devDependencies:{ignored:'1'},chord:{external:['a']}};
const workspace = {workspaces:['modules/*'], overrides:{a:'1'}};
await packageCase({});
await packageCase({repo:{}}, 'repo');
await packageCase({repo:own});
await packageCase({repo:own, 'repo/modules':{name:'modules'}});
await packageCase({repo:workspace, [pluginDir]:own});
await packageCase({repo:{...workspace, overrides:{a:'2'}}, [pluginDir]:own});
await packageCase({repo:workspace, [pluginDir]:own, [pluginDir + '/src']:{dependencies:{c:'1'}}});
await packageCase({repo:workspace, 'repo/modules':{workspaces:{packages:['plugin']}}, [pluginDir]:own});
await packageCase({repo:workspace, 'repo/modules':{workspaces:['*','!plugin']}, [pluginDir]:own});
await packageCase({repo:{workspaces:['modules/*','!modules/plugin']}, [pluginDir]:own});
await packageCase({repo:workspace, [pluginDir]:own}, pluginDir, 'repo/modules');
await packageCase({repo:own}, pluginDir, 'repo/modules');
await packageCase({[pluginDir]:{dependencies:null, chord:{external:null}}});
await packageCase({[pluginDir]:{dependencies:'ignored', chord:{external:['a','a']}}});
await packageCase({[pluginDir]:{dependencies:['a','b'], chord:{external:[]}}});
await packageCase({repo:{...workspace, chord:{external:false}}, [pluginDir]:own});
await packageCase({[pluginDir]:{chord:{external:'a'}}});
await packageCase({repo:own, [pluginDir]:{chord:{external:['a',1]}}});
await packageCase({repo:own, [pluginDir]:'{'});
await packageCase({[pluginDir]:'\ufeff{}'});
assert.notEqual(packages[4].expected.digest,packages[5].expected.digest);

const tables = Object.entries({memberships,installs,hashes,packages}).map(([name,rows]) =>
  '  "' + name + '": [\n' + rows.map(row => '    ' + JSON.stringify(row)).join(',\n') + '\n  ]');
const output = '{\n  "revision": "' + revision + '",\n  "paths": ' + JSON.stringify(paths) +
  ',\n' + tables.join(',\n') + '\n}\n';
const target = new URL('../hashish/internal/roomplugins/testdata/pi-workspaces.json', import.meta.url);
if (mode === '--write') writeFileSync(target, output);
else assert.ok(readFileSync(target, 'utf8') === output, 'Chord workspace fixture changed');
console.log('Chord workspaces:', paths.length * memberships.length, 'membership decisions,',
  installs.length, 'install roots in both workspace forms,', hashes.length, 'package hashes,',
  packages.length, 'package lookups', mode);
