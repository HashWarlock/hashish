// Exercise the pinned Roam workers, placement code and Files checks. Supply
// logical machine I/O, permission tables and a document reference locally.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';
import {evaluate,save} from './lib-pinned-roam.mjs';

const [repo,mode] = process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length!==4)
  throw Error('Usage: node scripts/vroom-workspace-files-conformance.mjs <pi-repository> --check|--write');
const {revision,projects} = JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[a-f0-9]{40}$/);
const git=(...args)=>execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}
});
const root=revision+':apps/roam';
assert.equal(git('rev-parse','--verify',root).trim(),projects['apps/roam'].tree);
const source=path=>git('cat-file','blob',root+'/'+path);
const part=(text,start,end)=>{
  const i=text.indexOf(start), j=end===undefined?text.length:text.indexOf(end,i+start.length);
  assert.ok(i>=0 && j>i,'Missing '+start+' or '+end);
  return text.slice(i,j);
};
const load=async text=>{
  const js=stripTypeScriptTypes(text,{mode:'strip'});
  assert.doesNotMatch(js,/\bimport\s*[(.'"]|^\s*import\s/m);
  return import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));
};
const names=source('src/api/v1/shared/agent-names.ts');
const files=source('plugins/files/file-expansion.ts');
const documents=source('plugins/markdown-documents/worker.ts');
const placement=source('plugins/mentions/expansion.ts');
const server=source('plugins/files/contract.server.ts');
const browser=source('plugins/files/files-object.ts');
const listing=source('plugins/files/folder-listing.ts');
const limits=source('plugins/files/contract.ts');
const pi=await load([
  source('src/api/v1/shared/full-paths.ts'),
  part(names,'export function agentKind'),
  'const SessionWorkspace={name:"pi.sessions.session"};',
  part(files,'const READABLE'),
  part(placement,'export const MENTION_BUDGET','const EXPANSIONS'),
  part(placement,'function placeAll('),
  'export {placeAll};',
  source('plugins/files/hidden-names.ts'),
  'const uploadsFolderOn=async()=>"/uploads",outsideFolders=()=>new Error("outside");',
  'const must=result=>{if(!result.ok) throw Error("read");return result.value};',
  part(server,'export async function reachablePath','export function outsideFolders'),
  part(limits,'export const FILES_TEXT_MAX',';')+';',
  part(browser,'export function entryOf','async function signedUrl'),
  part(listing,'class FolderReader'),
  'export {content,FolderReader};',
  'const reached=async (_things, keep)=>keep,realPathOn=async (_,path)=>path;',
  'const failureOf=()=>({kind:"failed"}), READING={kind:"reading"};',
  // The Chord contract orders on bucket, then name. Mount no browser UI.
  'const FolderEntryOrder={compare:(a,b)=>a.bucket-b.bucket||(a.name<b.name?-1:a.name>b.name?1:0)};',
].join('\n'));
const md=await load([
  part(names,'export function agentKind'),
  'const DocumentKind={name:"pi.markdown-documents.document"},withTicks=doc=>doc;',
  part(documents,'const ENCODER','const INSTRUCTIONS'),
  'export {documentText};'
].join('\n'));
assert.match(limits,/order: \["bucket", "name"\]/);
assert.equal(pi.FOLDER_NAMES,200);
assert.equal(pi.FILES_TEXT_MAX,1048576);
assert.equal(pi.IMAGE_MAX,20971520);
assert.deepEqual(pi.MENTION_BUDGET,{bytes:51200,lines:2000,images:1});
assert.deepEqual(pi.INPUT_BUDGET,{bytes:204800,images:4,mentions:20});

const dirs=['/','/review','/review/src','/review/empty','/reviewer','/private','/many','/many/z','/many/a'];
const pixel=source('plugins/files/test/file-expansion.test.ts').match(/const PIXEL = Buffer.from\(\s*"([A-Za-z0-9+/=]+)"/)[1];
const rows=[];
const add=(path,value,repeat=1,machine='build')=>rows.push({path,machine,base64:Buffer.from(value).toString('base64'),repeat});
add('/review/check.md','\uFEFF# Q3\n🐝 status\nShip');
add('/review/check.md','From the other machine',1,'docs');
add('/review/empty.txt','');
add('/review/blob.bin',[1,2,0,3]);
add('/review/invalid.txt',[0xed,0xa0,0x80]);
add('/review/picture.txt',Buffer.from(pixel,'base64'));
// Keep the misleading file extensions and use complete files. Workspace
// sends now decode these bytes before the receiver can see an image.
const {inputs}=JSON.parse(readFileSync(new URL('../hashish/internal/roomimages/testdata/pi-images.json',import.meta.url)));
for(const [path,key] of [['frame.png','jpeg'],['diagram.jpg','gif'],['old.txt','gif87'],['banner.gif','webp']])
  add('/review/'+path,Buffer.from(inputs[key].data,'base64'));
add('/review/short.txt','GIF89');
add('/review/.cache','skip');
add('/review/.gitignore','build/');
add('/review/Thumbs.db','junk');
add('/review/.prettierrc.json','{}');
add('/review/large.txt','x',1048577);
add('/private/notes.txt','Private notes');
add('/reviewer/extra.txt','Sibling folder');
for (let n=0;n<203;n++) add('/many/f'+String(n).padStart(3,'0'),'');
const ok=value=>({ok:true,value});
let opened=0, closed=0;
function machineEnv(id) {
  const table=new Map();
  for(const path of dirs) table.set(path,{kind:'directory',size:0});
  for (const row of rows.filter(x=>x.machine===id)) {
    const data=Buffer.from(row.base64,'base64');
    const bytes=row.repeat===1?data:Buffer.alloc(row.repeat*data.length,data);
    table.set(row.path,{kind:'file',size:bytes.length,bytes});
  }
  const list=parent=>Array.from(table.entries()).filter(([path])=>pi.parentPath(path)===parent && path!==parent)
    .map(([path,info])=>({name:pi.lastName(path),path,kind:info.kind,size:info.size,mtimeMs:100}));
  return {
    canonicalPath:async path=>{assert.ok(table.has(path));return ok(path)},
    fileInfo:async path=>ok(table.get(path)),
    listDir:async path=>ok(list(path)),
    openDirReader:async path=>ok({next:async()=>ok({entries:list(path),done:true}),close:async()=>{}}),
    openBinaryReader:async path=>{
      opened++;
      const file=table.get(path);
      return ok({info:async()=>ok(file),read:async (i,n)=>ok(file.bytes.subarray(i,i+n)),close:async()=>{closed++}});
    }
  };
}
const envs={build:machineEnv('build'),docs:machineEnv('docs')};
const locations={tools:async()=>({location:{machine:'build'},env:envs.build}),envAt:async loc=>envs[loc.machine]};
const browse=[];
for(const kind of ['read','use']) {
  const folders=['/review'];
  const host={env:envs.build};
  for(const path of ['/review','/private','/reviewer','/review/empty']) {
    for (const [only,hidden] of [[false,false],[false,true],[true,false]]) {
      const status={set(value){this.value=value}};
      const bound=kind==='read'?{kind:'place',folders:()=>folders}:{kind:'machine'};
      const reader=new pi.FolderReader({keep:{value:host}},path,{bound,hidden,folders:only},status,{}, {abortSignal:new AbortController().signal});
      const entries=await reader.read();
      reader.stop();
      const allowed=status.value.kind==='read';
      assert.equal(allowed,kind==='use'||pi.inFolders(folders,path));
      browse.push({kind,path,only,hidden,allowed,names:entries.map(e=>e.name)});
    }
  }
}
const reads=[];
for(const kind of ['read','use']) {
  const host={env:envs.build};
  for(const row of rows.filter(x=>x.machine==='build'&&!x.path.startsWith('/many/'))) {
    const path=row.path;
    let placed;
    try { placed=await pi.reachablePath(host,{kind,folders:['/review']},'demo',path,{}); }
    catch(error) { assert.equal(error.message,'outside'); }
    const result=placed===undefined?{}:await pi.content(host,placed,{});
    reads.push({kind,path,allowed:placed!==undefined,expected:result});
  }
}
const cases=[];
const file=(name,machine='build')=>({machine,path:name.startsWith('/')?name:'/review/'+name,label:name});
const doc={path:'plan/outcome.md',label:'Forecast & "notes" <Q3>'};
const markdown='# Q3\n\nNumbers are up.\n🐝\nFinal line';
async function exercise(refs,bytes=51200,lines=2000) {
  const budget={bytes:Math.min(bytes,Math.floor(pi.INPUT_BUDGET.bytes/refs.length)),lines,images:1};
  const sent=[], types=[], expanded=[];
  for(const ref of refs) {
    const {machine,path,label}=ref;
    const type=machine?'pi.files.file':'pi.markdown-documents.document';
    const subject=machine?{machine,path}:{thing:path};
    const read=machine?await pi.FILE_EXPANDER.expand(subject,locations,budget,{}):
      await md.documentText({readText:async()=>({markdown})},budget,{});
    assert.equal(read.kind,'expanded');
    sent.push({type,subject,label});
    types.push({worker:machine?pi.FILE_EXPANDER:{ids:()=>[['kind',pi.agentKind(type)],['thing',path]]}});
    expanded.push({attributes:[],...read});
  }
  const blocks=pi.placeAll(sent,types,expanded,budget).flatMap(x=>x.content);
  cases.push({refs,bytes,lines,blocks});
}
for(const name of ['blob.bin','invalid.txt','empty.txt','check.md','picture.txt','frame.png','diagram.jpg','old.txt','banner.gif','short.txt','/review/empty','/review','/many']) await exercise([file(name)]);
await exercise([file('check.md'),file('check.md','docs'),doc]);
await exercise([file('picture.txt'),file('frame.png'),file('diagram.jpg'),file('old.txt'),file('banner.gif')]);
await exercise([{...file('check.md'),label:'A'.repeat(205)+'&'}]);
for(const bytes of [8,9,10,13,14,15,30,51200]) {
  await exercise([doc],bytes);
  await exercise([file('check.md')],bytes);
}
for(const lines of [1,2,3,4,5,6]) await exercise([doc],51200,lines);
await exercise([file('check.md')],51200,2);
await exercise([file('/many')],51200,3);
const refusal=await pi.FILE_EXPANDER.expand({machine:'other',path:'/private/notes.txt'},locations,pi.MENTION_BUDGET,{});
assert.equal(refusal.kind,'unavailable');
assert.equal(opened,closed);
const fixture={revision,dirs,rows,browse,reads,markdown,cases};
const dest=new URL('../hashish/internal/roomfiles/pi-workspace.json',import.meta.url);
const data=JSON.stringify(fixture,null,2)+'\n';
if(mode==='--write') writeFileSync(dest,data); else assert.equal(readFileSync(dest,'utf8'),data);
console.log('Pi workspace',cases.length,'packets,',browse.length,'listings,',reads.length,'reads,',closed,'closed file readers');

// Run the original assertions. Record the name and registry at each call,
// including an absent registry, and compare the complete public selection
// in V. No viewer gets mounted and no file contents are evaluated.
const ft=evaluate(source('plugins/files/file-type.ts'),{},
  '{extensionOf,mediaOf,mediaExtensions,PAGE_EXTENSIONS,isPage,KNOWN_TYPES,typeIn}');
const pick=evaluate(source('plugins/files/viewer-pick.ts'),{extensionOf:ft.extensionOf},
  '{listedViewers,viewersOf}');
const hidden=[],lookups=new Set(),tabs=[],suites=[];
const held=viewer=>({viewer:viewer.viewer,extensions:viewer.extensions,holds:viewer.holds});
const textViewer={viewer:'pi.files.text',holds:'text',extensions:[]};
function choices(name,registry,text=textViewer){
  const listed=pick.listedViewers(name,registry);
  const all=pick.viewersOf(name,registry,text);
  tabs.push({name,registry:Array.from(registry?.values()??[],item=>held(item.value)),
    text:text.viewer,listed:listed.map(v=>v.viewer),viewers:all.map(v=>v.viewer)});
  return {listed,all};
}
const env={...ft,assert,
  describe:(_name,run)=>run(),
  hiddenName:name=>{
    const value=pi.hiddenName(name);
    hidden.push({name,value});
    return value;
  },
  viewersOf:(name,registry,text)=>choices(name,registry,text).all,
  listedViewers:(name,registry)=>choices(name,registry).listed
};
for(const key of ['extensionOf','mediaOf','isPage']){
  env[key]=name=>{lookups.add(name);return ft[key](name)};
}
for(const [suite,count] of [['hidden-names',4],['file-type',8],['viewer-pick',3]]){
  const names=[];
  evaluate(source('plugins/files/test/'+suite+'.test.ts'),{...env,it:(title,run)=>{
    assert.equal(run(),undefined);
    names.push(title);
  }});
  assert.equal(names.length,count);
  suites.push({suite,names});
}
assert.equal(hidden.length,23);
assert.equal(tabs.length,8);
const table=new Map(ft.KNOWN_TYPES.map(value=>[value.extension,{value}]));
assert.equal(table.size,41);
for(const key of table.keys()) lookups.add('sample.'+key.toUpperCase());
for(const key of ['.env.local','README.','a.tar.ZIP','notes.custom','clip.svg.txt','雪.aViF']) lookups.add(key);
const types=Array.from(lookups,name=>{
  const media=ft.mediaOf(name);
  const mime=ft.typeIn(table,name);
  return {name,has_extension:ft.extensionOf(name)!==undefined,extension:ft.extensionOf(name)??'',
    mime:mime??'',kind:media?.kind??(ft.isPage(name)?'page':mime?'named':'')};
});
const groups=['image','audio','video','page'].map(kind=>({kind,
  extensions:kind==='page'?ft.PAGE_EXTENSIONS:ft.mediaExtensions(kind)}));
const custom=new Map([['md',{value:{extension:'md',type:'text/x-review'}}]]);
const overrides=['review.MD','doc.json','.md','notes.'].map(name=>({name,
  result:ft.typeIn(custom,name)??'',missing:ft.typeIn(undefined,name)??''}));
save('internal/roomfiles/pi-viewers.json',{suites,hidden,types,groups,tabs,overrides,known:ft.KNOWN_TYPES});
console.log('Pi Files',suites.flatMap(s=>s.names).length,'callbacks,',hidden.length,'visibility checks,',
  types.length,'names,',tabs.length,'viewer selections,',ft.KNOWN_TYPES.length,'types');
import {checkFileServer} from './lib-pinned-files-server.mjs';
await checkFileServer(git,projects,ft,table);
