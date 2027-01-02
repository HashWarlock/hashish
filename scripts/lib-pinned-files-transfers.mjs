// The Pi checkout supplies only reviewed, revision-pinned TypeScript.
// Capture the actual arguments and outputs of the two pure test suites.
// HTTP integration and native filesystem tests are separate.
import assert from 'node:assert/strict';
import {evaluate,save,source} from './lib-pinned-roam.mjs';
import {checkFilePanel} from './lib-pinned-file-panel.mjs';
import {checkFileOpen} from './lib-pinned-file-open.mjs';

const folder='plugins/files/';
export const pathRules=()=>evaluate(source('src/api/v1/shared/full-paths.ts'),{},
  '({appendedPath,fileUrlPath,fromHome,isFullPath,lastName,lastSeparator,normalPath,parentPath,'+
  'pathBelow,pathParts,pathSegments,resolvedPath,segmentsPath,FULL_PATH_PATTERN,PLACED_PATH_PATTERN})');

function pathExamples(paths,rows){
  const rules={TypedPath:new RegExp(paths.FULL_PATH_PATTERN),FolderPath:new RegExp(paths.PLACED_PATH_PATTERN)};
  function record(op,args,answer){
    const values=answer===undefined?[]:Array.isArray(answer)?answer:[String(answer)];
    rows.push({op,args,valid:answer!==undefined,values});
  }
  const traced={};
  for(const [op,fn] of Object.entries(paths)){
    if(typeof fn!=='function')continue;
    traced[op]=(...args)=>{
      const result=fn(...args);
      record(op,op==='segmentsPath'?args[0]:args.map(String),op==='pathParts'?result?.rules.system:result);
      return result;
    };
  }
  let ran=0;
  const test={assert,describe:(_,body)=>body(),it:(_,body)=>{++ran;body()}};
  evaluate(source('test/full-paths.test.ts'),{...traced,...test,...rules,
    checkValue:(schema,path)=>{
      const ok=schema.test(path);
      record(schema===rules.TypedPath?'typed':'placed',[path],ok);
      return ok?undefined:'invalid';
    }});
  assert.equal(ran,19);
  const MachineId=/^.{1,200}$/u, ConversationKey=/^[1-9][0-9]{0,19}$/;
  const {filesRoute,filesPaneRoute,fullPath}=evaluate(source(folder+'spot.ts'),{
    ...paths,MachineId,ConversationKey,checkValue:(pattern,text)=>pattern.test(text)?undefined:'invalid'
  },'({filesRoute,filesPaneRoute,fullPath})');
  const fields=(view,pane)=>{
    const spot=pane?view?.spot:view;
    return [view?.conversation??'',spot?.machine??'',spot?.path??''];
  };
  const wrap=(route,pane)=>({
    parse(segments){
      const result=route.parse(segments);
      record(pane?'pane.parse':'spot.parse',segments,result&&fields(result.value,pane));
      return result;
    },
    format(view){
      const result=route.format(view);
      record(pane?'pane.format':'spot.format',fields(view,pane),result);
      return result;
    }
  });
  evaluate(source(folder+'test/spot.test.ts'),{...test,Machine:{},
    ids:{thing:id=>id,conversation:key=>key},homePath:names=>'/-/'+names.join('/'),
    filesRoute:wrap(filesRoute,false),filesPaneRoute:wrap(filesPaneRoute,true),
    fullPath:(path,base)=>{
      const result=fullPath(path,base);
      record('tool',[path,base??''],result);
      return result;
    }});
  assert.equal(ran,30);
  const route=evaluate(source(folder+'own.ts').slice(source(folder+'own.ts').indexOf('function transferPath(')),
    paths,'transferPath');
  for(const path of ['/', 'C:\\', 'C:\\Users\\me', '\\\\server\\share\\データ\\文書 100%23%2f+ #.html',
      '/home/anna/my\\file:1','/review/100% done.txt','/review/literal%5Cpercent%25']){
    for(const method of ['download','upload','page']){
      record('address',[method,path],route('/x/pi.files/'+method,'room','docs',path));
    }
    const piece=filesRoute.format({machine:'docs',path}).map(x=>encodeURIComponent(x).replaceAll('%3A',':')).join('/');
    record('link',[path],'/w/room/-/~side/pi.files.pane/'+piece);
  }
}

