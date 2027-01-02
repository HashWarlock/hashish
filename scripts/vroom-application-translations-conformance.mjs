// Only selected catalog strings and the results of finite message calls
// ship in Vroom. The browser never imports or evaluates a plugin.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';
import {evaluate,source as roam} from './lib-pinned-roam.mjs';
import {translationReference} from './vroom-translations-reference.mjs';

const [repo,mode]=process.argv.slice(2);
assert.ok(repo && process.argv.length===4 && ['--write','--check'].includes(mode));
const {revision,projects}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.equal(revision,'24110871cb139a4a4cfb77fcec32cc6ceb147708');
const git=(...args)=>execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'},
});
const pi=await translationReference(git,revision,projects);
const source=file=>git('cat-file','blob',revision+':apps/roam/plugins/'+file);
const base=new URL('../hashish/internal/roomlocale/',import.meta.url);
function emit(path,actual) {
  const url=new URL(path,base);
  const text=JSON.stringify(actual,null,2)+'\n';
  if (mode==='--write') writeFileSync(url,text);
  else assert.equal(readFileSync(url,'utf8'),text);
}
const languages=source('translations/languages.ts');
const locales=['en',...Array.from(languages.matchAll(/from "\.\/catalogs\/([-\w]+)\.ts"/g),m=>m[1])].sort();
assert.deepEqual(locales,['de','en','es','fr','ja','ko','zh-Hans','zh-Hant']);
const picker=source('chrome/language.tsx');
const offered=picker.slice(picker.indexOf('export function offeredLanguages')).replace('export ','');
// The eight pinned locales are known to satisfy the preference schema.
assert.ok(locales.every(tag=>/^[A-Za-z]{2,8}(-[A-Za-z0-9]{1,8})*$/.test(tag) && tag.length<=35));
const options=Function('checkValue','Language',stripTypeScriptTypes(offered)+'\nreturn offeredLanguages;')(
  ()=>undefined,{schema:{}})(locales);

