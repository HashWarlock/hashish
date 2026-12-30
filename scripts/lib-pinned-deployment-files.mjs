// Closed fixture inventory for plugins-e2e.test.ts. Build only the user
// fixtures written by that Git blob. Built-ins supply reviewed metadata
// and versioned bytes. No package install or arbitrary plugin import.
import assert from 'node:assert/strict';
import {execFileSync,spawn} from 'node:child_process';
import {once} from 'node:events';
import {createHash} from 'node:crypto';
import {createRequire} from 'node:module';
import {mkdir,readFile,writeFile,readdir,cp} from 'node:fs/promises';
import {dirname,join,basename} from 'node:path';
import {revision} from './lib-pinned-roam.mjs';
const {transform}=createRequire(new URL('../test/integration/package.json',import.meta.url))('esbuild');
const sha=bytes=>'sha256:'+createHash('sha256').update(bytes).digest('hex');

export async function builtins(root){
  const run=(args,input)=>execFileSync('git',['--no-replace-objects','-C',process.argv[2],...args],
    {input,maxBuffer:32*1024*1024,env:{...process.env,GIT_NO_LAZY_FETCH:'1'}});
  const prefix='apps/roam/plugins/';
  const selected=run(['ls-tree','-r','--name-only',revision,prefix]).toString().split('\n')
    .filter(path=>/^apps\/roam\/plugins\/[a-z0-9-]+\/(plugin\.json|README\.md|(worker|server|web)\.tsx?)$/.test(path));
  const bytes=run(['cat-file','--batch'],Buffer.from(selected.map(file=>revision+':'+file+'\n').join('')));
  let at=0;
  for(const file of selected){
    const end=bytes.indexOf(10,at);
    const [,type,length]=bytes.subarray(at,end).toString().split(' ');
    assert.equal(type,'blob');
    at=end+1;
    const dest=join(root,file.slice(prefix.length));
    await mkdir(dirname(dest),{recursive:true});
    await writeFile(dest,bytes.subarray(at,at+Number(length)));
    at+=Number(length)+1;
  }
  assert.equal(at,bytes.length);
  assert.equal(selected.filter(file=>file.endsWith('/plugin.json')).length,44);
}

// These process probes execute only fixed test operations. A fixture can
// request a conditional setup failure based on the real child PID.
const probe=`
process.on('message',({kind,allowed})=>{
 const rejected=allowed && !allowed.includes(process.pid);
 let problem='';
 if(kind==='throws')problem='setup threw';
 if(kind==='refuses')problem='refused by '+process.pid;
 if(kind==='conditional' && rejected)problem='resource unavailable';
 if(kind==='declines' && rejected)problem='new process declines';
 process.send({problem});
});
`;
export function startProcess(){
  const child=spawn(process.execPath,['-e',probe],{stdio:['ignore','ignore','inherit','ipc'],env:{}});
  const done=once(child,'exit');
  return {pid:child.pid,async setup(job){
    const message=once(child,'message',{signal:AbortSignal.timeout(5000)});
    child.send(job);
    const [{problem}]=await message;
    return problem;
  },async stop(crash){
    if(crash)child.kill('SIGKILL');else child.disconnect();
    await done;
  }};
}

export async function files(data,builtin,options,workers,trace){
  const assets=new Map(),built=new Map(),prepared=new Map();
  const userRoot=join(data,'plugins'),catalog=join(data,'builtin');
  const names=options.leaveOut?['control','runner','harness']:(await readdir(builtin)).sort();
  const edited=new Map((options.shipped??[]).map(dir=>[basename(dir),dir]));
  await mkdir(userRoot,{recursive:true});
  await mkdir(catalog,{recursive:true});
  for(const name of names){
    if(!edited.has(name))await cp(join(builtin,name),join(catalog,name),{recursive:true});
  }
  async function scan(){
    const plugins=[],problems=[];
    for(const [root,base] of [[catalog,true],[userRoot,false]]){
      for(const name of (base?names:(await readdir(root)).sort())){
        const folder=base?(edited.get(name)??join(root,name)):join(root,name);
        const single=/\.(web|server|worker)\.tsx?$/.test(name);
        const plugin=single?name.split('.')[0]:name;
        const input={plugin,root,base,approved:true,single,manifest:'',facets:{}};
        if(!single){
          const entries=(await readdir(folder)).sort();
          for(const file of entries){
            if(file==='plugin.json')input.manifest=await readFile(join(folder,file),'utf8');
            if(!/^(server|web|worker)\.tsx?$/.test(file))continue;
            const body=await readFile(join(folder,file),'utf8'),digest=sha(body);
            assets.set(file.split('.')[0]+digest,{body,file});
            input.facets[file.split('.')[0]]=digest;
          }
          if(!Object.keys(input.facets).length){problems.push(folder);continue}
        }
        plugins.push(input);
      }
    }
    return {plugins,problems};
  }
  async function compile(asset){
    const {file,body}=asset;
    try{await transform(body,{loader:file.endsWith('tsx')?'tsx':'ts',sourcefile:file,logLevel:'silent'})}
    catch(error){
      const first=error.errors[0],where=first.location;
      return {error:file+':'+where.line+':'+(where.column+1)+': '+first.text};
    }
    if(body.includes('throw new Error("setup threw")'))return {kind:'throws'};
    if(body.includes('refused by ${process.pid}'))return {kind:'refuses'};
    const conditional=/process\.pid !== (\d+)/.exec(body);
    if(conditional)return {kind:'conditional',allowed:[Number(conditional[1])]};
    const declines=/!(\[[0-9,]+\])\.includes\(process\.pid\)/.exec(body);
    if(declines)return {kind:'declines',allowed:JSON.parse(declines[1])};
    return {kind:'ok'};
  }
  async function mount(request){
    const {kind,session,load,remove}=request;
    assert.ok(request.grant===1 && request.term>=1);
    const failures=[];
    for(const {plugin,digest,dir} of load){
      const asset=assets.get(kind+digest);
      assert.ok(asset && sha(asset.body)===digest);
      assert.ok(asset.file.startsWith(kind+'.'));
      // Built-in dependencies are represented by their pinned file digests.
      if(dir.startsWith('builtin/')){built.set(kind+':'+plugin,digest);continue}
      if(!prepared.has(digest))prepared.set(digest,await compile(asset));
      const setup=prepared.get(digest);
      const problem=setup.error??(kind==='worker'?await workers.get(session).runner.setup(setup)
        :setup.kind==='throws'?'setup threw':'');
      if(problem)failures.push({plugin,lines:[problem]});
    }
    trace.deliveries.push({kind,session,load:load.map(x=>x.plugin),remove,failed:failures.map(f=>f.plugin)});
    return {failed:failures};
  }
  return {scan,mount,names,built};
}
