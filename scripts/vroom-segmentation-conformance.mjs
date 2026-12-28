// Execute Pi's word splitter and ranker from the exact pinned Git tree.
// Only synthetic deferred documents are compared. No package installation.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync, writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo, mode] = process.argv.slice(2);
assert.ok(repo && process.argv.length === 4 && ['--write', '--check'].includes(mode));
const revision = '24110871cb139a4a4cfb77fcec32cc6ceb147708';
const tree = revision + ':packages/codemode';
const git = (...args) => execFileSync('git', ['--no-replace-objects', '-C', repo, ...args], {
  encoding: 'utf8', env: {...process.env, GIT_NO_LAZY_FETCH: '1'},
});
assert.equal(git('rev-parse', '--verify', tree).trim(), 'e59529fa2d723e03aa1b5436a759901cc6c309f5');
const source = git('cat-file', 'blob', tree + '/src/ranking.ts');
const body = stripTypeScriptTypes(source, {mode: 'strip'})
  .replace(/^import \{[^}]+\} from "[^"]+";/gm, '')
  .replace(/^export /gm, '');
assert.doesNotMatch(body, /\bimport\s*[(.'"]|^\s*(?:import|export)\b/m);
const {tokenize, normalizeName, rankDocuments} = new Function('"use strict";\n' + body +
  '\nreturn {tokenize, normalizeName, rankDocuments};')();

const strings = new Set([
  '', '   ', '😀🤝', '💡idea', '🌐 ΑΘΉΝΑ 🫱🏽‍🫲🏻', 'findHTTPServerAPI2Boxes', 'ABCdEFg',
  'a_A-B 4Buy', 'the issues for searches and queries', '123٤٥٦Ⅵ', '٨٠٠.٢٥', 'x\u0000y',
  '  \uFEFFSSH_ключи\u00A0', '문서 검색', 'ภาษาไทย', 'ПРОЕКТЫ НовыйПроект',
  'İ I ı i', 'KK ẞ ß', 'नमस्ते दुनिया', 'caféS', 'a\u0301B', 'ÆtherWorks',
  '𐐀𐐁 𐐨𐐩', '𐐀_😀_x', 'OSΣΟΣ', '\u0301 \u0301a x\u0301',
  'เอกสาร', '서울특별시', 'المستندات والمراجعة', '案件の検索', '变更审核',
  'ሰላም ዓለም', 'שלום עולם', 'ภาษาไทยภาษาไทย', '中文APIClient',
]);
for (const phrase of ['Café', 'Niño', 'Ångström', 'Ḋộ', 'b\u0307\u0323', '한글', 'Αθήνα',
  'İstanbul', 'Ứng dụng', 'Țară', 'मेरा शहर', 'Å\u0301', 'ŁÓDŹ', '가각', 'Étiquettes']) {
  for (const form of ['NFC', 'NFD']) {
    const input = phrase.normalize(form);
    strings.add(input);
    strings.add(input.toLowerCase());
    strings.add(input.toUpperCase());
  }
}

const catalogs = [];
function compare(entries, queries) {
  const documents = entries.map(([name, text]) => ({name, text}));
  for (const {name, text} of documents) {
    strings.add(name);
    strings.add(text);
  }
  const cases = queries.map((query, i) => {
    strings.add(query);
    const limit = i % 4 === 0 ? 1 : documents.length;
    return {query, limit, expected: rankDocuments(query, documents, limit)};
  });
  catalogs.push({documents, cases});
}
compare([['capital', '北京'], ['rail', '北京上海'], ['port', '上海'],
  ['review', '搜索文档'], ['lookup', '搜索北京']], [
  '北京', '北', '上海', '海', '搜索', '北京上海', '搜索文档', '北京 搜索', '北京北京', '上', '文档',
]);
compare([['city', '東京'], ['japan', '東京日本'], ['language', '日本語'],
  ['other', 'カタログ'], ['station', '東京 京都']], [
  '東京', '東', 'カタログ', 'カタ', '日本語', '日本', '東京日本', '京都', '京都東京',
]);
compare([['language', 'ภาษาไทย'], ['thai', 'ไทย'], ['catalog', 'ภาษา'],
  ['read', 'ภาษาไทย language'], ['other', 'ภาษาไทยภาษาไทย']], [
  'ภาษาไทย', 'ภาษา', 'ไทย', 'ไท', 'language ไทย', 'ภาษาไทยภาษาไทย', 'ภาษา language', 'ภา',
]);
compare([['first', 'Café reçu'], ['second', 'Cafe\u0301 rec\u0327u'],
  ['third', 'CAFÉ café'], ['fourth', 'Ångström'], ['fifth', 'ANGSTROM']], [
  'CAFÉ', 'cafe\u0301', 'Café', 'Cafe', 'reçu', 'Café rec\u0327u', 'A\u030Angstro\u0308m', 'Ångström', 'angstrom',
]);
compare([['contact', 'ΟΣ'], ['record', 'οσ'], ['atlas', 'ΟΣΑ'], ['info', 'İSTANBUL'],
  ['place', 'Istanbul'], ['mark', 'i\u0307stanbul'], ['measure', 'Kelvin']], [
  'ΟΣ', 'ος', 'οσ', 'Οσα', 'Istanbul', 'İSTANBUL', 'i\u0307stanbul', 'ıstanbul', 'Kelvin',
]);
compare([['docs', '문서 검색'], ['index', '문서'], ['report', '문서 보고서'],
  ['archive', '문서검색'], ['tasks', 'TASKS 검색']], [
  '검색', '보고서', '문서', '문서', '문서검색', '보고서 검색', '문서 검색', 'tasks 검색',
]);
compare([['mcp__team__readIssues', 'Buscar incidencias'], ['issue', 'Lire les tickets'],
  ['http_client', 'Ouverture de tickets'], ['tickets', 'Buscar 𐐀'], ['mcp__team__art', '01.2']], [
  'readIssues', 'team__readIssues', 'HTTPClient', 'buscar', 'INCIDENCIAS', 'lire tickets',
  '𐐨', '𐐀', 'team', '01.2', 'art', 'missing',
]);
compare([['a_view', 'الملف'], ['b_view', 'السَّلَامُ'], ['c_view', 'ПРИВЕТ МИР'],
  ['d_view', 'नमस्ते दुनिया'], ['e_view', 'שלום עולם']], [
  'الملف', 'السَّلَامُ', 'мир', 'Привет', 'привет мир', 'नमस्ते', 'दुनिया', 'שלום', 'עולם',
]);

const inputs = [...strings].map(text => ({text, tokens: tokenize(text), normalized: normalizeName(text)}));
const file = new URL('../hashish/internal/toolsearch/testdata/pi-segmentation.json', import.meta.url);
const data = {revision, inputs, catalogs};
const output = JSON.stringify(data, null, 2) + '\n';
if (mode === '--write') writeFileSync(file, output);
else assert.deepEqual(JSON.parse(readFileSync(file, 'utf8')), data);
const queries = catalogs.flatMap(c => c.cases);
console.log(inputs.length, 'token and name cases,', queries.length, 'rankings,',
  queries.filter(c => !c.expected.length).length, 'misses,', catalogs.length, 'catalogs');
