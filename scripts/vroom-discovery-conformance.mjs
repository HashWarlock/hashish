// Node 24. Rebuild the discovery oracle from the pinned Roam Git objects.
// Only the reader, selection and glob functions run. All plugin files,
// including maker declarations and malformed examples, are data.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';

const [repo,mode]=process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length!==4)
  throw Error('Usage: node scripts/vroom-discovery-conformance.mjs <pi-repository> --check|--write');
const {revision,projects}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[0-9a-f]{40}$/);
const roam=projects['apps/roam'];
const root=revision+':apps/roam';
const git=(...args)=>execFileSync('git',['--no-replace-objects','-C',repo,...args],{encoding:'utf8'});
const blob=path=>git('cat-file','blob',root+'/'+path);
const files=git('ls-tree','-rz','--name-only',root+'/plugins').split('\0').filter(Boolean);
const dirs=files.filter(f=>/^[^/]+\/plugin\.json$/.test(f)).map(f=>f.split('/')[0]).sort();
assert.deepEqual(dirs,roam.bundledPlugins);
assert.equal(dirs.length,44);
assert.deepEqual(dirs.filter(dir=>!files.includes(dir+'/plugin.ts')),['translations']);

// Keep each pure function intact. The schema constructors, application
// classes and imports in the surrounding modules are outside this test.
function excerpt(source,first,last,after=first) {
  const start=source.indexOf(first);
  const marker=source.indexOf(after,start);
  const end=source.indexOf(last,marker);
  assert.ok(start>=0 && marker>=start && end>start,'Missing pinned source for '+first);
  return source.slice(start,end+last.length);
}
const names=blob('src/api/v1/shared/plugin.ts');
const reader=blob('src/plugin-manifest.ts');
const selection=blob('src/plugin-selection.ts');
const chord=git('cat-file','blob',revision+':packages/chord/src/node/plugins/discover.ts');
const source=[
  ...['kebab','kebabPart','pluginNameMax','pluginNameProblem'].map(name=>
    excerpt(names,'function '+name+'(','\n}')),
  excerpt(blob('src/api/v1/shared/plugin-manifest.ts'),'export const MANIFEST_BOUNDS =','\n} as const;'),
  excerpt(reader,'export function readManifest(','\n]);','export const PLUGIN_ICONS:'),
  excerpt(selection,'export function judgeFolders(','\n}','function verdictOf('),
  excerpt(selection,'const CHOSEN:','\n}','function lastPart('),
  excerpt(chord,'export function matchesGlob(','\n}','function globExpression('),
  excerpt(chord,'function mayMatchBelow(','\n}'),
  'export {UNSHOWN_WORDS,mayMatchBelow};',
].join('\n');
const js=stripTypeScriptTypes(source,{mode:'strip'});
const pi=await import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));

// Compare error categories and warning order instead of host-specific
// JSON syntax messages, translated descriptions or suggested names.
function code(message,pattern,aliases={}) {
  const match=pattern.exec(message);
  assert.ok(match,'Unrecognized Pi diagnostic: '+message);
  return aliases[match[1]]??match[1];
}
const problemOf=message=>code(message,
  /^plugin\.json: (not JSON|not an object|name|version|title|description|icon|requires|default)\b/,
  {'not JSON':'json','not an object':'object'});
const warningOf=message=>code(message,/^(version|icon|unknown|\$schema)\b/,{'$schema':'schema'});
function manifestOf(read) {
  if (read.kind==='refused') return {name:read.name??'',problem:problemOf(read.error)};
  const {name,version,title,description,icon,requires,default:fallback}=read.manifest;
  return {name,version,title,description,icon:icon??'',requires,default_on:fallback==='on',
    warnings:read.warnings.map(warningOf)};
}
const manifests=[],makers=[],groups=[];
function manifest(text,shipped=false) {
  const expected=manifestOf(pi.readManifest(text,shipped?'earendil':'yours',roam.version));
  manifests.push({text,shipped,expected});
  return expected;
}
function maker(text) {
  const result=pi.pluginTsName(text);
  makers.push({text,expected:result.kind==='declined'?{declined:true}:{name:result.name}});
  return result;
}

