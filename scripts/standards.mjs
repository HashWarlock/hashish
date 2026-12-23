// Only the two data files in security/standards are generated. Upstream text
// cannot define executable checks, alter a policy or choose a download URL.
import { createHash } from 'node:crypto';
import { readFileSync, writeFileSync, renameSync, rmSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { resolve } from 'node:path';

const root = fileURLToPath(new URL('../', import.meta.url));
const output = resolve(root, 'security/standards');
const nistUrl = 'https://csrc.nist.gov/pubs/sp/800/53/r5/upd1/final';
const api = 'https://api.github.com/repos/usnistgov/oscal-content';
const oscalPath = 'nist.gov/SP800-53/rev5/json/NIST_SP-800-53_rev5_catalog.json';
const oscalUrl = commit => `https://raw.githubusercontent.com/usnistgov/oscal-content/${commit}/${oscalPath}`;
const cisaDir = 'CSETWebApi/CSETWeb_Api/CSETWeb_ApiCore/Documents';
const cisaUrl = `https://raw.githubusercontent.com/cisagov/cset/7f9df390da40e872704e590fc12aee2991dfd027/${cisaDir}/CISA_CPG_REPORT_v1.0.1_FINAL.pdf`;
const cisaIndex = `https://api.github.com/repos/cisagov/cset/contents/${cisaDir}`;
const zig = (area, number) => `https://www.nsa.gov/Cybersecurity/ZIG/Capabilities/${area}/#section-${number}`;
const rfc = (number, section) => `https://www.rfc-editor.org/rfc/rfc${number}.html#section-${section}`;
const families = 'ac at au ca cm cp ia ir ma mp pe pl pm ps pt ra sa sc si sr'.split(' ');
const byId = (left, right) => left.id < right.id ? -1 : Number(left.id > right.id);
const sha = bytes => createHash('sha256').update(bytes).digest('hex');
const render = data => JSON.stringify(data, null, 2) + '\n';
const normalized = value => value.replace(/\s+/gu, ' ').trim();
function requireFact(ok, message) {
  if (!ok) throw new Error(message);
}

// This small, reviewed crosswalk covers precisely the references in the
// executable packs outside SP 800-53. No automatic inference of policy.
const crosswalk = [
  ['nsa.zig-6-7-2', 'NSA', 'ZIG', 'Workflow Enrichment Part 2', zig('Automation-and-Orchestration', '6-7-2')],
  ['nsa.zig-4-6-1', 'NSA', 'ZIG', 'Implement Enforcement Points', zig('Data', '4-6-1')],
  ['dod.zt-1-7-1', 'DoD', 'ZT', 'Deny User by Default Policy', zig('User', '1-7-1')],
  ['dod.zt-6-1-2', 'DoD', 'ZT', 'Organization Access Profile', zig('Automation-and-Orchestration', '6-1-2')],
  ['cisa.cpg-2-l', 'CISA', 'CPG', 'Secure Sensitive Data', cisaUrl + '#page=15', '1.0.1'],
  ['cisa.cpg-2-t', 'CISA', 'CPG', 'Log Collection', cisaUrl + '#page=17', '1.0.1'],
  ['ietf.rfc8259', 'IETF', 'RFC', 'Character Encoding, Parsers and Generators', rfc(8259, '8.1'), '8259'],
  ['ietf.rfc6750', 'IETF', 'RFC', 'Summary of Recommendations', rfc(6750, '5.3'), '6750'],
  ['ietf.rfc9700', 'IETF', 'RFC', 'Countermeasures', rfc(9700, '4.3.2'), '9700'],
];

function packs() {
  const refs = new Map();
  for (const key of ['nist', 'nsa', 'dod', 'cisa', 'ietf']) {
    const file = resolve(root, 'security/packs', key + '.json');
    const pack = JSON.parse(readFileSync(file, 'utf8'));
    requireFact(pack.id === key && /^\d+\.\d+\.\d+$/.test(pack.version), 'Invalid reviewed pack');
    for (const control of pack.controls) {
      const id = key + '.' + control.id;
      requireFact(!refs.has(id), 'Duplicate pack citation');
      refs.set(id, { publisher: pack.publisher, version: pack.version, url: control.url });
    }
  }
  return refs;
}

function titleOf(value) {
  requireFact(typeof value === 'string', 'Missing OSCAL title');
  const title = normalized(value);
  requireFact(title.length && Buffer.byteLength(title) <= 256 &&
    !/[\p{Cc}\p{Cf}<>]/u.test(title), 'Invalid OSCAL title');
  return title;
}

export function buildCatalog(input) {
  const { metadata, groups } = input.catalog;
  const revision = metadata.version;
  requireFact(/^5\.\d+\.\d+$/.test(revision) && metadata.title.includes('SP 800-53 Rev ' + revision) &&
    /^1\.\d+\.\d+$/.test(metadata['oscal-version']), 'Expected NIST SP 800-53 Revision 5 OSCAL');
  requireFact(groups.length === families.length &&
    groups.map(g => g.id).sort().join() === families.join(), 'Missing or duplicate NIST family');
  const controls = [], seen = new Set();
  let withdrawn = 0, enhancements = 0;
  function add(control, family, parent) {
    const { id, props, parts } = control;
    const prefix = parent ? parent + '.' : family + '-';
    requireFact(typeof id === 'string' && id.startsWith(prefix) && /^[1-9]\d{0,4}$/.test(id.slice(prefix.length)) &&
      !seen.has(id), 'Invalid or duplicate OSCAL control ID');
    seen.add(id);
    const statuses = props.filter(p => p.name === 'status');
    requireFact(statuses.length < 2 && statuses.every(p => ['withdrawn', 'active'].includes(p.value)),
      'Unknown OSCAL control status');
    const retired = statuses[0]?.value === 'withdrawn';
    if (retired) {
      withdrawn++;
    } else {
      requireFact(parts.some(p => p.name === 'statement' && (p.prose || p.parts?.length)),
        'Missing OSCAL statement');
      if (parent) enhancements++;
      controls.push({ id: 'nist.' + id, publisher: 'NIST', family: family.toUpperCase(),
        title: titleOf(control.title), url: nistUrl, revision });
    }
    for (const child of control.controls ?? []) {
      requireFact(!parent && (!retired || child.props.some(p => p.name === 'status' && p.value === 'withdrawn')),
        'Unexpected nested OSCAL enhancement');
      add(child, family, id);
    }
  }
  for (const group of groups) {
    requireFact(group.controls.length > 0, 'Empty NIST family');
    for (const control of group.controls) add(control, group.id);
  }
  const base = controls.length - enhancements;
  requireFact(base >= 280 && enhancements >= 600 && controls.length <= 5000, 'Unexpected NIST coverage');
  const refs = packs();
  for (const [id, publisher, family, title, url, revision] of crosswalk) {
    const ref = refs.get(id);
    requireFact(ref?.publisher === publisher && ref.url === url, 'Crosswalk differs from reviewed pack');
    controls.push({ id, publisher, family, title, url, revision: revision ?? 'pack-' + ref.version });
  }
  for (const [id, ref] of refs) {
    requireFact(controls.some(c => c.id === id && c.url === ref.url && c.publisher === ref.publisher),
      'Missing or changed pack citation, review the crosswalk');
  }
  return { catalog: { controls: controls.sort(byId) }, base, enhancements, withdrawn };
}

const gitId = /^[0-9a-f]{40}$/;
const digest = /^[0-9a-f]{64}$/;
const releaseTag = /^v\d{1,5}\.\d{1,5}\.\d{1,5}$/;
const cisaPin = 'a20d27820e5f8058b222a97ee07fdcddfb87a8ad87a6bf450f74389816457802';
const decode = bytes => new TextDecoder('utf-8', { fatal: true }).decode(bytes);
const parse = bytes => JSON.parse(decode(bytes));
const mib = 1024 * 1024;

// Every target is a constant or a validated release name or commit in the
// official repository. Never follow URLs supplied in HTML, JSON or redirects.
export async function download(url, max, get = fetch, token = process.env.HASHISH_STANDARDS_GITHUB_TOKEN) {
  const headers = { 'User-Agent': 'Hashish-standards/1.0' };
  // Hosted runners share the unauthenticated REST quota. Restrict the
  // ephemeral job token to our official API endpoints. Do not forward it
  // to raw file hosts, publication sites, or a redirect target.
  const target = new URL(url);
  const officialAPI = url === cisaIndex || (target.origin === 'https://api.github.com' &&
    target.href === url && url.startsWith(api + '/') && !target.search && !target.hash);
  if (token && officialAPI) headers.Authorization = 'Bearer ' + token;
  const response = await get(url, {
    signal: AbortSignal.timeout(30_000), redirect: 'error', credentials: 'omit',
    headers,
  });
  requireFact(response.status === 200 && response.body && !response.redirected, 'HTTP ' + response.status + ' fetching ' + url);
  const chunks = [];
  let size = 0;
  for await (const chunk of response.body) {
    size += chunk.length;
    requireFact(size <= max, 'Source exceeds size limit');
    chunks.push(chunk);
  }
  requireFact(size > 0, 'Empty source');
  return Buffer.concat(chunks);
}

function versionAtLeast(candidate, previous) {
  const a = candidate.replace(/^v/, '').split('.').map(Number);
  const b = previous.replace(/^v/, '').split('.').map(Number);
  return a[0] > b[0] || (a[0] === b[0] && (a[1] > b[1] || (a[1] === b[1] && a[2] >= b[2])));
}

export async function oscal(read, prior) {
  const release = parse(await read(api + '/releases/latest', mib));
  const tag = release.tag_name;
  requireFact(release.draft === false && release.prerelease === false && releaseTag.test(tag) &&
    (!prior || versionAtLeast(tag, prior.release)), 'Invalid or older NIST release');
  const ref = parse(await read(api + '/git/ref/tags/' + tag, mib));
  requireFact(ref.ref === 'refs/tags/' + tag && gitId.test(ref.object.sha), 'Invalid NIST tag reference');
  let target = ref.object;
  if (target.type === 'tag') {
    const annotated = parse(await read(api + '/git/tags/' + target.sha, mib));
    requireFact(annotated.tag === tag && annotated.sha === target.sha, 'Wrong annotated tag');
    target = annotated.object;
  }
  requireFact(target.type === 'commit' && gitId.test(target.sha), 'Missing NIST commit');
  const commit = target.sha;
  const url = oscalUrl(commit);
  const bytes = await read(url, 24 * mib);
  const sha256 = sha(bytes);
  requireFact(!prior || tag !== prior.release || (prior.commit === commit && prior.sha256 === sha256),
    'Pinned OSCAL release changed in place');
  const input = parse(bytes);
  const data = buildCatalog(input);
  const { metadata, groups } = input.catalog;
  const revision = metadata.version;
  requireFact(!prior || versionAtLeast(revision, prior.revision), 'NIST publication rollback');
  // Compare the control content independently of OSCAL publication timestamps,
  // back-matter UUIDs, links, formatting and the packaging release.
  const controlsSha256 = sha(JSON.stringify(groups, (key, value) => {
    if (key === 'uuid' || key === 'links') return undefined;
    return typeof value === 'string' ? normalized(value) : value;
  }));
  const pin = { release: tag, commit, url, sha256, revision,
    oscalVersion: metadata['oscal-version'], controlsSha256 };
  const unchanged = prior?.revision === revision && prior.controlsSha256 === controlsSha256;
  return { ...data, pin: unchanged ? prior : pin };
}

// Compare only the cited publication body. Navigation, site build IDs,
// timestamps, CSS, scripts and request tokens must not open a review PR.
function visible(html) {
  return normalized(html.replace(/<!--[\s\S]*?-->/g, ' ')
    .replace(/<(script|style)\b[^>]*>[\s\S]*?<\/\1>/gi, ' ')
    .replace(/<[^>]+>/g, ' ').replace(/&nbsp;|&#160;/g, ' '));
}

export function projection(kind, url, bytes) {
  if (kind === 'pdf') {
    requireFact(bytes.subarray(0, 5).toString() === '%PDF-' && sha(bytes) === cisaPin,
      'Pinned CISA publication changed');
    return bytes;
  }
  const body = decode(bytes);
  if (kind === 'cset') {
    const list = JSON.parse(body);
    requireFact(Array.isArray(list) && list.length < 1000, 'Incomplete CISA index');
    const files = list.filter(file => /cpg.*\.pdf$/i.test(file.name)).map(file => {
      requireFact(file.type === 'file' && /^[a-zA-Z0-9_. -]{1,160}$/.test(file.name) && gitId.test(file.sha),
        'Invalid CISA document');
      return file.name + ' ' + file.sha;
    }).sort();
    requireFact(files.length > 0, 'No CPG documents found');
    return files.join('\n');
  }
  if (kind === 'rfc') {
    const number = /rfc(\d+)\.txt$/.exec(url)[1];
    const text = normalized(body);
    requireFact(text.length >= 10000 && text.slice(0, 500).includes('Request for Comments: ' + number + ' '),
      'Unexpected RFC document');
    return text;
  }
  if (kind === 'planning') {
    const note = body.match(/<span\s+id=['"]pub-planning-note['"]>([\s\S]*?)<\/span>/i);
    const text = visible(note?.[1] ?? '');
    requireFact(text.length > 100 && text.includes('SP 800-53'), 'NIST planning note unavailable');
    return text;
  }
  const anchor = new URL(url).hash.slice(1);
  const marker = `<h3 id="${anchor}">`;
  const sections = body.split(marker);
  requireFact(sections.length === 2, 'Missing or duplicate ZIG activity');
  const number = anchor.slice(8).replaceAll('-', '.');
  const section = sections[1].split(/<h3\b|<footer\b/i, 1)[0];
  const tables = [...section.matchAll(/<table\b[^>]*>[\s\S]*?<\/table>/gi)].map(m => visible(m[0]));
  const expected = kind === 'outcomes' ? 'Activity ' + number : 'Implementation Tasks for Activity ' + number;
  const hits = tables.filter(text => text.startsWith(expected + ' '));
  requireFact(hits.length === 1 && hits[0].length > 200 &&
    (kind === 'tasks' || (kind === 'outcomes' && hits[0].includes('Expected Outcomes'))),
    'Cited ZIG table unavailable');
  return hits[0];
}

function references() {
  const items = [
    { id: 'nist', kind: 'planning', url: nistUrl },
    { id: 'cisa', kind: 'pdf', url: cisaUrl },
    { id: 'cisa.cset', kind: 'cset', url: cisaIndex },
  ];
  for (const [id, , family, , url] of crosswalk) {
    if (family === 'CPG') continue;
    if (family === 'RFC') {
      items.push({ id, kind: 'rfc', url: url.split('.html')[0] + '.txt' });
    } else {
      items.push({ id, kind: family === 'ZT' ? 'outcomes' : 'tasks', url });
    }
  }
  return items.sort(byId);
}

export async function snapshot(read, previous) {
  const { catalog, pin, base, enhancements, withdrawn } = await oscal(read, previous?.oscal);
  const sources = [], cache = new Map();
  for (const item of references()) {
    const url = item.url.split('#')[0];
    if (!cache.has(url)) cache.set(url, await read(url, 4 * mib));
    const content = projection(item.kind, item.url, cache.get(url));
    sources.push({ ...item, sha256: sha(content) });
  }
  const manifest = {
    format: 1, catalog: { sha256: sha(render(catalog)), total: catalog.controls.length,
      nistBase: base, nistEnhancements: enhancements, nistWithdrawn: withdrawn },
    oscal: pin, sources,
  };
  return { catalog, manifest };
}

function keys(record, expected) {
  return Object.keys(record).sort().join(' ') === expected;
}

// Both the offline check and network refresh validate the exact bytes going
// into V. Closed shapes ensure extra fields cannot be treated as policy.
export function validate({ catalog, manifest }) {
  const { controls } = catalog;
  const { catalog: count, oscal: pin, sources } = manifest;
  requireFact(keys(catalog, 'controls') && Array.isArray(controls) &&
    keys(manifest, 'catalog format oscal sources') && manifest.format === 1 &&
    keys(count, 'nistBase nistEnhancements nistWithdrawn sha256 total') &&
    count.sha256 === sha(render(catalog)) && count.total === controls.length,
    'Invalid standards catalog or digest');
  requireFact(keys(pin, 'commit controlsSha256 oscalVersion release revision sha256 url') &&
    releaseTag.test(pin.release) && gitId.test(pin.commit) && pin.url === oscalUrl(pin.commit) &&
    digest.test(pin.sha256) && digest.test(pin.controlsSha256) &&
    /^5\.\d+\.\d+$/.test(pin.revision) && /^1\.\d+\.\d+$/.test(pin.oscalVersion), 'Invalid OSCAL pin');
  const ids = new Set(), groups = new Set();
  const refs = packs();
  let last = '', base = 0, enhancements = 0;
  for (const row of controls) {
    const { id, publisher, family, title, url, revision } = row;
    requireFact(keys(row, 'family id publisher revision title url') && typeof id === 'string' &&
      id > last && titleOf(title) === title, 'Unsorted or invalid standards control');
    ids.add(id);
    last = id;
    if (id.startsWith('nist.')) {
      const m = /^nist\.([a-z]{2})-[1-9]\d{0,4}(?:\.([1-9]\d{0,4}))?$/.exec(id);
      requireFact(m && families.includes(m[1]) && publisher === 'NIST' && family === m[1].toUpperCase() &&
        url === nistUrl && revision === pin.revision, 'Invalid NIST control');
      if (m[2]) {
        requireFact(ids.has(id.slice(0, id.lastIndexOf('.'))), 'Orphaned enhancement');
        enhancements++;
      } else {
        groups.add(family);
        base++;
      }
    } else {
      const match = crosswalk.find(entry => entry[0] === id);
      requireFact(match && publisher === match[1] && family === match[2] && title === match[3] &&
        url === match[4] && revision === (match[5] ?? 'pack-' + refs.get(id).version),
        'Unreviewed crosswalk');
    }
    if (refs.has(id)) {
      const ref = refs.get(id);
      requireFact(ref.publisher === publisher && ref.url === url, 'Changed pack citation');
      refs.delete(id);
    }
  }
  requireFact(!refs.size && groups.size === families.length && base >= 280 && enhancements >= 600 &&
    base + enhancements <= 5000 && count.nistBase === base && count.nistEnhancements === enhancements &&
    Number.isSafeInteger(count.nistWithdrawn) && count.nistWithdrawn >= 0 &&
    count.total === base + enhancements + crosswalk.length, 'Unexpected standards coverage');
  const expected = references();
  requireFact(sources.length === expected.length && sources.every((s, i) =>
    keys(s, 'id kind sha256 url') && s.id === expected[i].id && s.kind === expected[i].kind &&
    s.url === expected[i].url && digest.test(s.sha256) && (s.kind !== 'pdf' || s.sha256 === cisaPin)),
    'Invalid citation provenance');
}

export function load(directory = output) {
  const read = name => {
    const content = readFileSync(resolve(directory, name + '.json'), 'utf8');
    const data = JSON.parse(content);
    requireFact(content === render(data), 'Noncanonical standards JSON');
    return data;
  };
  const result = { catalog: read('catalog'), manifest: read('manifest') };
  validate(result);
  return result;
}

export async function refresh(read = download, directory = output) {
  const before = load(directory);
  const after = await snapshot(read, before.manifest);
  return replaceVerified(directory, before, after);
}

export function replaceVerified(directory, before, after) {
  validate(after);
  const changes = ['catalog', 'manifest'].filter(key => render(before[key]) !== render(after[key]));
  // Fetch and check all sources before touching either tracked file. Replace
  // each file with a same-directory rename and publish the manifest last.
  for (const key of changes) {
    const path = resolve(directory, key + '.json');
    const temp = path + '.' + process.pid + '.tmp';
    writeFileSync(temp, render(after[key]), { flag: 'wx' });
    try { renameSync(temp, path); } finally { rmSync(temp, { force: true }); }
  }
  return changes;
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  try {
    requireFact(process.argv.length === 3 && ['check', 'refresh'].includes(process.argv[2]),
      'Use node scripts/standards.mjs check or refresh');
    if (process.argv[2] === 'refresh') {
      const changed = await refresh();
      console.log(changed.length ? 'Changed ' + changed.join(', ') : 'No standards changes');
    }
    const { manifest } = load();
    console.log('Verified', manifest.catalog.total, 'controls in', manifest.sources.length, 'source projections');
  } catch (err) {
    console.error('Standards check failed:', err.message.replace(/[\r\n]/g, ' ').slice(0, 220));
    process.exitCode = 1;
  }
}
