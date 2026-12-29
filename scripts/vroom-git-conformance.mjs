// Exercise Pi's pinned Git backend and actual hardened Git runner on
// ephemeral repositories. The environment adapter only supplies local I/O.
import {gitSuites} from './vroom-git-suites.mjs';
import assert from 'node:assert/strict';
import {execFileSync,spawnSync} from 'node:child_process';
import {readFileSync,statSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';
import {join} from 'node:path';
import {git,gitEnv,scenarios} from '../test/integration/git-review-fixture.mjs';

const [repo,mode]=process.argv.slice(2);
assert.ok(repo && process.argv.length===4 && ['--write','--check'].includes(mode));
const revision='24110871cb139a4a4cfb77fcec32cc6ceb147708';
const tree=revision+':apps/roam';
const object=(...args)=>execFileSync(git,['--no-replace-objects','-C',repo,...args],{
  encoding:'utf8',env:{...gitEnv,GIT_NO_LAZY_FETCH:'1'},
});
assert.equal(object('rev-parse','--verify',tree).trim(),'09930b9dc08cb858b6890b412fc852a84f9ed35b');
const read=name=>object('cat-file','blob',tree+'/plugins/'+name+'.ts');
const contract=read('vcs/contract');
const bounds=Object.fromEntries(['STACK_MAX','FILES_MAX','PATCH_MAX','NEW_FOLDER_FILES'].map(name=>{
  const formula=contract.match(new RegExp('export const '+name+' = ([0-9 *]+);'))[1];
  return [name,formula.split('*').reduce((n,part)=>n*Number(part),1)];
}));
assert.deepEqual(bounds,{STACK_MAX:200,FILES_MAX:3000,PATCH_MAX:1048576,NEW_FOLDER_FILES:100});
const parts=['git-parse','git-run','new-folders','backend'].map(name=>{
  const js=stripTypeScriptTypes(read('git/'+name),{mode:'strip'})
    .replace(/^import \{[^}]*\} from "[^"]+";/gm,'').replace(/^export /gm,'');
  assert.doesNotMatch(js,/\bimport\s*[(.'"]|^\s*(?:import|export)\b/m);
  return js;
});
const deps={...bounds,epochNow:()=>0,epochOf:n=>n,appendedPath:join,
  placedFolder:async (_,value)=>({ok:true,value}),
  invalid:(_,message)=>Error(message),messages:{message:()=>''},
  // The synchronous child has exited before onOutput. Pi still truncates
  // status to its one-character dirty indicator.
  withCancel:context=>({context,cancel:()=>{}})};
const backend=new Function(...Object.keys(deps),'"use strict";\n'+parts.join('\n')+
  '\nreturn GIT_BACKEND;')(...Object.values(deps));
const env={
  async exec(argv,options,ctx){
    assert.equal(argv[0],'git');
    const result=spawnSync(git,argv.slice(1),{cwd:options.cwd,env:{...gitEnv,...options.env},
      timeout:options.timeout,encoding:'utf8',maxBuffer:8388608});
    if(result.error) throw result.error;
    for(const stream of ['stdout','stderr']) options.onOutput(result[stream],ctx,{stream});
    return {ok:true,value:{exitCode:result.status}};
  },
  async fileInfo(path){return {ok:true,value:{kind:'file',size:statSync(path).size}}},
  async readTextFile(path){return {ok:true,value:readFileSync(path,'utf8')}},
};
const rows=await scenarios(async ({root},q)=>{
  const range={from:q.from,to:q.to};
  if(q.op==='stack'){
    assert.equal(await backend.root(env,root,{}),root);
    return backend.stack(env,root,{});
  }
  if(q.op==='files') return backend.files(env,root,range,q.folder||undefined,{});
  const {files}=await backend.files(env,root,range,undefined,{});
  const file=files.find(f=>f.path===q.path);
  assert.ok(file);
  return backend.patch(env,root,range,file,q.full,{});
});
const summary=Object.fromEntries(['stack','files','patch'].map(op=>[op,rows.filter(r=>r.request.op===op).length]));
const target=new URL('../hashish/internal/roomgit/testdata/pi-git.json',import.meta.url);
const content=JSON.stringify({revision,rows},null,2)+'\n';
if(mode==='--write') writeFileSync(target,content);
else assert.deepEqual(JSON.parse(readFileSync(target,'utf8')),JSON.parse(content));
console.log('Pinned Pi Git backend',JSON.stringify(summary));

// Keep the original assertions and record the actual decisions at each
// helper boundary. Only the ordered path and status affect folder grouping.
const folderFunctions=Function('NEW_FOLDER_FILES','"use strict";\n'+parts[2]+
  '\nreturn {newFolderCandidates,grouped,innermostOf,underAny};')(bounds.NEW_FOLDER_FILES);
const folderTests=stripTypeScriptTypes(read('git/test/new-folders.test'))
  .replace(/^import .*;$/gm,'');
assert.doesNotMatch(folderTests,/\bimport\s*[(.'"]|^\s*(?:import|export)\b/m);
const list=map=>[...map].map(([path,files])=>({path,files}));
const cases=[];
let current;
function record(kind,files) {
  const added=[],touched=[];
  for(const file of files) (file.status==='added'?added:touched).push(file.path);
  return {kind,added,touched};
}
const helpers={
  assert,NEW_FOLDER_FILES:bounds.NEW_FOLDER_FILES,
  describe:(_,body)=>body(),
  it:(title,body)=>{
    current={title,steps:[]};
    assert.equal(body(),undefined);
    assert.ok(current.steps.length);
    cases.push(current);
  },
  newFolderCandidates(files,within) {
    const levels=folderFunctions.newFolderCandidates(files,within);
    current.steps.push({...record('candidates',files),within:within??'',levels:levels.map(list)});
    return levels;
  },
  grouped(files,selected) {
    const result=folderFunctions.grouped(files,selected);
    current.steps.push({...record('grouped',files),selected:list(selected),
      kept:result.files.map(f=>f.path),folders:result.folders});
    return result;
  },
  innermostOf(selected,levels) {
    const result=folderFunctions.innermostOf(selected,levels);
    current.steps.push({kind:'innermost',selected:list(selected),folders:list(result)});
    return result;
  },
  underAny(path,folders) {
    const under=folderFunctions.underAny(path,folders);
    current.steps.push({kind:'under',path,parents:[...folders.keys()],under});
    return under;
  },
};
Function(...Object.keys(helpers),'"use strict";\n'+folderTests)(...Object.values(helpers));
assert.equal(cases.length,6);
const steps=cases.flatMap(c=>c.steps);
assert.equal(steps.length,9);
const groupTarget=new URL('../hashish/internal/roomgit/testdata/pi-folders.json',import.meta.url);
const groupContent='{\n  "revision": "'+revision+'",\n  "cases": [\n'+
  cases.map(c=>'    '+JSON.stringify(c)).join(',\n')+'\n  ]\n}\n';
if(mode==='--write')writeFileSync(groupTarget,groupContent);
else assert.equal(readFileSync(groupTarget,'utf8'),groupContent);
console.log('Pinned Pi Git folders',cases.length,'original cases and',steps.length,'observations');

await gitSuites({object,revision,tree,read,parts,deps,backend,bounds,env,mode});
