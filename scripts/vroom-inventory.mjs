// Read git objects only. No checkout, package installation or Pi execution.
import { execFileSync } from 'node:child_process';
import { readFileSync, readdirSync, statSync, writeFileSync } from 'node:fs';
import { createHash } from 'node:crypto';
import { strict as assert } from 'node:assert';

const revision = '24110871cb139a4a4cfb77fcec32cc6ceb147708';
const repo = process.argv[2];
if (!repo || !['--write', '--check'].includes(process.argv[3])) {
  throw new Error('Usage: node scripts/vroom-inventory.mjs <pi-repository> --check|--write');
}
const git = (...args) => execFileSync('git', ['--no-replace-objects', '-C', repo, ...args], { encoding:'utf8', maxBuffer:16*1024*1024 });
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
else {
  assert.equal(output, readFileSync(file, 'utf8'), 'Reference inventory differs');
  checkComparisons();
  checkAcceptance();
}

// Make a missing comparison, test or stale source location fail the same
// isolated job as the corresponding behavior check. Never follow a URL.
function checkComparisons() {
  const doc = new URL('comparisons.md',file);
  const text = readFileSync(doc,'utf8');
  const scripts = readdirSync(new URL('.',import.meta.url)).filter(f=>/^vroom-.*-conformance\.mjs$/.test(f));
  const linked = [];
  const used = new Set();
  for (const line of text.split(/\r?\n/).filter(s=>s.startsWith('| ['))) {
    const [,generator,source,impl,tests] = line.split('|');
    const script = generator.match(/\(\.\.\/\.\.\/scripts\/(vroom-.*-conformance\.mjs)\)/)?.[1];
    assert.ok(script,'Missing comparison script in '+generator);
    linked.push(script);
    assert.match(source,/\]\[pi-/,script+' needs a source reference');
    for (const [,key] of source.matchAll(/\]\[(pi-[^\]]+)\]/g)) used.add(key);
    assert.match(impl,/\.v(?:#L\d+)?\)/,script+' needs a V implementation');
    assert.match(tests,/(_test\.v|\.test\.mjs)(?:#L\d+)?\)/,script+' needs a test');
    for (const [,path] of (impl+tests).matchAll(/\]\((\.\.\/\.\.\/[^)#]+)(?:#[^)]+)?\)/g)) {
      assert.ok(statSync(new URL(path,doc)).isFile(),path);
    }
  }
  assert.deepEqual(linked.sort(),scripts.sort(),'Every comparison must have exactly one row');
  assert.ok(text.includes('These '+scripts.length+' comparisons use Pi'), 'Stale comparison count');
  const prefix = inventory.repository+'/blob/'+revision+'/';
  const definitions = [];
  const sources = new Map();
  for (const [,key,url] of text.matchAll(/^\[(pi-[^\]]+)\]: (\S+)/gm)) {
    definitions.push(key);
    assert.ok(url.startsWith(prefix),key+' uses a different revision');
    const target = url.slice(prefix.length).match(/^((?:apps|packages)\/[^#]+\.tsx?)#L([1-9]\d*)$/);
    assert.ok(target,'Missing pinned source line for '+key);
    const [,path,number] = target;
    if (!sources.has(path)) sources.set(path,git('cat-file','blob',revision+':'+path).split('\n'));
    assert.ok(sources.get(path)[Number(number)-1]?.trim(),'Missing line for '+key);
  }
  assert.deepEqual(definitions.sort(),[...used].sort(),'Source references and definitions differ');
  console.log('Vroom inventory',linked.length,'comparisons,',used.size,'pinned source references');
}

// Acceptance tracks workflows independently from the symbol comparisons.
// Validate the ledger locally, including source files outside the three main
// trees. No link in Markdown is used as a network destination.
function checkAcceptance() {
  const doc = new URL('acceptance.md', file);
  const root = new URL('../../', doc);
  const text = readFileSync(doc, 'utf8');
  const sources = new Set(git('ls-tree','-rz','--name-only',revision).split('\0').filter(Boolean));
  const prefix = inventory.repository + '/blob/' + revision + '/';
  function checkLocal(path) {
    const dest = new URL(path, doc);
    assert.ok(dest.href.startsWith(root.href) && !dest.search && statSync(dest).isFile(), path);
    if (dest.hash) {
      const headings = [...readFileSync(dest, 'utf8').matchAll(/^## (.+)$/gm)];
      assert.ok(headings.some(m => '#' + m[1].trim().toLowerCase().replace(/ +/g,'-') === dest.hash), path);
    }
  }
  let area = 0, row = 0, open = 0, verified = 0;
  for (const line of text.split(/\r?\n/)) {
    if (line.startsWith('## ')) {
      assert.ok(!area || row > 0, 'Empty acceptance section');
      area++;
      row = 0;
      assert.ok(line.startsWith('## ' + String(area).padStart(2, '0') + ' '), line);
      continue;
    }
    if (!line.startsWith('|') || line.startsWith('| ID |') || line.startsWith('|---')) continue;
    const parts = line.split('|').map(s => s.trim());
    assert.equal(parts.length, 8, line);
    const [,id,behavior,source,criteria,status,result] = parts;
    assert.equal(id, [area,++row].map(k => String(k).padStart(2, '0')).join('.'));
    assert.ok(criteria.length > 0, id);
    const link = behavior.match(/^\[[^\]]+\]\(([^)]+)\)$/);
    assert.ok(link, 'Missing guide for ' + id);
    checkLocal(link[1]);
    if (source === 'Hashish') {
      assert.ok(area >= 16, 'Missing Pi reference for ' + id);
    } else {
      const target = source.match(/^\[Pi\]\(([^)]+)\)$/)?.[1];
      assert.ok(target?.startsWith(prefix) && sources.has(target.slice(prefix.length)), id);
    }
    if (status === 'Verified') {
      const evidence = result.match(/^\[Evidence\]\(([^)]+)\) \S/);
      assert.ok(evidence, 'Missing evidence or scope for ' + id);
      checkLocal(evidence[1]);
      verified++;
    } else {
      assert.equal(status, 'Open', id);
      assert.equal(result, '—', id);
      open++;
    }
  }
  assert.ok(row > 0 && verified > 0);
  const summary = verified + ' verified · ' + open + ' open · ' + (verified + open) + ' checks';
  assert.ok(text.includes('**' + summary + '**'), 'Update acceptance totals to ' + summary);
  console.log('Vroom acceptance', summary);
}
