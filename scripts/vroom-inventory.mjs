// Read git objects only. No checkout, package installation or Pi execution.
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { createHash } from 'node:crypto';
import { strict as assert } from 'node:assert';

const revision = '24110871cb139a4a4cfb77fcec32cc6ceb147708';
const repo = process.argv[2];
if (!repo || !['--write', '--check'].includes(process.argv[3])) {
  throw new Error('Usage: node scripts/vroom-inventory.mjs <pi-repository> --check|--write');
}
const git = (...args) => execFileSync('git', ['-C', repo, ...args], { encoding:'utf8', maxBuffer:16*1024*1024 });
const ls = path => git('ls-tree', '-z', '--name-only', revision + ':' + path).split('\0').filter(Boolean);
const files = path => git('ls-tree', '-rz', '--name-only', revision + ':' + path).split('\0').filter(Boolean);
const inventory = { repository:'https://github.com/earendil-works/pi', revision, projects:{} };
for (const path of ['apps/roam','packages/durable','packages/chord']) {
  const { name, version, exports } = JSON.parse(git('show', revision + ':' + path + '/package.json'));
  const paths = files(path);
  const code = paths.filter(p => /\.tsx?$/.test(p));
  const tests = code.filter(p => /\.(test|spec)\.tsx?$/.test(p));
  const project = { name, version, tree:git('rev-parse',revision + ':' + path).trim(),
    typescriptFiles:code.length, testFiles:tests.length,
    testPathDigest:createHash('sha256').update(JSON.stringify(tests)).digest('hex'),
    exports:Object.keys(exports).sort(), sourceEntries:ls(path + '/src') };
  if (path === 'apps/roam') {
    project.bundledPlugins = ls(path + '/plugins').filter(p => paths.some(f => f.startsWith('plugins/' + p + '/')));
  }
  inventory.projects[path] = project;
}
const file = new URL('../docs/vroom/upstream.json', import.meta.url);
const output = JSON.stringify(inventory, null, 2) + '\n';
if (process.argv[3] === '--write') writeFileSync(file, output);
else assert.equal(output, readFileSync(file, 'utf8'), 'Reference inventory differs');
