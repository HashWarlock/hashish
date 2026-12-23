// Generate test oracles from the pinned Git objects, independent of the
// checkout's working files. Node 24 with Unicode 17, no npm install needed.
import assert from 'node:assert/strict';
import {compareDatabase} from './vroom-search-database.mjs';
import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { readFileSync, writeFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';

const [repo, mode] = process.argv.slice(2);
if (!repo || !['--check', '--write'].includes(mode) || process.argv.length !== 4) {
  throw Error('Usage: node scripts/vroom-search-conformance.mjs <pi-repository> --check|--write');
}
assert.equal(process.versions.unicode, '17.0', 'Use a Node.js 24 release with Unicode 17 (e.g. 24.22.3)');
const { revision } = JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json', import.meta.url)));
assert.match(revision, /^[a-f0-9]{40}$/);

function source(path) {
  const text = execFileSync('git', ['--no-replace-objects', '-C', repo, 'cat-file', 'blob',
    revision + ':' + path], { encoding: 'utf8' });
  return stripTypeScriptTypes(text, { mode: 'strip' });
}

function moduleURL(js) {
  return 'data:text/javascript;base64,' + Buffer.from(js).toString('base64');
}

function fixture(path, data) {
  const file = new URL('../hashish/internal/' + path, import.meta.url);
  const value = JSON.stringify({ revision, ...data }, null, 2) + '\n';
  if (mode === '--write') writeFileSync(file, value);
  else assert.equal(readFileSync(file, 'utf8'), value, 'Pi conformance fixture differs: ' + path);
}

const { messageMatch } = await import(moduleURL(source('apps/roam/plugins/search/message-query.ts')));
const { historyMatch } = await import(moduleURL(source('apps/roam/plugins/search/history-query.ts')));

// Keep a compact fingerprint of both token classifications for every
// scalar value. Surrogate slots remain zero. See roomsearch/query_test.v.
const classes = new Uint8Array(0x110000);
for (let i = 0; i < classes.length; i++) {
  if (i >= 0xd800 && i <= 0xdfff) continue;
  const c = String.fromCodePoint(i);
  classes[i] = (messageMatch(c) ? 1 : 0) | (historyMatch(c) ? 2 : 0);
}

const queries = new Set([
  '', ' ', '\t\n\r\v\f', '\0', '  ... --- ', 'tx.draft', 'next/diff.ts R6', 'compac* reload',
  '"exact phrase" other', 'a OR b NEAR( "c', 'AND OR NOT', 'a: "b c"*', 'co-op*', 'a**',
  '"a"b"c"', 'un"finished *', '"unmatched  quote*', '"""', 'a""b', '""*', '"  "term*',
  'col : (one + two) -three', "a' OR 1=1; --", 'one\0two', '"a\0b"', 'x\n"y\nz"',
  'x\u0085y\ufeffz', '\u200bhidden\u2060join', 'a\u2028b\u2029c', 'é e\u0301 日本語',
  '🧑‍💻 ✅ 1️⃣', '𠀀٠Ⅳ½_','हिन्दी...العَرَبِيَّة*', '\u0301 \u20dd \u093e', 'A\u{323b0}B',
]);
for (const left of ['or', '"a b"', '""', '"a', '*', 'a"b', '🍀', 'a\0b']) {
  for (const right of ['*', '**', '"', '"x"', ' c*', '."x"', '\u3000x', '\t\0_']) {
    queries.add(left + right);
  }
}
const cases = [...queries].map(query => ({
  query, message: messageMatch(query) ?? '', history: historyMatch(query) ?? '',
}));
fixture('roomsearch/testdata/pi-query.json', {
  unicode: process.versions.unicode,
  classes: createHash('sha256').update(classes).digest('hex'),
  cases,
});
console.log('Roam search:', cases.length, 'queries and all Unicode scalars', mode);

// Resolve Durable's sole Chord dependency to its actual pinned module.
const chord = moduleURL(source('packages/chord/src/output.ts'));
const truncate = source('packages/durable/src/truncate.ts');
const dependency = '"@earendil-works/chord/output"';
assert.ok(truncate.includes(dependency));
const { truncateHead, truncateHeadOf, formatSize, formatLimit } =
  await import(moduleURL(truncate.replace(dependency, JSON.stringify(chord))));
const heads = [
  ['', {}], ['aé🙂\nb', {}], ['\n', { maxBytes: 0 }], ['\n\n', { maxLines: 1 }],
  ['éé\nabc', { maxBytes: 4 }], ['éé\nabc', { maxBytes: 3 }], ['\n\nabc', { maxBytes: 1 }],
  ['hello\nworld\n', { maxBytes: 11, maxLines: 2 }], ['a\nb\nc', { maxLines: 2, maxBytes: 3 }],
  ['a\nb\nc', { maxLines: 2, maxBytes: 2 }], ['a\r\nb\r\n', { maxLines: 1 }],
  ['a\0b\n\ufeff', { maxBytes: 3 }], ['one\ntwo\nthree\nfour', { maxLines: 2 }, 'one\ntwo\n'],
  ['a\nabcdef\ng', { maxBytes: 3 }, 'a\nabc'], ['é🙂abc', { maxBytes: 1 }, 'é🙂'],
  ['one\ntwo', { maxLines: 0 }], ['one\ntwo', { maxLines: 0, maxBytes: 1 }],
  ['a\n', { maxLines: 1 }], ['x\n\n', { maxLines: 2, maxBytes: 2 }],
].map(([content, options, prefix = content]) => {
  const expected = truncateHead(content, options);
  const totals = { lines: expected.totalLines, bytes: expected.totalBytes };
  assert.deepEqual(truncateHeadOf(prefix, totals, options), expected);
  return { content, prefix, options, expected };
});
const sizes = [0, 1, 1023, 1024, 1280, 1536, 51200, 1048575, 1048576, 1310720, 3145728, 2147483647]
  .map(bytes => ({ bytes, size: formatSize(bytes), limit: formatLimit(bytes) }));
fixture('durable/testdata/pi-truncate.json', { heads, sizes });
console.log('Durable truncation:', heads.length, 'head and prefix pairs,', sizes.length, 'sizes', mode);

await compareDatabase(source, moduleURL, fixture);
