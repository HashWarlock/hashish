import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync, copyFileSync, statSync, writeFileSync, readFileSync } from 'node:fs';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { buildCatalog, download, load, oscal, projection, refresh, replaceVerified,
  validate } from '../../scripts/standards.mjs';

const reviewed = load();

test('reviewed catalog covers the five packs and active control families', () => {
  const controls = reviewed.catalog.controls;
  assert.equal(new Set(controls.map(c => c.id)).size, controls.length);
  assert.deepEqual([...new Set(controls.map(c => c.publisher))].sort(), ['CISA','DoD','IETF','NIST','NSA']);
  assert.equal(new Set(controls.filter(c => c.publisher === 'NIST').map(c => c.family)).size, 20);
  assert.ok(controls.some(c => c.id === 'nist.ac-2.1' && c.title === 'Automated System Account Management'));
  assert.ok(!controls.some(c => c.id === 'nist.ac-13')); // withdrawn in Rev 5
  assert.ok(reviewed.manifest.catalog.nistBase >= 300);
  assert.ok(reviewed.manifest.catalog.nistEnhancements >= 600);
  assert.ok(reviewed.manifest.catalog.nistWithdrawn > 0);
  assert.equal(reviewed.manifest.sources.length, 10);
});

// Rebuild the minimum OSCAL hierarchy using the checked-in active titles.
// No test downloads a source or relies on the upstream catalog being present.
function fixture() {
  const families = new Map(), bases = new Map();
  for (const row of reviewed.catalog.controls.filter(row => row.publisher === 'NIST')) {
    const family = row.family.toLowerCase(), id = row.id.slice(5);
    if (!families.has(family)) families.set(family, { id: family, controls: [] });
    const control = { id, title: ' ' + row.title.replaceAll(' ', '\n  '), props: [],
      parts: [{ name: 'statement', prose: 'Fixture statement' }] };
    if (id.includes('.')) {
      const parent = bases.get(id.split('.')[0]);
      (parent.controls ??= []).push(control);
    } else {
      bases.set(id, control);
      families.get(family).controls.push(control);
    }
  }
  families.get('ac').controls.push({ id: 'ac-9999', props: [{ name: 'status', value: 'withdrawn' }] });
  const version = reviewed.manifest.oscal.revision;
  return { catalog: { metadata: { version, title: 'SP 800-53 Rev ' + version, 'oscal-version': '1.2.3' },
    groups: [...families.values()] } };
}

test('select active controls and normalize titles, order and enhancement IDs', () => {
  const data = fixture();
  data.catalog.groups.reverse();
  const { catalog, withdrawn } = buildCatalog(data);
  assert.deepEqual(catalog, reviewed.catalog);
  assert.equal(withdrawn, 1);
});

test('malformed, duplicated, truncated or misplaced controls fail closed', () => {
  for (const corrupt of [
    data => data.groups.pop(),
    data => data.groups[0].controls.push(data.groups[0].controls[0]),
    data => { data.metadata.version = '4.0.0'; },
    data => { data.groups[0].controls[0].id = 'zz-9'; },
    data => { data.groups[0].controls[0].parts = []; },
    data => { data.groups[0].controls[0].title = '<script>'; },
    data => { data.groups[0].controls[0].props = [{ name: 'status', value: 'unknown' }]; },
    data => { data.groups[0].controls[0].controls = [{ id: 'ac-2.1' }]; },
  ]) {
    const input = fixture();
    corrupt(input.catalog);
    assert.throws(() => buildCatalog(input));
  }
  for (const corrupt of [
    pair => { pair.catalog.controls[0].rules = []; },
    pair => { pair.manifest.oscal.url = 'https://example.invalid'; },
    pair => { pair.manifest.sources[2].url = 'https://example.invalid'; },
    pair => { pair.manifest.catalog.nistBase--; },
  ]) {
    const pair = structuredClone(reviewed);
    corrupt(pair);
    assert.throws(() => validate(pair));
  }
});

