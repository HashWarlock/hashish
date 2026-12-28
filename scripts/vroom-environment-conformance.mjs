// Node 24. Read the exact test and environment modules by Git object ID.
// Run commands only inside disposable directories with a minimal child env.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {mkdtemp,rm} from 'node:fs/promises';
import {readFileSync,writeFileSync} from 'node:fs';
import {registerHooks,stripTypeScriptTypes} from 'node:module';
import {join} from 'node:path';
import {tmpdir} from 'node:os';

const [repo,mode]=process.argv.slice(2);
assert.ok(repo&&process.argv.length===4&&['--write','--check'].includes(mode));
const {revision,projects}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.equal(revision,'24110871cb139a4a4cfb77fcec32cc6ceb147708');
const git=(...args)=>execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'},
});
for (const name of ['packages/chord','packages/durable','apps/roam'])
  assert.equal(git('rev-parse','--verify',revision+':'+name).trim(),projects[name].tree);
const sources=new Map();
for (const name of [
  'chord/src/context/index','durable/src/testing/env-conformance',
  ...['index','node','node-watch','decode','line-scan'].map(n=>'durable/src/env/'+n),
  ...['index','memory','metrics','noop'].map(n=>'telemetry/src/'+n),
]) sources.set('pinned:/'+name+'.ts',git('cat-file','blob',revision+':packages/'+name+'.ts'));
const allow=new Set(['node:child_process','node:crypto','node:fs','node:fs/promises','node:os','node:path','node:url']);
const hooks=registerHooks({
  resolve(spec,{parentURL}) {
    if (allow.has(spec)) return {url:spec,shortCircuit:true};
    const url=spec==='@earendil-works/chord/context'?'pinned:/chord/src/context/index.ts':
      spec==='@earendil-works/pi-telemetry'?'pinned:/telemetry/src/index.ts':new URL(spec,parentURL).href;
    assert.ok(sources.has(url),'Unexpected reference dependency '+url);
    return {url,shortCircuit:true};
  },
  load(url){
    if (allow.has(url)) return {format:'builtin',shortCircuit:true};
    return {format:'module',source:stripTypeScriptTypes(sources.get(url)),shortCircuit:true};
  },
});
const {createEnvConformance}=await import('pinned:/durable/src/testing/env-conformance.ts');
const {NodeExecutionEnv}=await import('pinned:/durable/src/env/node.ts');
const {BACKGROUND_CONTEXT}=await import('pinned:/chord/src/context/index.ts');
hooks.deregister();

