// Pi's original assertions drive both backends. The V adapter maps private
// mount paths and review handles. No source or host path enters a fixture.
import assert from 'node:assert/strict';
import {execFileSync,spawnSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {mkdir,mkdtemp,realpath,rm,writeFile} from 'node:fs/promises';
import {stripTypeScriptTypes} from 'node:module';
import {tmpdir} from 'node:os';
import {dirname,join,resolve} from 'node:path';
import {fileURLToPath} from 'node:url';
import {git,gitEnv} from '../test/integration/git-review-fixture.mjs';
import {translationReference} from './vroom-translations-reference.mjs';

function run(ts,bindings,result='undefined'){
  const js=stripTypeScriptTypes(ts.replace(/^import .*$/gm,'').replace(/^export /gm,''));
  assert.doesNotMatch(js,/\bimport\s*[(.'"]|^\s*import\s/m);
  return Function(...Object.keys(bindings),'"use strict";\n'+js+'\nreturn '+result+';')(...Object.values(bindings));
}

function suite(){
  const tests=[],setup=[],cleanup=[];
  const hooks={
    describe:(_,body)=>body(),before:fn=>setup.push(fn),after:fn=>cleanup.push(fn),
    it:(name,fn)=>tests.push({name,fn}),
  };
  return {hooks,async execute(n){
    assert.equal(tests.length,n);
    try{
      for(const fn of setup)await fn();
      for(const {fn} of tests)await fn();
    }finally{
      for(const fn of cleanup)await fn();
    }
  }};
}

// Each test mount gets a project child. Only that child can be resolved
// through the V review grant. An outside directory has no Git repository.
async function exercise(code,env,backend,bounds){
  const mounts=new Set();
  const tests=suite();
  async function make(prefix){
    assert.ok(prefix.startsWith(join(tmpdir(),'pi-roam-')));
    const parent=await realpath(await mkdtemp(prefix));
    const root=join(parent,'project');
    mounts.add(root);
    await mkdir(root);
    return root;
  }
  async function dispose(path){
    assert.ok(mounts.delete(path));
    await rm(dirname(path),{recursive:true,force:true});
  }
  const exec=(command,args,{cwd})=>{
    assert.equal(command,'git');
    assert.ok(mounts.has(cwd));
    assert.ok(['init','add','commit','switch','rev-parse'].includes(args[0]));
    return execFileSync(git,args,{cwd,encoding:'utf8',env:gitEnv,timeout:20000});
  };
  run(code,{...tests.hooks,assert,tmpdir,join,mkdir,realpath,writeFile,mkdtemp:make,rm:dispose,
    execFileSync:exec,context:{},NodeExecutionEnv:class{constructor(){return env}},
    GIT_BACKEND:backend,WORKING:'working',NEW_FOLDER_FILES:bounds.NEW_FOLDER_FILES});
  try{await tests.execute(7)}
  finally{for(const root of mounts)await dispose(root)}
}

function nativeBackend(program){
  const requests={stack:0,files:0,patch:0,outside:0,refused:0};
  function request(root,q){
    const result=spawnSync(program,[dirname(root),git,JSON.stringify(q)],{
      encoding:'utf8',timeout:60000,maxBuffer:4*1024*1024,env:gitEnv});
    if(result.error)throw result.error;
    if(result.status===2){
      assert.equal(result.stderr.trim(),'Review unavailable');
      assert.equal(result.stdout,'');
      return;
    }
    assert.equal(result.status,0,result.stderr);
    requests[q.op]++;
    return JSON.parse(result.stdout);
  }
  const stack=root=>request(root,{op:'stack'});
  return {requests,backend:{
    async root(_,root){
      const view=stack(root);
      if(view===undefined){requests.outside++;return undefined}
      assert.equal(view.root,'/project');
      return root;
    },
    async stack(_,root){return stack(root)},
    async files(_,root,range,folder=''){
      const q={op:'files',review:stack(root).review,...range,folder};
      const files=request(root,q);
      if(files===undefined){
        requests.refused++;
        // The V boundary intentionally returns one non-disclosing error.
        throw Error('no revision');
      }
      return files;
    },
    async patch(_,root,range,file,full){
      return request(root,{op:'patch',review:stack(root).review,...range,path:file.path,full});
    },
  }};
}

export async function withReviewer(work){
  if(process.env.VROOM_REVIEWER)return work(resolve(process.env.VROOM_REVIEWER));
  const root=fileURLToPath(new URL('../',import.meta.url));
  const temp=await mkdtemp(join(tmpdir(),'vroom-git-check-'));
  try{
    const name=process.platform==='win32'?'git-review.exe':'git-review';
    const target=join(temp,name);
    const compiler=process.env.VEXE||join(root,'.tools','v',process.platform==='win32'?'v.exe':'v');
    execFileSync(compiler,['-cc','gcc','-o',target,'test/integration/git_review'],{cwd:root,timeout:240000});
    return await work(target);
  }finally{await rm(temp,{recursive:true,force:true})}
}

export async function gitSuites({object,revision,tree,read,parts,deps,backend,bounds,env,mode}){
  const code=read('git/test/backend.test');
  await exercise(code,env,backend,bounds);
  const calls=await withReviewer(async program=>{
    const native=nativeBackend(program);
    await exercise(code,env,native.backend,bounds);
    return native.requests;
  });
  assert.equal(calls.files,7);
  assert.equal(calls.patch,3);
  assert.equal(calls.refused,2);
  assert.equal(calls.outside,1);

  const parse=suite(),observations=[];
  const names=['logRevisions','nameStatus','numStats','changedFiles'];
  const functions=Function('epochOf','"use strict";\n'+parts[0]+'\nreturn {'+names.join(',')+'};')(deps.epochOf);
  const wrappers=Object.fromEntries(names.map(op=>[op,(...args)=>{
    const value=functions[op](...args);
    observations.push({op,input:args[0],output:value instanceof Map?Object.fromEntries(value):value});
    return value;
  }]));
  run(read('git/test/git-parse.test'),{assert,...parse.hooks,...wrappers});
  await parse.execute(4);
  assert.equal(observations.length,5);

  const messagesSuite=suite();
  const {projects}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
  const pi=await translationReference(object,revision,projects);
  const plugin=namespace=>({messages:catalogs=>pi.defineMessages(namespace,catalogs)});
  const gitPlugin=run(read('git/plugin'),{plugin},'gitPlugin');
  const messages=run(read('git/messages'),{gitPlugin},'messages');
  const checkCatalog=run(object('cat-file','blob',tree+'/test/things/catalog.ts'),{assert,plugin},'checkCatalog');
  run(read('git/test/messages.test'),{...messagesSuite.hooks,checkCatalog,messages});
  await messagesSuite.execute(1);
  const labels={failed:messages('failed','{words}'),badRevision:messages('badRevision')};
  const result=JSON.stringify({revision,calls,observations,labels},null,2)+'\n';
  const file=new URL('../hashish/internal/roomgit/testdata/pi-git-suites.json',import.meta.url);
  if(mode==='--write')writeFileSync(file,result);
  else assert.equal(readFileSync(file,'utf8'),result);
  console.log('Git suites | 7 backend tests against Pi and V, 4 parser tests and 1 catalog test',calls);
}