test('release resolution pins the commit and detects changes beyond titles', async () => {
  const input = fixture();
  let tag = 'v1.6.0';
  const read = url => {
    const json = url.endsWith('/releases/latest') ? { tag_name: tag, draft: false, prerelease: false }
      : url.includes('/git/ref/') ? { ref: 'refs/tags/' + tag, object: { type: 'tag', sha: 'a'.repeat(40) } }
      : url.includes('/git/tags/') ? { tag, sha: 'a'.repeat(40), object: { type: 'commit', sha: 'b'.repeat(40) } }
      : input;
    return Buffer.from(JSON.stringify(json));
  };
  const { pin } = await oscal(read);
  assert.ok(pin.url.includes('/' + 'b'.repeat(40) + '/'));
  input.catalog.metadata.modified = 'unrelated publication timestamp';
  await assert.rejects(oscal(read, pin), /changed in place/);
  tag = 'v1.7.0';
  assert.deepEqual((await oscal(read, pin)).pin, pin);
  input.catalog.groups[0].controls[0].parts[0].prose = 'Revised statement';
  assert.notEqual((await oscal(read, pin)).pin.controlsSha256, pin.controlsSha256);
  for (tag of ['v1.5.0', 'v2.0.0-beta', '../invalid']) await assert.rejects(oscal(read, pin));
});

test('projection ignores site chrome and separates tasks from expected outcomes', () => {
  const url = 'https://www.nsa.gov/Cybersecurity/ZIG/Capabilities/User/#section-1-7-1';
  const section = (chrome, task) => Buffer.from(`<header>${chrome}</header>
    <h3 id="section-1-7-1">Activity</h3><table>Activity 1.7.1 Expected Outcomes ${'x'.repeat(220)}</table>
    <table>Implementation Tasks for Activity 1.7.1 ${task} ${'y'.repeat(220)}</table>
    <footer>Version ${chrome}</footer>`);
  const old = section('first', 'check');
  assert.equal(projection('tasks', url, old), projection('tasks', url, section('next', ' check ')));
  assert.notEqual(projection('tasks', url, old), projection('tasks', url, section('first', 'new')));
  assert.equal(projection('outcomes', url, old), projection('outcomes', url, section('next', 'new')));
  assert.throws(() => projection('tasks', url, Buffer.from('<html>Denied</html>')));
  assert.throws(() => projection('rfc', 'https://www.rfc-editor.org/rfc/rfc9700.txt', old));
  assert.throws(() => projection('pdf', '', Buffer.from('%PDF-replaced')));
  const document = { name: 'CPG.pdf', type: 'file', sha: '1'.repeat(40) };
  const index = files => projection('cset', '', Buffer.from(JSON.stringify(files)));
  assert.equal(index([document]), index([{ name: 'Other.pdf' }, document]));
  assert.notEqual(index([document]), index([{ ...document, sha: '2'.repeat(40) }]));
  assert.throws(() => index([]));
});

test('only bounded successful HTTP responses can be consumed', async () => {
  const url = 'https://example.invalid';
  assert.equal((await download(url, 4, (_, options) => {
    assert.equal(options.redirect, 'error');
    assert.equal(options.credentials, 'omit');
    return new Response('test');
  })).toString(), 'test');
  for (const response of [new Response(''), new Response('oversize'), new Response('denied', {status:403})]) {
    await assert.rejects(download(url, 4, () => response));
  }
});

test('temporary runner credentials only go to official GitHub API reads', async () => {
  const api = 'https://api.github.com/repos/usnistgov/oscal-content';
  const allowed = [api + '/releases/latest', api + '/git/ref/tags/v1.6.0',
    reviewed.manifest.sources.find(s=>s.kind === 'cset').url];
  const others = [reviewed.manifest.oscal.url, 'https://www.nsa.gov/', 'https://www.rfc-editor.org/',
    'https://api.github.com.invalid/repos/usnistgov/oscal-content/releases/latest',
    'https://api.github.com/repos/unrelated/project',api + '/../somewhere',api.replace('https:', 'http:') + '/releases/latest'];
  for (const url of [...allowed,...others]) {
    await download(url, 5, (_, options) => {
      assert.equal(options.redirect,'error');
      assert.equal(options.headers.Authorization,allowed.includes(url) ? 'Bearer local-test' : undefined);
      return new Response('ok');
    }, 'local-test');
  }
});

