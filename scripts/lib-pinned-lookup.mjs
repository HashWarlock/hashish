// Run the review pin's tests, including the real deadlines and cancellation.
// The deterministic POSIX volume below supplies metadata to Durable's
// NodeDirReader. No external command, host filesystem or daemon is involved.
import assert from 'node:assert/strict';
import {posix} from 'node:path';
import {evaluate,save,revision} from './lib-pinned-roam.mjs';
import {sessionReference} from './vroom-session-reference.mjs';

const {join,resolve,dirname,basename}=posix;
function block(text,marker,end='\n}') {
  const i=text.indexOf(marker),j=text.indexOf(end,i);
  assert.ok(i>=0 && j>i,marker);
  return text.slice(i,j+end.length);
}

function volume(source) {
  const files=new Map();
  const dir='/review';
  const core=source('packages/durable/src/env/index.ts');
  const io=source('packages/durable/src/env/node.ts');
  const {ok,err,FileError}=evaluate(['export function ok<','export function err<','export class FileError']
    .map(start=>block(core,start)).join('\n'),{},'{ok,err,FileError}');
  function put(path,kind,target) {
    files.set(path,{kind,target});
  }
  function mkdir(path) {
    if (files.has(path)) return;
    if (path!=='/') mkdir(dirname(path));
    put(path,'directory');
  }
  async function lstat(path) {
    const {kind}=files.get(path);
    return {size:0,mtimeMs:0,isFile:()=>kind==='file',isDirectory:()=>kind==='directory',
      isSymbolicLink:()=>kind==='symlink'};
  }
  const {NodeDirReader,fileInfoFromStats}=evaluate(['function fileKindFromStats','function fileInfoFromStats',
    'function abortResult','function closedResult','function isNodeError','class NodeDirReader']
    .map(start=>block(io,start,start==='function fileKindFromStats'?'\n\treturn undefined;\n}':'\n}')).join('\n'),
    {basename,resolve,lstat,FileError,ok,err,toFileError:error=>{throw error;}},'{NodeDirReader,fileInfoFromStats}');
  class NodeExecutionEnv {
    async openDirReader(path) {
      assert.equal(files.get(path)?.kind,'directory');
      const names=[...files.keys()].filter(p=>p!==path && dirname(p)===path);
      let i=0;
      return ok(new NodeDirReader({
        async read(){return i<names.length?{name:basename(names[i++])}:null;},
        async close(){},
      },path));
    }
    async canonicalPath(path) {
      const target=files.get(path)?.target;
      return files.has(target)?ok(target):err(new FileError('not_found','missing'));
    }
    async fileInfo(path) {return fileInfoFromStats(path,await lstat(path));}
  }
  return {
    files,dir,
    api:{NodeExecutionEnv,FileError,tmpdir:()=>'/tmp',join,mkdir,realpath:async p=>p,
      mkdtemp:async prefix=>{
        const path=prefix.endsWith('out-')?'/outside':dir;
        mkdir(path);
        return path;
      },
      rm:async path=>{for(const p of files.keys()) if(p===path||p.startsWith(path+'/')) files.delete(p);},
      symlink:async (target,path)=>put(path,'symlink',target),
      writeFile:async path=>put(path,'file'),
      execFile(name,paths,answer){
        assert.equal(name,'mkfifo');
        for(const path of paths) put(path,'fifo');
        answer(null);
      }},
  };
}

