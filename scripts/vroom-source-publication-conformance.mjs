// The original five pi.control sources-e2e callbacks, first over Pi's
// source controller and plans, then over a V product publication host.
// Git commits and folders are real and isolated. Neither host imports the
// plugins. The test adapter supplies only the approved copies and context.
import assert from 'node:assert/strict';
import {execFileSync,spawn} from 'node:child_process';
import {once} from 'node:events';
import {mkdir,mkdtemp,readFile,realpath,rm,writeFile} from 'node:fs/promises';
import {devNull,tmpdir} from 'node:os';
import {basename,dirname,join,relative,resolve,sep} from 'node:path';
import {createInterface} from 'node:readline';
import {source,evaluate,save} from './lib-pinned-roam.mjs';
import {suite} from './lib-pinned-failures.mjs';
import {context,file,ServerCommands,ControlPlugins} from './lib-pinned-source-control.mjs';
import {creationCases} from './lib-pinned-creation.mjs';
import {referenceHost} from './lib-pinned-publication.mjs';

const scratch=await mkdtemp(join(tmpdir(),'vroom-publication-'));
const exe=process.env.HASHISH_PUBLICATION_DRIVER??join(scratch,'publish');
const commands=['plugin-install','plugin-remove','plugin-update','plugin-retry','plugin-look-up',
  'plugin-cancel','plugin-check-updates','plugin-sources'];
const env={...process.env,HOME:scratch,GIT_CONFIG_GLOBAL:devNull,GIT_CONFIG_NOSYSTEM:'1',
  GIT_ALLOW_PROTOCOL:'file',GIT_TERMINAL_PROMPT:'0',GIT_CONFIG_COUNT:'0',GIT_NO_REPLACE_OBJECTS:'1'};
for(const key of ['GIT_DIR','GIT_WORK_TREE','GIT_INDEX_FILE','GIT_CONFIG_PARAMETERS','GIT_COMMON_DIR',
  'GIT_OBJECT_DIRECTORY','GIT_ALTERNATE_OBJECT_DIRECTORIES','GIT_TEMPLATE_DIR'])delete env[key];
const git=(cmd,args,opts)=>{
  assert.equal(cmd,'git');
  return execFileSync(cmd,args,{...opts,env});
};
const helpers=evaluate(source('test/plugin-sources/sources-server.ts'),
  {assert,context,execFileSync:git,mkdir,mkdtemp,realpath,rm,writeFile,dirname,join,tmpdir},
  '{folders,gitRepository,plugin}');
async function vHost(root){
  const child=spawn(exe,[],{stdio:['pipe','pipe','inherit'],env:{
    ...process.env,HASHISH_PUBLICATION_TEST:'1',HASHISH_PUBLICATION_ROOT:root}});
  const stopped=once(child,'exit');
  const lines=createInterface({input:child.stdout})[Symbol.asyncIterator]();
  async function read(){
    let timeout;
    try{
      const item=await Promise.race([lines.next(),new Promise((_,fail)=>{
        timeout=setTimeout(()=>fail(Error('Publication service did not reply')),20000);
      })]);
      assert.equal(item.done,false,'Publication service closed');
      const result=JSON.parse(item.value);
      if(result.error)throw Error(result.error);
      return result;
    }finally{clearTimeout(timeout)}
  }
  const send=async msg=>{child.stdin.write(JSON.stringify(msg)+'\n');return read()};
  assert.deepEqual(await read(),{ready:true});
  return {
    approve:(request,{folder,artifact})=>send({op:'approve',request,folder,artifact:artifact?JSON.stringify(artifact):''}),
    create:(roots,args)=>send({op:'create',protected:roots,args}),
    run:(name,args)=>send({op:'call',name,args}),
    inventory:async()=> (await send({op:'status'})).enabled,
    async close(){
      child.stdin.end();
      const [code]=await stopped;
      assert.equal(code,0);
    }
  };
}

function observation(name,a){
  if(Array.isArray(a))return {name,updates:a.filter(r=>r.update).map(r=>r.update.result.kind)};
  const record={name,kind:a.kind};
  if(a.kind==='ready'){
    record.offered=a.offered;
    record.plugins=a.plugins.map(p=>p.name);
    record.requires=a.plugins.flatMap(p=>p.requires.map(r=>[r.name,r.state]));
  }
  if(a.kind==='installed'){
    record.plugins=a.plugins;
    record.outcome=a.outcome.kind;
    record.switched=a.switched?.kind??null;
  }
  if(a.kind==='changed')record.outcomes=a.sources.map(r=>r.outcome.kind);
  if('failed' in a)record.failed=a.failed;
  return record;
}