// Save the raw manifests and the exact declaration from each shipped
// maker. Require that reading its full source gives the very same result.
for (const dir of dirs) {
  const path='plugins/'+dir+'/plugin.';
  const parsed=manifest(blob(path+'json'),true);
  assert.equal(parsed.problem,undefined);
  assert.equal(parsed.name,'pi.'+dir);
  if (!files.includes(dir+'/plugin.ts')) continue;
  const raw=blob(path+'ts');
  const line=raw.match(/^export const .*?\bplugin\(.*$/gm);
  assert.equal(line?.length,1);
  assert.deepEqual(pi.pluginTsName(raw),maker(line[0]));
  assert.deepEqual(pi.pluginTsName(raw),{kind:'name',name:parsed.name});
}

const valid={name:'acme.a',version:'1',title:'A',description:'Example'};
const json=changes=>JSON.stringify({...valid,...changes});
for (const input of ['', '{', '{"name":}', '{"name":"a",}', '/*comment*/{}', 'null', 'false', '[]', '42', '"x"', '{}'])
  manifest(input);
for (const name of [null,1,'','pi','mcp','mcp.x','pi.x','earendil','a.mcp','mcp-x','a.0','b.c-d2.e-0',
  '.a','a.','a..b','a--b','a_b','a-','0x',' x','X','é','a'.repeat(128),'a'.repeat(129)])
  manifest(json({name}));
for (const field of ['title','description','version']) {
  const max=pi.MANIFEST_BOUNDS[field];
  for (const value of [undefined,null,[],0,'',' \t\n','\u00a0\ufeff\u3000',' ok ', 'a'.repeat(max-1)+'😀','a'.repeat(max)+'😀'])
    manifest(json({[field]:value}));
}
for (const changes of [
  {}, {icon:'add'}, {icon:'visibility_off'}, {icon:'warning'}, {icon:'ADD'}, {icon:''}, {icon:null}, {icon:2},
  {requires:null},{requires:'pi.auth'},{requires:[1]},{requires:['acme.a']},{requires:['a','pi.auth','z']},
  {requires:['a','a']},{requires:['b','mcp.x']},{requires:['pi']},{default:'on'},{default:'off'},
  {default:null},{default:false},{default:'auto'},{icon:false,requires:false,default:false},
  {description:undefined,title:null,version:undefined},{title:'Σ 🔧',description:'e\u0301'},
  {icon:'unused',other:1,more:[], $schema:null},{'$schema':'valid'},
]) manifest(json(changes));
manifest(json({version:null,icon:'unused',other:true,$schema:42}),true);
manifest(json({version:undefined}),true);
manifest('{"name":"bad!","name":"valid","version":"1","title":"A","description":"B"}');
manifest('{"name":"acme.\\u0061","version":"1","title":"\\ud83d\\udca1","description":"line\\nbreak"}');

const declare=name=>'export const p = plugin("'+name+'");';
const normal=declare(valid.name);
for (const input of [
  '', 'const p = plugin("a")', 'export let p = plugin("a")', 'export default plugin("a")',
  'export const p = plugin("a")','export const p=plugin("a",)','export const p=plugin("")',
  "export const p=plugin('a')",'export const p=plugin(`a`)','export const p=plugin("a",2)',
  'export const p = plugin<A>("a")','export const p = obj.plugin("a")','export const p = plugin(value)',
  declare('not a.name!'),declare('π.名'),declare('bad\\t'),declare('a\nb'),declare('a\rb'),
  'export/**/const\n_0 /*x*/ = plugin\n( //x\n"acme.a", /*,*/ )',
  normal+normal,normal+' plugin("x")',normal+'plugin < T >()',normal+' otherplugin("x")',
  normal+' // plugin("x")', normal+' /* plugin("x") */',normal+' /*',normal+' / 2',normal+' /abc/',
  normal+' "str',normal+" 'str",normal+' `str',normal+' `str\nok`',normal+' `$'+'{x}`',
  normal+' "plugin (x)"',normal+" 'plugin <X>'",normal+' "πplugin("',normal+' "$plugin("',
  normal+' "foo\\"ok"',normal+' "a\nb"',normal+' "a\\\nb"',normal+' "1plugin("',normal+' "pluginish("',
  '/*'+normal+'*/','//'+normal,'\ufeffexport\u3000const\u00a0p=plugin("a")',
]) maker(input);
for (const end of ['\n','\r','\r\n','\u2028','\u2029']) maker('// ignored'+end+normal);
for (const id of ['_','$','x9','$a','9x','x-y','π','名','𐐀','a\u0301','x\u200c','x\u200d','\u200cx','☀','😀'])
  maker(normal.replace(' p ',' '+id+' '));

// Adapt synthetic observations as Selection.#read does. A maker which
// cannot be shown is absent unless it exceeds Pi's file size limit.
function candidate(folder,index) {
  const {name,layout,layer,manifest_problem:issue,maker_problem:problem}=folder;
  const origin=layer==='shipped'?'earendil':'yours';
  return {
    plugin:{name,layout,root:layer,dir:'folder-'+index},
    root:{origin,layer:layer==='shipped'?undefined:layer},
    manifest:issue==='missing'?{kind:'missing'}:issue?{kind:'unshown',why:issue}:
      pi.readManifest(folder.manifest,origin,roam.version),
    maker:problem?{kind:problem==='too_large'?'too_large':'missing'}:pi.pluginTsName(folder.maker),
    lastClaim:folder.last_claim,
  };
}
function verdictOf({claim='',verdict},folders) {
  const {kind}=verdict;
  let other=-1, reason='';
  if (kind==='shadowed') {
    other=folders.findIndex(f=>f.name===verdict.by.plugin && f.layer===verdict.by.root);
    assert.ok(other>=0);
  }
  if (kind==='refused') {
    const why=verdict.reason;
    const duplicate=why.match(/ is also claimed by folder-(\d+):/);
    const unshown=Object.entries(pi.UNSHOWN_WORDS).find(([,text])=>why==='plugin.json: '+text);
    if (duplicate) {
      other=Number(duplicate[1]);
      reason='duplicate';
    } else if (unshown) reason=unshown[0];
    else if (why.startsWith('a plugin needs a folder')) reason='file';
    else if (why.startsWith('no plugin.json:')) reason='missing';
    else if (why.includes(' is reserved for Pi Roam')) reason='reserved';
    else if (why.startsWith('plugin.ts: larger than')) reason='maker_too_large';
    else if (why.startsWith('plugin.ts names ')) reason='mismatch';
    else reason=problemOf(why);
  }
  return {kind,claim,reason,other};
}
function group(...items) {
  const folders=items.map((item,index)=>({
    name:'row-'+index,layout:'folder',layer:'own',
    ...(item.manifest_problem?{}:{manifest:json({})}),
    ...(item.maker_problem?{}:{maker:normal}), ...item,
  }));
  const verdicts=pi.judgeFolders(folders.map(candidate)).map(row=>verdictOf(row,folders));
  groups.push({folders,verdicts});
}
const shared={layer:'shared'};
const badTitle={manifest:json({title:0})};
const mismatch={maker:declare('acme.b')};
const previous={last_claim:valid.name};
const broken={manifest:'{',...previous};
const reserved={manifest:json({name:'pi.x'}),maker:declare('pi.x')};
group({});
group({layout:'file'});
group({layout:'file',manifest_problem:'missing',maker_problem:'missing'});
group({maker:'/* unfinished'});
group(mismatch);
group({...mismatch,...badTitle});
group({...badTitle,maker_problem:'too_large'});
group({manifest:'[]'});
group({manifest:'{'});
group({manifest:json({name:'bad name'})});
for (const field of ['version','title','description','icon','requires','default'])
  group({manifest:json({[field]:null})});
for (const issue of ['missing',...Object.keys(pi.UNSHOWN_WORDS)]) {
  group({manifest_problem:issue});
  group({maker_problem:issue});
}
group({},{});
group(shared,shared);
group(shared,{});
group({},shared,shared);
group(shared,{},shared,{});
group({},{},{});
group({...shared,...badTitle},{});
group({...shared,...mismatch},{});
group(shared,badTitle);
group(shared,mismatch);
group(badTitle,{maker_problem:'too_large'});
group(broken,shared);
group({...broken,...shared},{});
group({...previous,manifest_problem:'missing'},{});
group({...previous,manifest_problem:'outside'},shared);
group({...previous,manifest:json({name:'X'})},{});
group({...previous,manifest:json({name:'acme.b'}),maker:declare('acme.b')},{});
group({manifest:'{',last_claim:'pi.x'},reserved);
group({manifest:json({name:'earendil'}),maker_problem:'missing'});
group({manifest:json({name:'earendil.y',title:false}),maker_problem:'too_large'});
group({...reserved,layer:'shipped'},reserved,{...reserved,...shared});
group({layer:'shipped',manifest:blob('plugins/translations/plugin.json'),maker_problem:'missing'});

// Keep cases line-oriented for review, with the pin and names of each table.
const target=new URL('../hashish/internal/roomplugins/testdata/pi-discovery.json',import.meta.url);
const tables=Object.entries({groups,manifests,makers}).map(([key,rows])=>'  "'+key+'": [\n'+
  rows.map(row=>'    '+JSON.stringify(row)).join(',\n')+'\n  ]');
const output=('{\n  "revision": "'+revision+'",\n'+tables.join(',\n')+'\n}\n')
  .replaceAll('\u2028','\\u2028').replaceAll('\u2029','\\u2029');
if (mode==='--write') writeFileSync(target,output);
else assert.ok(readFileSync(target,'utf8')===output,'Pi plugin discovery fixture changed');
const measure=process.env.HASHISH_DISCOVERY_BENCH==='1';
const log=measure?console.error:console.log;
log('Roam:',dirs.length,'bundled manifests, 43 bundled makers,',manifests.length,'manifest cases,',
  makers.length,'maker cases,',groups.length,'groups,',groups.reduce((n,g)=>n+g.verdicts.length,0),'folder verdicts',mode);

// Chord matches the entire pattern but prunes a directory walk by splitting
// its original text on slashes before any expansion. Test both decisions
// independently, including when a brace alternative spans raw segments.
const paths=[
  'a','b','x','7',']','{a}','a+b','plugins','plugins/a','plugins/b','plugins/a/reader',
  'plugins/reader','plugins/parser','src','src/reader','src/tools/parser',
  'src/tools/deep/reader','reader','@acme/a','a/b',
];
const patterns=[
  '*','?','**','*/*','**/reader','*/reader','plugins/**','plugins/**/reader',
  '**/*er','p**/reader','src/**/**/reader','src/**r','plugins/[ab]','plugins/[!b]',
  'plugins/[^a]','[0-9]','[!]','[^]','[]a]','[a-z]','a[!x]b','a+b','{a}','{a,b}',
  '{plugins,src}/{reader,parser}','**/{a,{reader,parser}}','{,src/}reader',
  '{plugins/a,src/tools}/**','@*/?','plugins/*/?eader',
];
const rows=patterns.map(pattern=>{
  const segments=pattern.split('/');
  return {pattern,matches:paths.filter(path=>pi.matchesGlob(path,pattern)),
    below:paths.filter(path=>pi.mayMatchBelow(path,segments))};
});
const globTarget=new URL('pi-globs.json',target);
const globOutput='{\n  "revision": "'+revision+'",\n  "paths": '+JSON.stringify(paths)+',\n  "rows": [\n'+
  rows.map(row=>'    '+JSON.stringify(row)).join(',\n')+'\n  ]\n}\n';
if (mode==='--write') writeFileSync(globTarget,globOutput);
else assert.ok(readFileSync(globTarget,'utf8')===globOutput,'Chord glob fixture changed');
log('Chord:',patterns.length,'patterns,',paths.length,'paths,',patterns.length*paths.length,
  'pairs checked for matching and descent',mode);

// One sample is an entire batch, including both readers and folder
// decisions. Fixture construction, type stripping, I/O and checks are untimed.
const claims=dirs.map(dir=>'pi.'+dir);
let makerIndex=0;
const shipped=dirs.map((name,i)=>{
  const manifest=manifests[i];
  assert.ok(manifest.shipped && manifest.expected.name===claims[i]);
  const maker=name==='translations'?undefined:makers[makerIndex++];
  if (maker) assert.equal(maker.expected.name,claims[i]);
  return {
    plugin:{name,layout:'folder',root:'shipped',dir:name},
    root:{origin:'earendil'},
    manifest:manifest.text,
    maker:maker?.text,
  };
});
assert.equal(makerIndex,43);
function observe(folder) {
  return {
    plugin:folder.plugin,root:folder.root,
    manifest:pi.readManifest(folder.manifest,folder.root.origin,roam.version),
    maker:folder.maker===undefined?{kind:'missing'}:pi.pluginTsName(folder.maker),
  };
}
const warmup=10, samples=100, ns=[];
for (let i=0;i<(measure?warmup+samples:1);i++) {
  const start=process.hrtime.bigint();
  const verdicts=pi.judgeFolders(shipped.map(observe));
  const elapsed=Number(process.hrtime.bigint()-start);
  if (i>=warmup) ns.push(elapsed);
  assert.equal(verdicts.length,claims.length);
  for (let j=0;j<claims.length;j++) {
    assert.equal(verdicts[j].claim,claims[j]);
    assert.equal(verdicts[j].verdict.kind,'chosen');
  }
}

if (measure) {
  const compiler=process.platform==='win32'?'.tools/v/v.exe':'.tools/v/v';
  const cc=process.env.HASHISH_CC||(process.platform==='darwin'?'clang':'gcc');
  const run=args=>execFileSync(compiler,args,{cwd:new URL('../',import.meta.url),encoding:'utf8'}).trim();
  const v=JSON.parse(run(['-cc',cc,'hashish/internal/roomplugins/discovery_test.v']));
  const inputBytes=shipped.reduce((n,f)=>n+Buffer.byteLength(f.manifest)+Buffer.byteLength(f.maker??''),0);
  assert.equal(v.revision,revision);
  assert.equal(v.bytes,inputBytes);
  assert.deepEqual(v.claims,claims);
  function stats(ns) {
    assert.equal(ns.length,samples);
    assert.ok(ns.every(n=>Number.isSafeInteger(n) && n>0));
    const sorted=[...ns].sort((a,b)=>a-b);
    const percentile=p=>sorted[Math.ceil(p*sorted.length)-1];
    return {p50Ns:percentile(.50),p95Ns:percentile(.95),p99Ns:percentile(.99),ns};
  }
  console.log(JSON.stringify({
    revision,platform:process.platform,arch:process.arch,node:process.version,compiler:run(['version']),cc,
    scope:'One in-memory batch of shipped manifest reads, maker declaration reads and folder verdicts. No filesystem, plugin execution or policy planning.',
    warmup,samples,inputBytes,manifests:shipped.length,makerDeclarations:makerIndex,
    pi:stats(ns),vroom:stats(v.ns),
  }));
}
