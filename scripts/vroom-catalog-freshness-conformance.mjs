// Node 24. Load the pinned Roam catalog declarations and compare their
// message shapes. No formatter calls, plugin activation or worktree reads.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';

const [repo,mode]=process.argv.slice(2);
if(!repo || !['--check','--write'].includes(mode) || process.argv.length!==4)
  throw Error('Usage: node scripts/vroom-catalog-freshness-conformance.mjs <pi-repository> --check|--write');
const {revision,projects}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[0-9a-f]{40}$/);
const git=(args,input)=>execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  env:{...process.env,GIT_NO_LAZY_FETCH:'1'},input,maxBuffer:16*1024*1024,
});
const root=revision+':apps/roam';
assert.equal(git(['cat-file','-t',revision]).toString().trim(),'commit');
assert.equal(git(['rev-parse','--verify',root]).toString().trim(),projects['apps/roam'].tree);
const plugin='plugins/translations/';
const paths=git(['ls-tree','-r','--name-only',root]).toString().trim().split('\n')
  .filter(path=>/^(?:plugins\/[a-z-]+|src\/things)\/(?:plugin\.json|plugin\.ts|(?:page-)?messages\.ts)$/.test(path)
    || (path.startsWith(plugin)&&path.endsWith('.ts')&&!path.includes('/test/')));
const blobs=git(['cat-file','--batch'],paths.map(path=>root+'/'+path+'\n').join(''));
const files=new Map();
let offset=0;
for(const path of paths) {
  const next=blobs.indexOf(10,offset);
  const [,size]=/^([a-f0-9]{40}) blob (\d+)$/.exec(blobs.toString('ascii',offset,next)).slice(1);
  offset=next+1;
  files.set(path,blobs.toString('utf8',offset,offset+Number(size)));
  offset+=Number(size)+1;
}
assert.equal(blobs.length,offset);
function blob(path){const code=files.get(path);assert.ok(code,path);return code}
function script(path){
  const js=stripTypeScriptTypes(blob(path),{mode:'strip'})
    .replace(/^import\s+[\s\S]*?from\s*"[^"\n]+";/gm,'').replace(/^export\s+/gm,'');
  assert.doesNotMatch(js,/\bimport\s*[(.'"]|^\s*import\s/m);
  return js;
}
function declarations(path,expression,inputs={}){
  return runInNewContext(script(path)+'\n;('+expression+')',{...inputs},
    {filename:path,codeGeneration:{strings:false,wasm:false}});
}
// The source plugin helper receives an English map and an optional
// subnamespace. Preserve the source list and its original key order.
const origin=plugin+'sources.ts';
const aliases={};
for(const [,path,alias] of blob(origin).matchAll(/\{ file: "([^"]+)", catalog: "[^"]+", messages: (\w+) \}/g)){
  const [,name,owner]=/export const (\w+) = (\w+)\.messages\(/.exec(blob(path));
  const [,namespace]=/ = plugin\("([^"]+)"\)/.exec(blob(path.replace(/[^/]+$/,'plugin.ts')));
  aliases[alias]=declarations(path,name,{[owner]:{
    messages:({en},suffix)=>({namespace:namespace+(suffix?'.'+suffix:''),translations:[{messages:en}]}),
  }});
}
const {sources,untranslated}=declarations(origin,'{sources,untranslated}',aliases);
const sourceFiles=paths.filter(p=>p.endsWith('messages.ts')&&!p.startsWith(plugin));
assert.deepEqual([...sources].map(s=>s.file).sort(),sourceFiles.sort());
const plugins=paths.filter(p=>p.startsWith('plugins/')&&p.endsWith('/plugin.json'))
  .map(path=>JSON.parse(blob(path)).name).sort();
const languagesByName={};
for(const [,name,id] of blob(plugin+'languages.ts').matchAll(/import \{ (\w+) \} from "\.\/catalogs\/([\w-]+)\.ts"/g)){
  const path=plugin+'catalogs/'+id+'.ts';
  const values={};
  for(const [,source,alias,file] of blob(path).matchAll(/import \{ (\w+)(?: as (\w+))? \} from "\.\/([^"]+)"/g)){
    values[alias||source]=declarations(plugin+'catalogs/'+file,source);
  }
  languagesByName[name]=declarations(path,name,values);
}
const languages=declarations(plugin+'languages.ts','languages',languagesByName);
assert.equal(languages.length,7);
assert.equal(sources.length,41);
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
