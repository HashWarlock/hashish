// Node 24. The pinned registry composer, language and render functions run on
// synthetic local string catalogs. No facet, plugin or network is loaded.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';

const [repo,mode] = process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length !== 4)
  throw Error('Usage: node scripts/vroom-translations-conformance.mjs <pi-repository> --check|--write');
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
].join('\n'),{mode:'strip'});
assert.doesNotMatch(js,/\bimport\s*[(.'"]|^\s*import\s/m);
const pi=await import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));

const source=(plugin,namespace,own)=>({
  plugin,namespace,catalogs:Object.entries(own).map(([locale,messages])=>({locale,messages})),
});
const patch=(plugin,namespace,locale,messages,override=false)=>({plugin,namespace,locale,messages,override});
const define=s=>pi.defineMessages(s.namespace,Object.fromEntries(s.catalogs.map(c=>[c.locale,c.messages])));
const cases=[];
const text=(namespace,key,params=[],expected='')=>({message:{namespace,key,params},expected});
const notes=source('@b/source','notes',{
  en:{newNote:'New note',empty:'No notes',title:'Notes',blank:'Default',constructor:'Create'},
  de:{newNote:'Neue Notiz',empty:'Keine Notizen',blank:'Leer'},
  pt:{newNote:'Nova nota',empty:'Sem notas'},
});
const other=source('@b/source','other',{fr:{hello:'Bonjour'},en:{hello:'Hello'}});
const queries=[
  ...['newNote','empty','title','blank','constructor','added','toString'].map(k=>text('notes',k)),
  text('other','hello'),text('ghost','hello'),text('notes','empty',null),
  text('notes','title',[0,'a',true],'notes'),text('other','hello',[],'notes'),
];
function compare(name,sources,patches,settings,lookups=queries) {
  const table=[],bound=new Map();
  const plugins=[...new Set([...sources,...patches].map(x=>x.plugin))].sort();
  for(const plugin of plugins) {
    const value=[];
    for(const source of sources.filter(s=>s.plugin===plugin)) {
      const t=define(source);
      value.push(...t.translations);
      if(!bound.has(t.namespace))bound.set(t.namespace,t);
    }
    for(const patch of patches.filter(p=>p.plugin===plugin)) {
      const {namespace,locale,messages,override}=patch;
      value.push({namespace,locale,messages,...(override?{override}:{})});
    }
    table.push({plugin,version:1,value});
  }
  const conflicts=[];
  const index=pi.composeTranslations(table,{report:x=>conflicts.push(x)});
  const owners=Array.from(index.own,([namespace,{plugin}])=>({namespace,plugin}));
  const providers=Array.from(index.catalogs,([namespace,byLocale])=>
    Array.from(byLocale,([locale,{plugin}])=>({namespace,locale,plugin}))).flat();
  const groups=settings.map(setting=>{
    const {forced='',pick='',preferred=[]}=typeof setting==='string'?{forced:setting}:setting;
    const chosen=forced?pi.canonicalLocale(forced):pi.resolveLocale(pick||null,preferred,index.locales);
    let reports;
    const language=pi.createLanguage(chosen,index,report=>reports.push(report),pi.formatLocale(chosen,preferred));
    const renders=lookups.map(({message,expected})=>{
      reports=[];
      const text=expected ? bound.get(expected).in(language).render(message) : pi.renderMessage(message,language);
      return {message,expected,result:{text,reports}};
    });
    const {locale,chain,dir,formats}=language;
    return {forced,pick,preferred,locale,chain,dir,formats,renders};
  });
  cases.push({name,sources,patches,locales:index.locales,conflicts,owners,providers,groups});
}

compare('empty',[],[],[{},'he-IL'],[text('notes','empty')]);
compare('incomplete translation over own and base catalogs',[notes,other],[
  patch('@c/pack','notes','de',{newNote:'Neu',blank:'',added:'Hidden'},true),
  patch('@c/pack','notes','pt-br',{newNote:'Nova anotação'}),
  patch('@c/pack','ghost','de',{hello:'Hidden'}),
  patch('@c/pack','notes','not a tag',{title:'Invalid'}),
],['de','de-CH-1996','pt-br','ja','fr','en','ar',{pick:'pt-BR',preferred:['pt-PT']},
   {pick:'es',preferred:['bad tag','de-AT']},{preferred:['en-IN']},{}]);
for(const [a,b] of [[true,true],[true,false],[false,true],[false,false]]) {
  compare('conflict with two packs '+a+' '+b,[notes],[
    patch('@z/second','notes','de',{newNote:'Second'},b),
    patch('@a/first','notes','DE',{newNote:'First'},a),
    patch('@z/second','notes','it',{empty:'Due'},b),
    patch('@a/first','notes','it',{empty:'Uno'},a),
  ],['de','it','it-CH'],[text('notes','newNote'),text('notes','empty'),text('notes','title')]);
}
compare('declarations and precedence',[
  source('@c/copy','notes',{fr:{newNote:'Nouvelle note',unseen:'Hidden'},en:{newNote:'Copy'}}),
  notes,other,
],[
  patch('@b/source','notes','en',{title:'Overlay'},true),
  patch('@a/early','notes','fr',{empty:'Aucune'}),
],['fr','en','ar'],[...queries,text('notes','unseen')]);
compare('aliases and language chain',[
  source('demo','@app/room.v1',{EN:{title:'Replaced'},en:{title:'Desk',empty:'New'},
    'zh-Hant':{title:'畫面'},zh:{empty:'新'},ar:{title:'مساحة'},'he-IL':{title:'חדר'}}),
],[
  patch('pack','@app/room.v1','iw-il',{title:'דף'},true),
  patch('pack','@app/room.v1','zh-hant-tw',{extra:'Hidden'}),
],['zh-Hant-TW','zh-Hant-HK','zh','ar-EG','iw-IL','es','en',
   {preferred:['zh-TW']},{preferred:['zh-HK']},{pick:'ar',preferred:['ar-EG']}],
   ['title','empty','extra'].map(k=>text('@app/room.v1',k)));
compare('translation only',[],[patch('pack','notes','fr',{title:'Undeclared'})],
  [{pick:'fr'},'en'],[text('notes','title')]);
const many=Array.from({length:64},(_,i)=>source('bundle','bundle.'+i,{en:{title:'Room '+i}}));
compare('many declarations',many,[],['en'],many.map(s=>text(s.namespace,'title')));

const invalid=[source('bad','', {en:{}}),source('bad','Bad!',{en:{}}),source('bad','x:y',{en:{}}),
  source('bad','notes',{}),source('bad','notes',{'not a tag':{}})];
for(const entry of invalid)assert.throws(()=>define(entry));
const groups=cases.flatMap(c=>c.groups),renders=groups.flatMap(g=>g.renders);
const reports=renders.flatMap(r=>r.result.reports);
assert.ok(reports.some(r=>r.kind==='fallback'&&r.used==='pt'));
assert.ok(reports.some(r=>r.kind==='fallback'&&r.used===undefined));
assert.ok(reports.some(r=>r.kind==='unknown'&&r.expected!==r.namespace));
const path=new URL('../hashish/internal/chord/testdata/pi-translations.json',import.meta.url);
const content='{\n  "revision": "'+revision+'",\n  "cases": [\n    '+
  cases.map(c=>JSON.stringify(c)).join(',\n    ')+'\n  ],\n  "invalid": '+JSON.stringify(invalid)+'\n}\n';
if(mode==='--write')writeFileSync(path,content);
else assert.equal(readFileSync(path,'utf8'),content,'Translation fixture differs from pinned Pi');
console.log('Chord translations:',cases.length,'registries,',groups.length,'languages,',renders.length,
  'lookups,',reports.length,'reports,',cases.flatMap(c=>c.conflicts).length,'conflicts,',invalid.length,'invalid declarations',mode);