async function landings(){
  const code=source(folder+'upload.ts');
  const rows=[];
  for(const fail of ['','cut','lost','flushFile','renameFile','flushDir','remove']){
    const reports=[],events=[];
    const land=evaluate(code.slice(code.indexOf('export async function land(')),{
      joined:(dir,name)=>dir+'/'+name,uuidv7:()=>'stage',BACKGROUND_CONTEXT:{},
      must:result=>{if(!result.ok)throw Error('operation')},
      reportError:message=>reports.push(message)
    },'land');
    const env={};
    for(const op of ['writeFile','appendFile','flushFile','renameFile','remove','flushDir']){
      env[op]=async()=>{events.push(op);return {ok:op!==fail}};
    }
    const lost={throwIfAborted(){if(fail==='lost')throw Error('lost')}};
    async function* body(){
      yield new Uint8Array([1,2]);
      if(fail==='cut'||fail==='remove')throw Error('cut');
      yield new Uint8Array([3]);
    }
    let committed=true;
    try {await land({env},{folder:'/review',path:'/review/a'},body(),lost,{})}
    catch(error){assert.match(error.message,/^(operation|cut|lost)$/);committed=false}
    assert.equal(committed,fail===''||fail==='flushDir');
    assert.equal(events.at(-1),committed?'flushDir':'remove');
    assert.equal(reports.length,Number(fail==='remove'||fail==='flushDir'));
    rows.push({fail,committed,warning:reports.length?(committed?'directorySync':'cleanup'):''});
  }
  return rows;
}

export async function checkFileTransfers(paths){
  checkFileOpen(paths);
  await checkFilePanel(paths);
  const cases={};
  for(const name of ['upload','attachments','transfer','spot','full-paths']){
    cases[name]=source((name==='full-paths'?'':folder)+'test/'+name+'.test.ts').split('\n')
      .flatMap((line,i)=>/^\s*it\(/.test(line)?[i+1]:[]);
  }
  assert.deepEqual(Object.values(cases).map(rows=>rows.length),[13,6,4,11,19]);
  const rows=[];
  pathExamples(paths,rows);
  const attachments=source(folder+'attachments.ts');
  const attach=evaluate(attachments.slice(attachments.indexOf('const NAME_BYTES'),attachments.indexOf('export async function uploadsFolderOn')),
    {},'attachedName');
  const prefix='a'.repeat(32);
  const names=['note.txt','a'.repeat(222),'文'.repeat(100)+'.png','🧪'.repeat(100)+'.tar.gz',
    '.'.padEnd(300,'b'),'x'.repeat(250)+'.'+'a'.repeat(126),'x'.repeat(250)+'.'+'a'.repeat(127),
    'a.'+'x'.repeat(300)].map(name=>({name,prefix,result:attach(name,prefix)}));
  const contract=source(folder+'contract.server.ts');
  const start=contract.indexOf('export function sameFolders(');
  const sameFolders=evaluate(contract.slice(start,contract.indexOf('\n}',start)+2),{},'sameFolders');
  const transfer=source(folder+'transfer.ts');
  const sameReach=evaluate(transfer.slice(transfer.indexOf('function sameReach('),transfer.indexOf('function valid(')),
    {sameFolders},'sameReach');
  const reach=[];
  for(const before of [true,false])for(const after of [true,false]){
    for(const current of [['/a','/b'],['/b','/a'],['/a'],[]]){
      const previous=['/a','/b'];
      const same=sameReach({kind:before?'use':'read',folders:previous},{kind:after?'use':'read',folders:current});
      reach.push({before,after,previous,current,same});
    }
  }
  const outcomes=await landings();
  save('internal/roomfiles/pi-transfers.json',{cases,rows,names,reach,outcomes});
  console.log('Pi Files transfers',53,'test locations,',rows.length,'path results,',names.length,'names,',
    reach.length,'reach comparisons,',outcomes.length,'landing outcomes');
}