const shell=process.platform==='win32'?join(process.env.ProgramFiles??'C:\\Program Files','Git','bin','bash.exe'):'/bin/sh';
const assertions={...assert,deepEqual:assert.deepStrictEqual,partialDeepEqual:assert.partialDeepStrictEqual};
const options={assertions,shell:[shell,'-c'],symlinks:process.platform!=='win32'};
const titles=opts=>createEnvConformance({...options,...opts}).map(t=>t.name);
const cases=titles({symlinks:true,listFiles:true});
const standard=titles({symlinks:true,listFiles:false});
assert.deepEqual([standard.length,cases.length],[24,29]);
const machine=git('cat-file','blob',revision+':apps/roam/plugins/environments/test/e2e.test.ts');
const references=[...machine.matchAll(/\bit\("([^"]+)"/g)].map(m=>m[1]);
assert.equal(references.length,7);
const fixture=new URL('../hashish/internal/roomenv/testdata/pi-environment.json',import.meta.url);
const data={revision,standard,additional:cases.filter(t=>!standard.includes(t)),machineReferences:references};
if (mode==='--write') writeFileSync(fixture,JSON.stringify(data,null,2)+'\n');
else assert.deepEqual(JSON.parse(readFileSync(fixture)),data);
console.log('Matched 24 environment tests, five additional listing cases and seven machine references');

// Exercise Pi's actual local-machine selector with a replaceable in-memory
// entry. No daemon, uploads, HTTP request or provider is involved.
const source=git('cat-file','blob',revision+':apps/roam/plugins/environments/worker.ts');
const from=source.indexOf('function machinePart('),end=source.indexOf('function envsByKind(');
assert.ok(from>0&&end>from);
const part=stripTypeScriptTypes(source.slice(from,end));
assert.doesNotMatch(part,/\bimport\s*[('"]|^\s*import\s/m);
const fixtureCode='const ThisDevice={name:"device"},until=(entries,ready,ctx)=>ctx.wait(),'+
  'forbidden=message=>new Error(message),shownText=(shown,key)=>shown?.[key];\n'+part+
  '\nexport {machinePart,NO_MACHINE};';
const {machinePart,NO_MACHINE}=await import('data:text/javascript;base64,'+Buffer.from(fixtureCode).toString('base64'));
async function machineCase(kind,action) {
  const location={machine:'held',folder:'project'};
  const work=new Set(['work']);
  const held={thing:location.machine,kind,granted:new Set(work),ref:{
    name:{value:'This device'},state:{value:{kind:'live'}},granted:work}};
  const entries={value:new Map()},given=new WeakMap();
  const subject=machinePart([held],entries,given,async()=>location);
  const install=id=>entries.value.set(kind,{env:async()=>({cwd:location.folder,id}),process:async()=>id});
  let waits=0;
  const ctx={wait:async()=>{
    waits++;
    assert.equal(waits,1);
    if (action==='cancel') throw Error('stopped');
    if (action==='withdraw') work.clear();
    install(1);
  }};
  if (action==='cancel') {
    await assert.rejects(subject.env(location,ctx),/stopped/);
    assert.equal(waits,1);
    return;
  }
  const env=await subject.env(location,ctx);
  if (kind==='other'||action==='withdraw') {
    assert.equal(env,undefined);
    assert.equal(waits,kind==='other'?0:1);
    return;
  }
  assert.equal(env.id,1);
  assert.equal(await given.get(env).start({},ctx),1);
  assert.equal(await subject.prompt[0].render({env},ctx),'Tools run on This device, in project.');
  if (action==='reload') {
    entries.value.clear();
    await assert.rejects(given.get(env).start({},ctx));
    install(2);
    assert.equal((await subject.env(location,ctx)).id,2);
  }
  work.clear();
  await assert.rejects(given.get(env).start({},ctx));
  assert.equal(await subject.env(location,ctx),undefined);
  assert.equal(await subject.prompt[0].render({},ctx),NO_MACHINE);
}
await machineCase('other','absent');
for (const action of ['wait','cancel','withdraw','reload']) await machineCase('device',action);
console.log('Pinned machine selector passed availability, wait, cancellation, revocation and reload checks');

const bridge=process.env.HASHISH_ENVIRONMENT;
if (!bridge) {
  console.log('Source check only. Set HASHISH_ENVIRONMENT to the compiled private test bridge for runtime results.');
  process.exit(0);
}
const {useVroom,runExtra}=await import('../test/integration/environment.test.mjs');
for (const engine of ['Pi','Vroom']) {
  const suite=createEnvConformance({...options,listFiles:engine==='Vroom',async withEnv(use){
    const cwd=await mkdtemp(join(tmpdir(),'hashish-env-'));
    try {
      if (engine==='Vroom') return await useVroom(bridge,shell,cwd,use);
      const env=new NodeExecutionEnv({cwd,shellPath:shell,shellEnv:{PATH:'/usr/bin:/bin'},
        watch:{mode:'polling',pollIntervalMs:50}});
      try {await use(env);} finally {await env.cleanup(BACKGROUND_CONTEXT);}
    } finally {await rm(cwd,{recursive:true,force:true,maxRetries:10,retryDelay:100});}
  }});
  const start=performance.now();
  for (const test of suite) {
    const time=performance.now();
    await test.run();
    console.log(engine,Math.ceil(performance.now()-time)+' ms',test.name);
  }
  console.log(engine,suite.length,'passed in',Math.ceil(performance.now()-start),'ms');
}
await runExtra(bridge,shell);
