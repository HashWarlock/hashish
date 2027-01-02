// Execute all original control rollout callbacks and assertions at the
// pinned revision. Only the local host imports and built-in path change.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {cp,mkdir,mkdtemp,readFile,realpath,rm,writeFile} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {basename,join,resolve} from 'node:path';
import {evaluate,source,save} from './lib-pinned-roam.mjs';
import {checkControlReplays} from './lib-pinned-deployment-coverage.mjs';
import {builtins} from './lib-pinned-deployment-files.mjs';
import {openServer,Probe,ServerCommands,ServerRuntime,WorkerRunners,ControlPlugins,eventually} from './lib-pinned-deployment-host.mjs';

const root=await realpath(await mkdtemp(join(tmpdir(),'vroom-deployment-')));
const exe=process.env.HASHISH_DEPLOYMENT_DRIVER??join(root,process.platform==='win32'?'bridge.exe':'bridge');
const builtin=join(root,'pinned');
const script=source('plugins/control/test/plugins-e2e.test.ts');
const states=source('plugins/control/plugin-states.ts');
const support=source('test/support.ts');
const manifestOf=evaluate(support.slice(support.indexOf('export function manifestOf('),
  support.indexOf('/** The contract of a plugin `constantPlugin`')),{join,dirname:()=>assert.fail(),mkdir,writeFile},'manifestOf');
const failingPlugins=evaluate(states.slice(states.indexOf('export function failingPlugins('),states.indexOf('function stateIn(')),{},'failingPlugins');
const recording=evaluate(source('test/observer.ts'),{},'recording');
const suites=[],results=[];
let group,after,trace,launch;
try{
  if(!process.env.HASHISH_DEPLOYMENT_DRIVER)
    execFileSync(resolve('.tools/v',process.platform==='win32'?'v.exe':'v'),
      ['-cc','gcc','-cflags','-pipe','-o',exe,'hashish/internal/roomplugins/deployment_bridge_test.v'],{stdio:'inherit'});
  await builtins(builtin);
  evaluate(script.replace('fileURLToPath(new URL("../../", import.meta.url))','builtin'),{
    assert,cp,mkdir,mkdtemp,readFile,realpath,rm,writeFile,
    basename,join,tmpdir:()=>root,builtin,context:{},failingPlugins,manifestOf,recording,eventually,
    ServerCommands,ServerRuntime,WorkerRunners,ControlPlugins,Probe,PROBE:'probe',AGENTS_PROBE:'agents',
    describe:(title,fn)=>{group=title;fn()},it:(title,options,run)=>suites.push({group,title,run}),
    afterEach:cb=>{after=cb},machineOwner:async()=> 'owner',ids:{session:id=>id,pluginPath:path=>path},
    onlyBuiltIns:(...names)=>names,within:what=>what,async warmWorkers(){},
    async letIn(host,id,actor){assert.equal(actor,'owner');host.admit(id)},
    async pageHtml(page){await page.open()},
    async testServer(options){launch=await openServer({root,exe,builtin,trace},options);return launch},
    async until(member,done,what){
      for(let i=0;i<20;i++){
        await member.refresh();
        if(done(member.value))return member.value;
        await new Promise(resolve=>setTimeout(resolve,10));
      }
      assert.fail(what+' '+JSON.stringify(member.value).slice(0,240));
    }
  });
  assert.equal(suites.length,21);
  for(const {run,...label} of suites){
    trace={...label,starts:0,exits:0,restarts:0,reconnects:0,barriers:0,records:[],deliveries:[]};
    const timer=setTimeout(()=>{throw Error('Stalled deployment: '+label.title)},45000);
    try{
      await run();
      results.push(trace);
      if(process.env.HASHISH_DEPLOYMENT_LOG)console.log('PASS',results.length,label.title);
    }catch(error){
      console.error('Failed case',results.length+1,label.title);
      throw error;
    }finally{
      clearTimeout(timer);
      await after();
      await launch?.close();
    }
  }
  const sum=k=>results.reduce((n,r)=>n+r[k],0);
  assert.equal(sum('restarts'),2);
  assert.equal(sum('barriers'),3);
  assert.equal(sum('reconnects'),1);
  save('internal/roomplugins/testdata/pi-deployment.json',{cases:results});
  checkControlReplays();
  console.log('Passed',results.length,'pinned deployment cases,',results.flatMap(c=>c.records).length,
    'records,',sum('starts'),'worker starts,',sum('exits'),'explicit exits,',sum('restarts'),'V server replacements');
}finally{await rm(root,{recursive:true,force:true})}
