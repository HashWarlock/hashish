// Compare the pinned catalog shapes and stale decisions without a worktree.
import assert from 'node:assert/strict';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';
import {runInNewContext} from 'node:vm';
import {blob,languages,mode,plugin,plugins,revision,script,sources,untranslated} from './lib-pinned-catalogs.mjs';

const declarationsByName=sources.map(({file,catalog,messages})=>{
  const english=messages.translations[0].messages;
  const keys=Object.keys(english);
  const kinds=keys.map(k=>typeof english[k]==='string'?'s':typeof english[k]==='function'?'f':'?').join('');
  assert.ok(!kinds.includes('?'));
  return {file,catalog,namespace:messages.namespace,keys,kinds};
});
const metadata=[];
for(const {locale,name,catalogs,pluginTexts} of languages){
  assert.equal(pluginTexts.locale,locale);
  assert.deepEqual(Object.keys(pluginTexts.plugins).sort(),plugins);
  for(const value of Object.values(pluginTexts.plugins))assert.ok(value.title&&value.description);
  assert.equal(catalogs.length,sources.length);
  const byNamespace=new Map(catalogs.map(c=>[c.namespace,c]));
  assert.equal(byNamespace.size,sources.length);
  assert.equal(untranslated(catalogs).length,0);
  for(const {namespace,keys} of declarationsByName){
    const catalog=byNamespace.get(namespace);
    assert.equal(catalog.locale,locale);
    assert.deepEqual(Object.keys(catalog.messages).sort(),[...keys].sort());
  }
  metadata.push({locale,name});
}
const reports=[];
for(const [index,language] of languages.entries()){
  // Mutate one key per namespace in each language. Rotate missing,
  // empty and wrong-form cases. Roam ignores the extra keys.
  const damaged=declarationsByName.map(({namespace,keys},i)=>{
    const c=language.catalogs.find(one=>one.namespace===namespace);
    const messages={...c.messages};
    const key=keys[(i+index)%keys.length];
    switch ((i+index)%3) {
      case 0: delete messages[key]; break;
      case 1: messages[key]=''; break;
      case 2: messages[key]=typeof messages[key]==='string'?()=>1:'changed'; break;
    }
    assert.ok(!Object.hasOwn(messages,'unused'));
    messages.unused='extra key';
    return {...c,messages};
  });
  const missing=untranslated(damaged).map(({source,key})=>source.catalog+'.'+key);
  assert.equal(missing.length,sources.length);
  reports.push({locale:language.locale,missing});
}

// Exercise the script's own stale decision with a controlled Git
// response table. A shallow checkout cannot establish actual edit order.
const staleCode=stripTypeScriptTypes(blob(plugin+'stale.ts'),{mode:'strip'});
const loop=staleCode.slice(staleCode.indexOf('let stale = 0;'),staleCode.indexOf('function git('));
const changed=staleCode.slice(staleCode.indexOf('function changed('));
assert.ok(loop.includes('for (const language') && changed.includes('status'));
const history=[];
for(let flags=0;flags<16;flags++){
  const committed=Boolean(flags&1),later=Boolean(flags&2);
  const english_dirty=Boolean(flags&4),catalog_dirty=Boolean(flags&8);
  const lines=[];
  const git=args=>{
    const path=args.at(-1);
    if(args[0]==='status')return (path===sources[0].file?english_dirty:catalog_dirty)?'M '+path:'';
    if(args.includes('-1'))return committed?'abc':'';
    if(args[0]==='log')return later?'123 edited\n456 edited':'';
    throw Error('Unexpected fixture command');
  };
  runInNewContext(loop+changed,{
    values:{locale:'fr'},languages,sources:[sources[0]],git,console:{log:line=>lines.push(line)},
  });
  const last=lines.pop();
  assert.ok(last==='No catalog is older than its English.'||last==='1 catalogs to look at.');
  history.push({committed,later,english_dirty,catalog_dirty,stale:lines.length>0,
    pending:lines.includes('  (uncommitted changes)')});
}
const source=script(plugin+'english.ts');
const shown=runInNewContext(source.slice(source.indexOf('function shown('))+'\n;shown');
const functions=[
  '(x        , y       ) =>\n\t\ttext(x, y)',
  'function words(name       ) {\n\treturn name;\n}',
  'x => "a  b"', 'function direct(x) { return x }', 'native form', '() => 1',
].map(text=>({text,expected:shown({toString:()=>text}).function}));
const rows=table=>'[\n    '+table.map(row=>JSON.stringify(row)).join(',\n    ')+'\n  ]';
const content='{\n  "revision": "'+revision+'",\n  "languages": '+rows(metadata)+
  ',\n  "sources": '+rows(declarationsByName)+',\n  "plugins": '+JSON.stringify(plugins)+
  ',\n  "reports": '+rows(reports)+',\n  "history": '+rows(history)+',\n  "functions": '+rows(functions)+'\n}\n';
const path=new URL('../hashish/internal/chord/testdata/pi-catalog-freshness.json',import.meta.url);
if(mode==='--write')writeFileSync(path,content);
else assert.ok(readFileSync(path,'utf8')===content,'Pinned catalog declarations changed');
const kinds=declarationsByName.map(item=>item.kinds).join('');
console.log('Roam catalogs:',sources.length,'sources,',languages.length,'languages,',
  kinds.length,'keys ('+[...kinds].filter(c=>c==='f').length+' functions),',
  kinds.length*languages.length,'translations,',plugins.length*languages.length,'plugin labels,',
  reports.flatMap(row=>row.missing).length,'missing,',history.length,'histories,',functions.length,'forms',mode);
