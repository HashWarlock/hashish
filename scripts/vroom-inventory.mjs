// Read git objects only. No checkout, package installation or Pi execution.
import { execFileSync } from 'node:child_process';
import { readFileSync, readdirSync, statSync, writeFileSync } from 'node:fs';
import { createHash } from 'node:crypto';
import { checkCreationCoverage } from './vroom-creation-coverage.mjs';
import { checkItemCoverage } from './vroom-item-coverage.mjs';
import { checkRequestCoverage } from './vroom-request-coverage.mjs';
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
checkPluginIndex();
checkRequestCoverage({revision,git,ls,mode:process.argv[3]});
checkCreationCoverage({revision,git,ls,mode:process.argv[3]});
checkItemCoverage({revision,git,mode:process.argv[3]});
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
      const progress = result.match(/^\[Progress\]\(([^)]+)\) \S/);
      assert.ok(progress, 'Missing partial results and outstanding scope for ' + id);
      checkLocal(progress[1]);
      open++;
    }
  }
  assert.ok(row > 0 && verified > 0);
  const summary = verified + ' verified · ' + open + ' open · ' + (verified + open) + ' checks';
  assert.ok(text.includes('**' + summary + '**'), 'Update acceptance totals to ' + summary);
  console.log('Vroom acceptance', summary);
}

// Link direct comparisons by the pinned source path, never by a title or a
// guessed name. A source reference alone does not certify plugin behavior.
function checkPluginIndex() {
  const manifest=JSON.parse(readFileSync(new URL('../../hashish/internal/roomplugins/catalog.json',file),'utf8'));
  assert.equal(manifest.revision,revision);
  const folders=inventory.projects['apps/roam'].bundledPlugins;
  const catalog=new Map(manifest.plugins.map(p=>[p.name.slice(3),p]));
  assert.deepEqual([...catalog.keys()].sort(),[...folders].sort());
  const tests=files('apps/roam/plugins').filter(name=>/\.(test|spec)\.tsx?$/.test(name));
  const source=readFileSync(new URL('comparisons.md',file),'utf8');
  const links=new Map([...source.matchAll(/^\[(pi-[^\]]+)\]: \S+?\/apps\/roam\/plugins\/([^/]+)\//gm)]
    .map(([,id,plugin])=>[id,plugin]));
  const linked=new Map(folders.map(name=>[name,new Set()]));
  // Count one test file once even when several cases or generators cite it.
  // A citation alone cannot establish that every callback ran.
  const citations=new Set([...source.matchAll(/^\[pi-[^\]]+\]: \S+?\/apps\/roam\/plugins\/([^#\s]+\.(?:test|spec)\.tsx?)#L\d+$/gm)]
    .map(m=>m[1]));
  for(const path of citations)assert.ok(tests.includes(path),'Unrecognized plugin test '+path);
  for (const line of source.split(/\r?\n/).filter(row=>row.startsWith('| ['))) {
    const [,generator,refs]=line.split('|');
    for(const [,id] of refs.matchAll(/\]\[(pi-[^\]]+)\]/g)) {
      const name=links.get(id);
      if(name) linked.get(name).add(generator.trim());
    }
  }
  const without=folders.filter(name=>!linked.get(name).size);
  const header=[
    '# Bundled plugin replay index','',
    'The [acceptance check](acceptance.md#06-plugin-lifecycle-and-toolkit) covers each plugin’s actions, permission failures and recovery. It remains open. A linked generator exercises selected source functions. Full plugin behavior still needs a separate replay for each plugin. Shared packages and indirect coverage are excluded from the direct comparison count.','',
    'The pinned checkout contains '+tests.length.toLocaleString('en-US')+' test files across '+folders.length+' plugins. '+
      (without.length ? (folders.length-without.length)+' plugins have direct source comparisons and '+without.length+' have none.' :
        'Each plugin now has at least one direct source comparison.')+
      ' The comparison ledger cites '+citations.size+' distinct test files directly. '+(tests.length-citations.size)+
      ' have no direct citation. A citation identifies a source location. It does not certify that every test in the file passed. See [comparisons](comparisons.md) for the V implementations and test cases.','',
    'The [inventory check](../../scripts/vroom-inventory.mjs) validates the plugin names, upstream test counts and source references. Rebuild this page with `node scripts/vroom-inventory.mjs ../pi --write`.','',
    ...(without.length ? ['## Direct comparisons still needed','',
      without.map(name=>'`pi.'+name+'`').join(', ')+'.',''] : []),
    '## Pinned sources','',
    '| Plugin | Pi test files | Cited | Uncited | Direct comparison generators |',
    '| --- | ---: | ---: | ---: | --- |',
  ];
  const rows=folders.map(name=>{
    const item=catalog.get(name);
    assert.equal(item.name,'pi.'+name);
    const count=tests.filter(path=>path.startsWith(name+'/')).length;
    assert.equal(count,item.tests,'Stale test file count for '+name);
    const dest=inventory.repository+'/tree/'+revision+'/apps/roam/plugins/'+name;
    const cited=[...citations].filter(path=>path.startsWith(name+'/')).length;
    return '| ['+item.name+']('+dest+') | '+count+' | '+cited+' | '+(count-cited)+' | '+
      ([...linked.get(name)].join(', ')||'—')+' |';
  });
  const body=[...header,...rows,''].join('\n');
  const page=new URL('bundled-replay.md',file);
  if (process.argv[3]==='--write') writeFileSync(page,body);
  else {
    assert.equal(readFileSync(page,'utf8'),body,'Rebuild bundled-replay.md with --write');
    assert.deepEqual(without,[],'Each bundled plugin needs a direct comparison');
  }
  console.log('Vroom bundled plugins',folders.length,'plugins,',tests.length,'test files,',citations.size,'cited,',without.length,'without direct comparisons');
}