export async function checkLookup({git,source,roam,fold,context,must,dotted}) {
  const {creation:schema}=await sessionReference(git,revision,
    'export * from "../../../chord/src/contracts/schema.ts"; export {compile} from "@earendil-works/pi-schema";');
  const paths=evaluate(roam('src/api/v1/shared/full-paths'),{},'{appendedPath,resolvedPath,PLACED_PATH_PATTERN}');
  const checkValue=evaluate(roam('src/api/v1/shared/check-value'),{compile:schema.compile},'checkValue');
  const {FolderPath,PlacedFilePath,FilesCompleted}=evaluate([
    block(roam('src/api/v1/shared/ids'),'export const FolderPath =',';'),
    block(roam('plugins/files/file-mention'),'export const PlacedFilePath =',';'),
    block(roam('plugins/files/contract'),'export const FilesCompleted =','\n});')].join('\n'),
    {...schema,...paths},'{FolderPath,PlacedFilePath,FilesCompleted}');
  const joined=evaluate(block(roam('plugins/files/places'),'export function joined('),paths,'joined');
  const rank=evaluate(roam('plugins/mentions/rank'),fold,'{rankLabel,prepareLabel,rankPreparedLabel,byRank,topItems}');
  const scope={...context,checkValue,...paths,joined,must,dotted,...rank,PlacedFilePath,FilesCompleted};
  const search=evaluate(roam('plugins/files/search'),scope,'{searchFiles,SEARCH_BOUNDS,SEARCH_MAX}');
  const step=evaluate(roam('plugins/files/complete'),scope,'{completeIn,COMPLETE_ENTRIES,COMPLETE_MS,COMPLETE_MAX,LINKS_MAX}');
  const limits=[search.SEARCH_BOUNDS.entries,search.SEARCH_BOUNDS.ms,search.SEARCH_MAX,
    step.COMPLETE_ENTRIES,step.COMPLETE_MS,step.COMPLETE_MAX,step.LINKS_MAX];
  assert.deepEqual(limits,[20000,2000,20,5000,2000,20,40]);
  const suites=[],scores=[],groups=[],lookups=[],bounds=[];
  const {api,files,dir}=volume(source);
  let id='';
  function group(items) {
    const input=items.map(({label,score})=>({label,score}));
    const output=rank.topItems(items);
    groups.push({input,order:output.map(item=>items.indexOf(item))});
    return output;
  }
  async function observe(completion,args) {
    const [,folder,query,,only]=args;
    const call=completion?step.completeIn:search.searchFiles;
    let result;
    try {result=await call(...args);}
    catch(error) {
      if(id!=='search-9') throw error;
      bounds.push({id,cancelled:true});
      throw error;
    }
    const {partial}=result;
    const matches=completion?result.entries.map(({name,kind,placed})=>({path:name,kind,placed})):result.files;
    if(files.size>100 || ['search-7','search-8','search-11','complete-7'].includes(id) ||
      (id==='complete-9'&&partial)) {
      // The number of batches completed before the wall-clock cutoff varies.
      bounds.push({id,partial,...(id==='search-11'?{}:{count:matches.length})});
    } else {
      const input=[];
      for(const [path,{kind,target}] of files) {
        if(!path.startsWith(dir+'/')||kind==='fifo') continue;
        input.push({path:path.slice(dir.length+1),kind,target,
          target_kind:target?files.get(target)?.kind:undefined});
      }
      if(id==='search-5') input.push({path:'src/a.ts',kind:'file'});
      if(id==='complete-8') {
        assert.equal(folder,'C:\\');
        input.push({path:'a.md',kind:'file'},{path:'link',kind:'symlink',target:'C:\\'+'projects\\'.repeat(500)+'file.txt',target_kind:'file'});
      }
      lookups.push({id,query,completion,folders:only==='folders',input,matches,partial});
    }
    return result;
  }
  for(const [suite,path,n] of [['rank','mentions',8],['search','files',11],['complete','files',9]]) {
    const tests=[];
    let before=()=>{},after=()=>{};
    evaluate(roam('plugins/'+path+'/test/'+suite+'.test'),{
      ...api,...scope,...search,...step,context:context.BACKGROUND_CONTEXT,assert,
      beforeEach:cb=>{before=cb;},afterEach:cb=>{after=cb;},describe:(_,cb)=>cb(),
      it:(title,opt,cb)=>tests.push({title,run:cb??opt}),
      rankLabel(query,label) {
        const score=rank.rankLabel(query,label);
        if(suite==='rank') scores.push({query,label,score});
        return score;
      },
      topItems:group,
      searchFiles:(...args)=>observe(false,args),completeIn:(...args)=>observe(true,args),
    });
    assert.equal(tests.length,n);
    suites.push({suite,names:tests.map(test=>test.title)});
    for(const [i,test] of tests.entries()) {
      id=suite+'-'+(i+1);
      await before();
      try {await test.run();}
      finally {await after();}
    }
  }
  group([{label:'b',score:50},{label:'a',score:50},{label:'c',score:80}]);
  save('internal/roomfiles/pi-lookup.json',{suites,limits,scores,groups,lookups,bounds});
  console.log('Roam workspace lookup: 8 ranking, 11 search and 9 completion callbacks,',
    scores.length,'scores,',lookups.length,'ordered responses,',bounds.length,'boundary reports');
}