const keys={
  chrome:'me yourPreferences signOut signOutHere signOutHereAsk signOutHereWhat preferences theme system light dark language browserLanguage signIns thisBrowser close back plugins details profile appearance languageAndRegion',
  home:'coding cancel',
  transcript:'detail detailHint message send stepsTitle',
  search:'searchMessages messagePlaceholder searching messageSearchEmpty searchUnavailable searchRetry',
  sessions:'archiveHeading choiceModel',
  files:'title',
  git:'badRevision',
};
const switches=['search','context','markdown-documents'];
const catalog=(locale,plugin)=>source('translations/catalogs/'+locale+'/'+plugin+'.ts');
function texts(locale,plugin) {
  const file=locale==='en'?source(plugin+'/messages.ts'):catalog(locale,plugin);
  const fields=keys[plugin].split(' ');
  const labels={};
  for (const key of fields) {
    const literal=file.match(new RegExp('^\\s*'+key+':\\s*("(?:[^"\\\\]|\\\\.)*"),','m'));
    assert.ok(literal,locale+' '+plugin+'.'+key);
    labels[key]=JSON.parse(literal[1]);
  }
  function message(key) {
    const code=file.match(new RegExp('^\\t\\t'+key+': ([\\s\\S]*?),\\n(?=\\t\\t\\S)','m'))?.[1];
    assert.ok(code,locale+' '+key);
    return Function(stripTypeScriptTypes('const fn=('+code+');')+'\nreturn fn;')();
  }
  if (plugin==='git') labels.failed=message('failed')('{words}');
  if (plugin==='chrome') labels.unavailable=message('unavailableLanguage')('{tag}');
  if (plugin==='transcript') {
    const detail=message('detailLevel');
    for (let i=1;i<=4;i++) labels['level'+i]=detail(i);
  }
  return labels;
}
function titles(locale) {
  if (locale==='en') return Object.fromEntries(switches.map(key=>[key,JSON.parse(source(key+'/plugin.json')).title]));
  const file=catalog(locale,'plugins');
  const declaration=file.slice(file.indexOf('export const pluginTexts')).replace('export ','');
  const {plugins}=Function(stripTypeScriptTypes(declaration)+'\nreturn pluginTexts;')();
  return Object.fromEntries(switches.map(key=>[key,plugins['pi.'+key].title]));
}
// Run the pinned layout catalog case, including its replacement
// namespace, against the original Chord functions.
const plugin=namespace=>({messages:rows=>pi.defineMessages(namespace,rows)});
const layoutPlugin=plugin('pi.layout');
const messages=evaluate(source('layout/messages.ts'),{layoutPlugin},'messages');
const {checkCatalog}=evaluate(roam('test/things/catalog.ts'),{assert,plugin},'{checkCatalog}');
let tested=0;
evaluate(source('layout/test/messages.test.ts'),{checkCatalog,messages,it(_name,fn){fn();tested++;}});
assert.equal(tested,1);
function tabLabels(locale) {
  const spacing=locale.startsWith('zh-')?evaluate(catalog(locale,'spacing'),{},'{afterHan}'): {};
  const raw=locale==='en'?messages.translations[0].messages:
    evaluate(catalog(locale,'layout'),{...spacing,formatNumber:value=>value},'catalog.messages');
  // Keep only literal labels and two text templates. The actual pane is
  // inserted as text. Preserve the pinned Chinese spacing for Latin names.
  const {close,openTabs,...labels}=raw;
  assert.equal(Object.keys(raw).length,26);
  labels.close=close('甲').replace('甲','{pane}');
  labels.closeLatin=close('Pane').replace('Pane','{pane}');
  labels.openTabs=openTabs(37).replace('37','{count}');
  assert.ok(labels.close.includes('{pane}') && labels.closeLatin.includes('{pane}'));
  assert.ok(labels.openTabs.includes('{count}'));
  return labels;
}
const extra=JSON.parse(readFileSync(new URL('vroom.json',base)));
const words={};
for (const {value:locale,label:name} of options) {
  const catalogs={'vroom':extra[locale],'pi.plugin-texts':titles(locale)};
  for (const plugin of Object.keys(keys)) catalogs['pi.'+plugin]=texts(locale,plugin);
  catalogs['pi.layout']=tabLabels(locale);
  words[locale]={name,catalogs};
}
const namespaces=Object.keys(words.en.catalogs);
const bound=namespaces.map(ns=>pi.defineMessages(ns,{en:words.en.catalogs[ns]}));
const patches=locales.filter(locale=>locale!=='en').flatMap(locale=>namespaces.map(namespace=>{
  const messages=words[locale].catalogs[namespace];
  assert.deepEqual(Object.keys(messages).sort(),Object.keys(words.en.catalogs[namespace]).sort());
  assert.ok(Object.values(messages).every(v=>typeof v==='string' && v.length));
  return {locale,namespace,messages};
}));
const compose=translations=>pi.composeTranslations([
  {plugin:'vroom',version:1,value:bound.flatMap(t=>t.translations)},
  {plugin:'pi.translations',version:1,value:translations},
],{report:message=>assert.fail(JSON.stringify(message))});
const index=compose(patches);
const labels=[];
for (const locale of locales) {
  const language=pi.createLanguage(locale,index,reason=>assert.fail(JSON.stringify(reason)),locale);
  for (const ns of namespaces) {
    const texts=words[locale].catalogs[ns];
    for (const [key,value] of Object.entries(texts)) {
      assert.equal(pi.renderMessage({namespace:ns,key,params:[]},language),value);
    }
    if (locale==='en') continue;
    // Withdraw one namespace, leaving every other catalog in place.
    const degraded=compose(patches.filter(p=>p.locale!==locale || p.namespace!==ns));
    const reports=[];
    const fallback=pi.createLanguage(locale,degraded,report=>reports.push(report),locale);
    const key=Object.keys(texts)[0];
    const text=pi.renderMessage({namespace:ns,key,params:[]},fallback);
    assert.equal(text,words.en.catalogs[ns][key]);
    assert.equal(reports[0]?.kind,'fallback');
    labels.push({locale,namespace:ns,key,text});
  }
}
const cases=[
  [null,[]],[null,['de-DE']],[null,['it-IT','fr-CA']],['de',['en-US']],['EN',['de-DE']],
  ['es-MX',['ja-JP']],['pt',['de-AT']],['nl',['nb-NO']],['zh-Hant',['zh-CN']],['zh-Hans',['zh-TW']],
  [null,['zh-TW']],[null,['zh-HK']],[null,['zh-CN']],[null,['ja-JP']],['ko',['ko-KR']],['en',['it','en-CA']],
  ['en-GB',['en-US']],['xx-aa',['es']],['not-a-1',['fr-FR']],['ja',['de-DE']],['fr',['fr-CH']],
].map(([pick,preferred])=>{
  const locale=pi.resolveLocale(pick,preferred,index.locales);
  const formats=pi.formatLocale(locale,preferred);
  let selected=pick??'';
  try { if (pick) selected=Intl.getCanonicalLocales(pick)[0]??pick; } catch {}
  return {pick,preferred,locale,formats,selected,unavailable:!!selected && !locales.includes(selected)};
});
const count=Object.values(words.en.catalogs).reduce((n,t)=>n+Object.keys(t).length,0);
// Native Vroom terms are maintained in vroom.json and checked above.
for (const word of Object.values(words)) delete word.catalogs.vroom;
emit('catalogs.json',{revision,words});
emit('testdata/pi-application-translations.json',{cases,labels});
console.log(locales.length,'languages,',namespaces.length,'namespaces,',count*locales.length,
  'labels,',labels.length,'withdrawals,',cases.length,'locale selections');
