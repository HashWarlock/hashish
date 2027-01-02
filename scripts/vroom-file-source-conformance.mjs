// Run the pinned Files source and its own test bodies. Only machine I/O,
// translated error envelopes, the page context and icons are stand-ins.
import assert from 'node:assert/strict';
import {evaluate,save,source} from './lib-pinned-roam.mjs';
import {pathRules} from './lib-pinned-files-transfers.mjs';

const paths=pathRules();
const open=evaluate(source('plugins/files/file-open.ts'),paths,
  '({fileKey,filePath,isPathQuery,pathLabel,pathStep,stepLabel})');
const {byRank}=evaluate(source('plugins/mentions/rank.ts'),{},'({byRank})');
const messages={message:key=>({namespace:'files',key})};
function invalid(_field,detail,{message}) {
  return Object.assign(new Error(detail),{localized:message});
}
const {fileSearch,namesNothing}=evaluate(source('plugins/files/file-source.ts'),{
  ...open,messages,messageOf:error=>error.localized,DescriptionIcon:'file',FolderIcon:'directory',
},'({fileSearch,namesNothing})');
const tests=[],cases=[],rows=[];
const context=Object.freeze({});

function trace(files,machine,scope,home,action) {
  return async (query,ctx)=>{
    assert.equal(ctx,context);
    const row={machine,home,folder:scope.working??scope.folder??'',other:scope.kind==='other',
      hint:scope.hint??'',action,query,op:'skip',under:'',term:'',placed:'',hits:[],outcome:'ok',items:[]};
    rows.push(row);
    const call=op=>async (args,requestContext)=>{
      assert.equal(row.op,'skip');
      assert.equal(requestContext,context);
      row.op=op;
      row.under=args.folder;
      row.term=args.query??args.prefix;
      try {
        const page=await files[op](args,requestContext);
        row.placed=page.folder??row.under;
        row.hits=(page.files??page.entries).map(h=>({
          path:h.path??h.name,kind:h.kind,score:h.score??0,placed:h.placed??'',
        }));
        return page;
      } catch(error) {
        row.outcome=namesNothing(error)?'absent':'failed';
        throw error;
      }
    };
    const items=await fileSearch({search:call('search'),complete:call('complete')},
      machine,scope,home,action)(query,ctx);
    row.items=items.map(({key,subject,label,typed,icon,score,hint,continueWith})=>({
      key,machine:subject.machine,path:subject.path,label,typed:typed??'',kind:icon,score,
      hint:hint??'',continuation:continueWith??'',
    }));
    return items;
  };
}

evaluate(source('plugins/files/test/file-source.test.ts'),{
  assert,describe:(_name,fn)=>fn(),it:(name,fn)=>tests.push({name,fn}),
  context,invalid,ids:{folder:x=>x},messages,byRank,fileSearch:trace,
});
assert.equal(tests.length,6);
for(const {name,fn} of tests) {
  const start=rows.length;
  await fn();
  cases.push({name,start,count:rows.length-start});
}
const original=rows.length;
assert.equal(original,14);
const ranked=rows.slice(0,2).flatMap(r=>r.items).sort(byRank).map(r=>r.key);

// Exercise a folder reached by an alias, a resolved target, a prefix,
// delimiters that end the mention and a refusal from a different owner.
const base={kind:'base',working:'/work'};
const run=(files,q)=>trace(files,'machine-1',base,'/home/me','Mention this folder')(q,context);
await run({complete:async()=>({folder:'/work/actual',entries:[
  {name:'apple',kind:'file',placed:'/work/target'},
  {name:'apps',kind:'directory'},{name:'a,b',kind:'directory'},
]})},'alias/a');
await run({search:async()=>({files:['docs','My Notes','a:b','a!b','a"b','a;b','a?b','a\u00a0b']
  .map((path,i)=>({path,kind:'directory',score:100-i}))})},'a');
for(const namespace of ['files','another']) {
  const lookup=run({complete:async()=>{throw invalid('args','not a folder',
    {message:{namespace,key:'notFolder'}})}},'./file/');
  if(namespace==='files') assert.deepEqual(await lookup,[]);
  else await assert.rejects(lookup,/not a folder/);
}
assert.equal(rows.filter(r=>r.op==='skip').length,4);
save('internal/roomfiles/pi-source.json',{cases,ranked,rows});
console.log('Pi Files source',tests.length,'tests,',original,'queries,',rows.length-original,
  'supplemental queries,',rows.reduce((n,r)=>n+r.items.length,0),'items');