test('no-op and failed refreshes leave both files untouched, source-only changes update one file', async t => {
  const dir = mkdtempSync(join(tmpdir(), 'standards-test-'));
  t.after(() => rmSync(dir, { recursive: true }));
  for (const file of ['catalog.json', 'manifest.json']) {
    copyFileSync(new URL('../../security/standards/' + file, import.meta.url), join(dir, file));
  }
  const stamp = () => ['catalog.json', 'manifest.json'].map(f => statSync(join(dir, f), {bigint:true}).mtimeNs);
  const before = stamp();
  assert.deepEqual(replaceVerified(dir, reviewed, structuredClone(reviewed)), []);
  await assert.rejects(refresh(() => { throw Error('offline'); }, dir), /offline/);
  const damaged = structuredClone(reviewed);
  damaged.catalog.controls.pop();
  assert.throws(() => replaceVerified(dir, reviewed, damaged));
  assert.deepEqual(stamp(), before);
  const next = structuredClone(reviewed);
  next.manifest.sources[1].sha256 = '1'.repeat(64);
  assert.deepEqual(replaceVerified(dir, reviewed, next), ['manifest']);
  assert.deepEqual(load(dir), next);
});

// The publication helper runs only in Linux CI. Provide both fake executables
// on an isolated PATH. Never invoke Git, use a network or require a token.
test('review branch is reused and survives denied PR creation', { skip: process.platform !== 'linux' }, t => {
  const dir = mkdtempSync(join(tmpdir(), 'standards-pr-'));
  t.after(() => rmSync(dir, { recursive: true }));
  const runner = fileURLToPath(new URL('../../scripts/standards-pr.sh', import.meta.url));
  const trace = join(dir, 'trace'), summary = join(dir, 'summary');
  const fake = (cmd, script) => writeFileSync(join(dir, cmd),
    '#!/bin/bash\necho "' + cmd + ' $*" >> "$TRACE"\n' + script + '\nexit 0\n', {mode:0o700});
  fake('git', `case "$1" in
    ls-remote) [[ $EXISTING == 1 ]] && echo "$SHA";;
    rev-parse) echo "$SHA";;
    show) echo '41898282+github-actions[bot]@users.noreply.github.com';;
    diff)
      [[ $4 == -- && $2 == --cached && $CHANGED == 1 ]] && exit 1
      [[ $3 == FETCH_HEAD && $SAME != 1 ]] && exit 1
      [[ $3 == FETCH_HEAD^ && $OUTSIDE == 1 ]] && exit 1
    ;;
  esac`);
  fake('gh', `case "$1" in
    api) echo "$OPEN";;
    pr) [[ $DENIED == 1 ]] && exit 1;;
  esac`);
  function attempt(options) {
    writeFileSync(trace, '');
    const res = spawnSync('/bin/bash', [runner], { cwd:dir, encoding:'utf8', env:{
      TRACE:trace, PATH:dir, GITHUB_STEP_SUMMARY:summary, GITHUB_REF:'refs/heads/main',
      GITHUB_REPOSITORY:'owner/project', GITHUB_REPOSITORY_OWNER:'owner', GITHUB_REF_NAME:'main',
      GITHUB_SERVER_URL:'https://example.invalid', SHA:'a'.repeat(40), CHANGED:'1', OPEN:'0', ...options,
    }});
    assert.equal(res.status, options.DENIED || options.OUTSIDE ? 1 : 0, res.stderr);
    return readFileSync(trace, 'utf8');
  }
  assert.doesNotMatch(attempt({CHANGED:'0'}), /push|gh | commit /);
  const denied = attempt({DENIED:'1'});
  assert.match(denied, /git add -- security\/standards\/catalog.json security\/standards\/manifest.json\n/);
  assert.match(denied, /git push --force-with-lease=refs\/heads\/automation\/standards: origin HEAD:refs\/heads\/automation\/standards/);
  assert.ok(denied.indexOf('git push') < denied.indexOf('gh pr create'));
  assert.doesNotMatch(denied, /--delete|--auto|--merge|--approve/);
  assert.match(readFileSync(summary, 'utf8'), /compare\/main\.\.\.automation\/standards/);
  assert.doesNotMatch(attempt({EXISTING:'1', SAME:'1', OPEN:'1'}), /push|gh pr create| commit /);
  assert.doesNotMatch(attempt({EXISTING:'1', OUTSIDE:'1'}), /push|gh pr create| commit /);
  const update = attempt({EXISTING:'1', OPEN:'1'});
  assert.match(update, /--force-with-lease=refs\/heads\/automation\/standards:a{40} /);
  assert.doesNotMatch(update, /gh pr create/);
});
