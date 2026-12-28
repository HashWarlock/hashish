// Node 24. The pinned registry composer, language and render functions run on
// synthetic local callbacks. No external facet or network is loaded.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';

const [repo,mode] = process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length !== 4)
  throw Error('Usage: node scripts/vroom-surfaces-conformance.mjs <pi-repository> --check|--write');
const {revision,projects} = JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[0-9a-f]{40}$/);
const git = (...args) => execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'},
});
const root=revision+':packages/chord';
assert.equal(git('cat-file','-t',revision).trim(),'commit');
assert.equal(git('rev-parse','--verify',root).trim(),projects['packages/chord'].tree);
const excerpt=(path,prefix)=>{
  const text=git('cat-file','blob',root+'/src/'+path+'.ts');
  const at=text.indexOf(prefix);
  assert.ok(at>=0,'Missing '+prefix);
  return text.slice(at);
};
const js=stripTypeScriptTypes([
  excerpt('contracts/names','const NAME ='),
  excerpt('surfaces/translations','export function composeTranslations('),
  excerpt('surfaces/language','export function createLanguage('),
  excerpt('surfaces/messages','export function defineMessages<'),
  excerpt('surfaces/format','const TIME:'),
  excerpt('surfaces/themes','export const FALLBACK_THEMES'),
  excerpt('surfaces/page-state','const PAGE_STATES'),
  excerpt('surfaces/reloads','const RELOADS'),
].join('\n'),{mode:'strip'});
assert.doesNotMatch(js,/\bimport\s*[(.'"]|^\s*import\s/m);
const pi=await import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));

const locales=['en-US','en-GB','en-IN','de-DE','de-AT','de-CH','fr-FR','es-ES','pt-BR','ja-JP','ko-KR','zh-Hans','zh-TW'];
const timeStyle={timeStyle:'short',timeZone:'UTC'},dateStyle={dateStyle:'short',timeZone:'UTC'};
const numbers=['0','-0','-0.00001','0.0005','1.2345','-4.6789','999.9995','1000','1234.50','1234567.89',
  '-9007199254740991','100000000000','0.00000000000000001'];
const stamps=[-30610224000000,-1,0,253402300799999,...Array.from({length:24},(_,h)=>Date.UTC(2024,1,29,h,5))];
const format=locales.map(locale=>{
  const lang=pi.createLanguage(locale,undefined,assert.fail,locale);
  return pi.inLanguage(lang,()=>({
    locale,numbers:numbers.map(n=>pi.formatNumber(Number(n))),
    dates:stamps.map(n=>pi.formatTime(n,dateStyle)),times:stamps.map(n=>pi.formatTime(n,timeStyle)),
  }));
});
const broken=()=>{throw Error('Private diagnostic');};
const t=pi.defineMessages('billing',{
  en:{checks:n=>pi.formatNumber(n)+' checks',notice:name=>'Ready, '+name,broken,extra:'Original'},
  de:{checks:n=>pi.formatNumber(n)+' Tests',notice:name=>name+' ist bereit',broken},
});
const base={plugin:'app',version:1,value:t.translations};
const addon={plugin:'brand',version:1,value:[
  {namespace:'billing',locale:'de',override:true,messages:{checks:n=>'Tests '+pi.formatNumber(n),notice:broken}},
]};
const messages=[];
for(const [locale,preferred] of [['en','en-US'],['en','en-IN'],['de','de-DE'],['de','de-CH'],['de-AT','de-AT'],['fr','fr-FR']]){
  for(const override of [false,true]){
    const index=pi.composeTranslations(override?[base,addon]:[base],{report:assert.fail});
    let reports;
    const lang=pi.createLanguage(locale,index,({error,...info})=>reports.push(info),pi.formatLocale(locale,[preferred]));
    for(const data of [t.message('checks',1234567.89),t.message('notice','Ana'),t.message('broken'),t.message('extra'),t.message('absent')]){
      reports=[];
      const text=pi.renderMessage(data,lang);
      messages.push({locale,preferred,override,data,text,reports});
      assert.equal(pi.currentLanguage(),undefined);
    }
  }
}
const theme=(id,accent,web={},tui={})=>({id,name:id,mode:'dark',colors:{...pi.FALLBACK_THEMES.dark.colors,accent},web,tui});
const registry=[theme('ocean','#00aaaa'),theme('gold','#d6a726',{accent:'#ffaa11'},{accent:'220'})];
const themes=[];
for(const [count,pick,mode] of [[0,null,'dark'],[2,null,'dark'],[2,'gold','dark'],[2,'gold','light'],[1,'gold','dark'],[0,'gold','dark']]){
  const active=pi.activeTheme(registry.slice(0,count),{dark:pick,light:null},mode);
  const variables=pi.themeVariables(active);
  themes.push({id:active.id,variables,sgr:pi.terminalColor(active,'accent','truecolor','fg')});
}
const host={},observed=pi.reloadState(host),reloads=[observed.read()];
const off=observed.subscribe(()=>reloads.push(observed.read()));
await pi.applying(host,async()=>{});
await assert.rejects(pi.applying(host,async()=>broken()));
off();
await pi.applying(host,async()=>{});
assert.equal(reloads.length,5);
const state=pi.pageState(host,'count',1),watched=[state.read()];
const unmount=state.subscribe(()=>watched.push(state.read()));
for(const n of [1,2,2,3])state.set(n);
unmount();
state.set(4);
assert.deepEqual(watched,[1,2,3]);
assert.ok(messages.some(m=>m.reports.some(r=>r.plugin==='brand') && m.text==='Ana ist bereit'));
const path=new URL('../hashish/internal/roomterminal/testdata/pi-surfaces.json',import.meta.url);
const data={revision,numbers,stamps,format,messages,themes,reloads,watched};
const content='{\n'+Object.entries(data).map(([key,value])=>'  '+JSON.stringify(key)+': '+
  (Array.isArray(value) && typeof value[0]==='object'?'[\n    '+value.map(v=>JSON.stringify(v)).join(',\n    ')+'\n  ]':JSON.stringify(value))).join(',\n')+'\n}\n';
if(mode==='--write')writeFileSync(path,content);
else assert.equal(readFileSync(path,'utf8'),content,'Surface fixture differs from pinned Pi');
console.log('Chord surfaces',messages.length,'messages,',format.length*(numbers.length+2*stamps.length),
  'formatted values,',themes.length,'themes,',reloads.length,'reload states,',watched.length,'draws',mode);
