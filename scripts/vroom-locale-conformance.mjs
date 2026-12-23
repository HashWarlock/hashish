// Run Chord's pure language decisions at the Pi pin. Intl follows the local
// Node distribution. Review differences before regenerating with another ICU.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo,mode]=process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length !== 4)
  throw Error('Usage: node scripts/vroom-locale-conformance.mjs <pi-repository> --check|--write');
const {revision}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[a-f0-9]{40}$/);
function source(file,start) {
  const contents=execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',
    revision+':packages/chord/src/surfaces/'+file],{encoding:'utf8'});
  const offset=contents.indexOf(start);
  assert.ok(offset>=0,'Missing source '+file);
  return contents.slice(offset);
}
const js=stripTypeScriptTypes([
  source('translations.ts','export function canonicalLocale('),
  source('language.ts','export function resolveLocale('),
  'export {chainOf,scriptOf,directionOf};',
].join('\n'),{mode:'strip'});
assert.doesNotMatch(js,/^import\s/m);
const pi=await import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));

// Group the script results to keep all 26 x 26 two-letter probes compact.
const groups=new Map();
const alphabet='abcdefghijklmnopqrstuvwxyz';
for (const a of alphabet) for (const b of alphabet) {
  const input=a+b, script=pi.scriptOf(pi.canonicalLocale(input))??'';
  if (!groups.has(script)) groups.set(script,[]);
  groups.get(script).push(input);
}
const scripts=Array.from(groups,([script,languages])=>({script,languages}));
const tags=new Set([
  '', ' ', '-','en_US','en-us ',' en-US','not a tag','en--US','--','en-','en-1','en-01',
  'EN-abc','zh-yue','1e','i-klingon','a','x-private','abcd','ABCDEFGHI','sr-Cyrl-Latn',
  'es-ES-ES','de-CH-1996-1996','en-u','en-x','en-u-00','e1','hi-नमस्ते','xx-µ','de-u-ca-x',
  'de','ar','he-IL','PT-br','zh-hAnt-tw','de-ch-1996','de-CH-1996-1901','ca-ES-valencia',
  'zh','zh-TW','zh-Hant','zh-Hans','en-IN','sr-Latn-RS','sr-Cyrl','ja','ko','fr','es',
  'EN-u-hc-h23-ca-gregory','de-DE-u-nu-latn','fr-CA-u-hc-h12-x-Test','en-u-kn-true',
  'zh-Hant-TW-u-ca-chinese-nu-hanidec','en-US-posix','en-posix-u-ca-gregory',
  'en-posix-u-va-foo','en-posix-x-AbC','es-419','en-GB-heploc','en-qaai','en-X-A',
  'sh-Cyrl','sh-HR','zh-Hans-TW','zh-Hant-CN','und','und-IL','und-IN','und-TW','und-PK',
  'zxx','abcde','abcdefgh','yue-CN','yue-HK','ff-Adlm','he-Latn','fr-Yezi',
  ...'in ind iw heb ji yid jw jav mo ron rum sh hbs cnr srp prs drw tnf swc tl cmn zho chi deu ger eng fra fre spa kor jpn por ita rus ara hin ckb sdh bal syr nqo rhg'.split(' '),
  ...'UK 826 BU AN CS YU CT DY FQ NQ FX HV JT MI PU WK NH NT PC QU RH SU DD 278 280 276 TP ZR YD PZ VD 840 156 158 344 446 392 410 250 724 076 356'.split(' ').map(r=>'en-'+r),
  ...'Adlm Arab Hebr Mand Nkoo Rohg Samr Syrc Thaa Yezi Latn Hans Hant Cyrl'.split(' ').map(s=>'und-'+s),
]);
for (const [lang,regions] of Object.entries({
  zh:'AU BN GB GF HK ID MO PA PF PH SR TH TW US VN CN MY SG', sr:'ME RO TR RS', ku:'AM AZ GE TM IQ IR LB',
  az:'RU IQ IR', ha:'CM SD', kk:'AF CN IR MN', ky:'CN TR', mn:'CN', ms:'CC', pa:'IN PK',
  pi:'IN LK MM TH', sd:'IN', tg:'PK', ug:'KZ MN', uz:'AF CN',
})) for (const region of regions.split(' ')) tags.add(lang+'-'+region);
const canonical=Array.from(tags,input=>{
  const tag=pi.canonicalLocale(input);
  return tag ? {input,tag,script:pi.scriptOf(tag)??'',direction:pi.directionOf(tag),chain:pi.chainOf(tag)} : {input};
});
const choices=[];
function compare(pick,preferred,offered,locale) {
  const match=pi.matchLocale(preferred,offered)??'';
  const resolved=pi.resolveLocale(pick||null,preferred,offered);
  const text=locale??resolved;
  const formats=pi.formatLocale(text,preferred);
  choices.push({pick,preferred,offered,locale:text,matched:match,resolved,formats});
}
for (const [preferred,offered] of [
  [['fr','de'],['de','en']],[['de-AT'],['de','en']],[['de-AT'],['de-DE','en']],
  [['pt-br'],['pt','pt-BR']],[['ja'],['de','en']],[['ja'],['de','fr']],
  [['zh-TW'],['en','zh-Hans']],[['sr-Latn-RS'],['sr-Cyrl']],[['not a tag','de'],['de']],
  [['de-CH-1996'],['de','de-CH']],[['de-CH-1996'],['de-DE','de-CH-1996','de-CH']],
  [['zh-TW'],['zh-Hant','zh']],[['fr-BE','de'],['de','fr-CA','fr-FR']],
  [['en-IN','hi'],['en']],[['de-AT','en-GB'],['en']],[['de-CH'],['de']],
  [['zh-HK'],['zh-Hant']],[['zh-TW'],['zh-Hans']],[['fr-FR','not a tag'],['en']],
  [['en-GB-u-hc-h23'],['en','en-GB']],[['bad tag','ja'],[]],[[],[]],
]) compare('',preferred,offered);
for (const pick of ['fr','it','']) compare(pick,['de'],['de','en','fr']);
for (const wanted of ['zh','zh-HK','zh-TW','zh-CN','zh-SG','zh-MO','zh-Hant-CN','zh-Hans-TW']) {
  for (const offered of [['en','zh-Hans','zh-Hant'],['en','zh-Hant','zh-Hans']]) {
    compare('',[wanted],offered);
  }
}
for (const [preferred,offered] of [
  [['sr-ME'],['sr-Cyrl','sr-Latn']],[['az-IR'],['az-Latn','az-Arab']],
  [['pa-PK'],['pa-Guru','pa-Arab']],[['pt-br'],['pt-PT','pt-BR']],
  [['en-IN','hi'],['de','en']], [['iw-IL'],['he','de']],
  [['zh-TW','ko'],['en','de','ja','zh-Hans','zh-Hant','ko','es','fr']],
]) {
  for (const pick of ['','invalid tag','de','zh-HK','en','pt','sr','pt-BR','fr-CA']) compare(pick,preferred,offered);
  for (const text of offered) compare('',preferred,offered,text);
}
const path=new URL('../hashish/internal/chord/testdata/pi-locale.json',import.meta.url);
const rows=values=>values.map(row=>JSON.stringify(row)).join(',\n    ');
const content=[
  '{',
  '  "revision": '+JSON.stringify(revision)+',',
  '  "scripts": [\n    '+rows(scripts)+'\n  ],',
  '  "canonical": [\n    '+rows(canonical)+'\n  ],',
  '  "choices": [\n    '+rows(choices)+'\n  ]',
  '}','',
].join('\n');
if (mode==='--write') writeFileSync(path,content);
else assert.equal(readFileSync(path,'utf8'),content,'Chord locale fixture changed');
console.log('Chord locales:',canonical.length,'tags,',canonical.filter(x=>!x.tag).length,'invalid,',
  alphabet.length**2,'scripts,',choices.length,'match/resolve/format scenarios, ICU',process.versions.icu,mode);