async function replay(target){
  let root,server,step,cleanup;
  const cases=[],packages=new Map(),tests=suite();
  async function approve(request,folder,artifact){
    const selected={folder:relative(root,folder).split(sep).join('/'),artifact};
    assert.ok(selected.folder&&!selected.folder.startsWith('..'));
    packages.set(request,selected);
    await server.approve?.(request,selected);
  }
  async function writeLocal(path,text){
    await writeFile(path,text);
    if(basename(path)==='plugin.json')await approve('dir:'+dirname(path),dirname(path));
  }
  async function localRepository(name,files,temp){
    const dirs=[];
    const remote=await helpers.gitRepository(name,files,async()=>{
      const path=await temp();dirs.push(path);return path;
    });
    const sync=async()=>{
      // Materialize the exact bytes of the fixture's bare Git head.
      const opt={cwd:join(dirs[1],name),encoding:'utf8',timeout:30000};
      const commit=git('git',['rev-parse','refs/heads/main'],opt).trim();
      assert.equal(commit,remote.head());
      const dest=join(root,'copies',name,commit);
      await mkdir(dest,{recursive:true});
      await writeFile(join(dest,'plugin.json'),git('git',['show',commit+':plugin.json'],opt));
      const url='https://'+remote.source.slice(4);
      await approve('git:'+url,dest,{kind:'git',url,commit,ref:{kind:'head'}});
    };
    await sync();
    return {...remote,async commit(more){await remote.commit(more);await sync()}};
  }
  const testServer=async()=>{
    packages.clear();
    root=await mkdtemp(join(scratch,'product-'));
    server=target==='pi'?await referenceHost(root,packages):await vHost(root);
    const invoke=async(name,args)=>{
      const result=await server.run(name,args);
      step.calls.push(observation(name,result));
      return result;
    };
    const ownerClient=Object.fromEntries(['lookUp','install','switch','checkUpdates','update']
      .map(name=>[name,args=>invoke(name,args)]));
    return {dataDir:join(root,'data'),async client(){return {get:k=>{
      assert.equal(k,ControlPlugins);return ownerClient;
    }}},host:{async registry(k){
      assert.equal(k,ServerCommands);
      return {value:new Map(commands.map(name=>[name,{run:(_,args)=>invoke(name,args)}]))};
    }},async close(){
      try{step.enabled=await server.inventory()}
      finally{await server.close();server=undefined}
    }};
  };
  evaluate(file('test/sources-e2e.test'),{...tests.scope,context,ControlPlugins,ServerCommands,
    after:f=>{cleanup=f},mkdir,writeFile:writeLocal,join,ids:{plugin:x=>x},owner:async()=>({owner:true}),
    testServer,onlyBuiltIns:()=>[],folders:helpers.folders,gitRepository:localRepository,plugin:helpers.plugin});
  try{
    await tests.execute(meta=>{step={...meta,calls:[]}},()=>cases.push(step));
    assert.equal(cases.length,5);
    console.log(target,cases.length,'source publication callbacks passed');
    return cases;
  }catch(error){console.error(target,step?.title);throw error}
  finally{try{await server?.close()}finally{await cleanup()}}
}
try{
  const pi=await replay('pi');
  if(!process.env.HASHISH_PUBLICATION_DRIVER){
    execFileSync(resolve('.tools/v',process.platform==='win32'?'v.exe':'v'),
      ['-cc','gcc','-cflags','-pipe','-o',exe,'hashish/internal/roomplugins/publication_bridge_test.v'],{stdio:'inherit'});
  }
  const v=await replay('v');
  assert.deepEqual(v,pi);
  const creation=await creationCases(scratch,vHost);
  save('internal/roomplugins/testdata/pi-source-publication.json',{cases:pi});
  save('internal/roomplugins/testdata/pi-plugin-creation.json',{cases:creation});
  console.log('Matched',pi.flatMap(c=>c.calls).length,'operations and',pi.length,'inventories');
}finally{await rm(scratch,{recursive:true,force:true})}
