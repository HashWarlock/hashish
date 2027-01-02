// Run the pinned process fixtures in a fresh Node test file or standalone
// script. Only the test-owned Chromium can be signalled by a callback.
import assert from 'node:assert/strict';
import {spawn} from 'node:child_process';
import {once} from 'node:events';
import {mkdtemp,readFile,rm,stat} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {fileURLToPath} from 'node:url';
import {setTimeout as delay} from 'node:timers/promises';
import {lifetime} from '../test/integration/browser-lifetime.mjs';

// node --test interprets all positional arguments as test file paths.
// Restore the parent's pinned source arguments in the isolated worker.
if(process.env.VROOM_PROCESS_CASE && process.argv.length===2){
  process.argv.push(process.env.VROOM_PROCESS_SOURCE,'--check');
}
const {evaluate,source}=await import('./lib-pinned-roam.mjs');
const scripts=['pages.ts','plain.ts','exits.ts','start-at-end.ts','frozen.ts','bystanders.ts'];
const current=fileURLToPath(import.meta.url);
async function eventually(read,done){
  const end=performance.now()+18000;
  while(performance.now()<end){
    const value=await read().catch(()=>'');
    if(done(value))return value;
    await delay(10);
  }
  throw Error('Browser startup timed out');
}
async function runChild(){
  const {VROOM_PROCESS_CASE:script,VROOM_PROCESS_RUNNER:runner,VROOM_PROCESS_MODE:mode,
    HASHISH_BROWSER_DRIVER:file,CHROMIUM_PATH:exe,PI_ROAM_CHROMIUM_LAUNCHES:launches}=process.env;
  assert.ok(scripts.includes(script)&&['','exits','stalls'].includes(mode));
  const host=lifetime({file,runner:runner!=='plain',launches,mode,exe});
  const ts=source('test/process-chromium/'+script);
  const scope={assert,Browser:{start:host.start},readFile,join,spawn,eventually,
    process:{execPath:process.execPath,kill:host.signal,env:{PI_ROAM_CHROMIUM_LAUNCHES:launches}}};
  if(runner==='plain'){
    try {
      const run=evaluate('async function run(){\n'+ts+'\n}',scope,'run');
      await run();
      assert.ok(host.idle,'The plain script must release its browser before teardown');
    }finally{await host.disconnect()}
    return;
  }
  const {after,it}=await import('node:test');
  const justBeforeFileEnd=evaluate(source('test/process-chromium/at-end.ts'),{after},'justBeforeFileEnd');
  after(()=>host.finish());
  try {evaluate(ts,{...scope,it,after,justBeforeFileEnd})}
  finally {after(()=>host.disconnect())}
}

export async function processChecks(file){
  const exe=process.env.CHROMIUM_PATH||process.env.CHROMIUM_BIN;
  assert.ok(exe,'Set CHROMIUM_PATH to the approved local Chromium executable');
  const browser=source('test/browser.test.ts');
  const first=browser.indexOf('/** The profiles of the launches recorded');
  const middle=browser.indexOf('describe("the process',first);
  const last=browser.indexOf('/** A directory for a run',middle);
  const end=browser.lastIndexOf('});');
  assert.ok(first>0&&middle>first&&last>middle&&end>last);
  const runnerFlags=browser.slice(browser.indexOf('const RUNNER_FLAGS:'),browser.indexOf('/**\n * Runs `script` of'));
  const flags=evaluate(runnerFlags,{},'RUNNER_FLAGS');
  const alone=async(script,runner,launches,signal,mode='')=>{
    assert.ok(scripts.includes(script)&&Object.hasOwn(flags,runner));
    const child=spawn(process.execPath,['--disable-warning=ExperimentalWarning',...flags[runner],current],{
      env:{PATH:process.env.PATH,TMPDIR:tmpdir(),SystemRoot:process.env.SystemRoot,
        CHROMIUM_PATH:exe,HASHISH_BROWSER_DRIVER:file,VROOM_PROCESS_RUNNER:runner,VROOM_PROCESS_SOURCE:process.argv[2],
        VROOM_PROCESS_CASE:script,VROOM_PROCESS_MODE:mode,PI_ROAM_CHROMIUM_LAUNCHES:launches},
      stdio:['ignore','pipe','pipe'],signal
    });
    let output='';
    for(const stream of [child.stdout,child.stderr])stream.on('data',chunk=>{output+=chunk});
    const [code]=await once(child,'close');
    return {code,output};
  };
  const cases=[];
  // The outer frozen-child test has a fallback kill by numeric PID.
  // Here the child host waits for its owned process before returning.
  // Never signal a PID reconstructed from text.
  const local={platform:process.platform,env:{CHROMIUM_BIN:exe},kill(){throw Error('Detached process signal refused')}};
  // Chromium creates its own private socket directory inside TMPDIR.
  // Nesting it inside a long profile path can exceed sockaddr_un.
  const binary=(bin,args,options)=>{
    assert.equal(bin,exe);
    const home=args.find(x=>x.startsWith('--user-data-dir=')).slice('--user-data-dir='.length);
    return spawn(exe,[...args.filter(x=>x!=='--no-sandbox'),'--disable-background-networking',
      '--no-first-run','--host-resolver-rules=MAP * ~NOTFOUND'],{...options,
      env:{HOME:home,TMPDIR:tmpdir(),PATH:process.env.PATH,SystemRoot:process.env.SystemRoot}});
  };
  evaluate(browser.slice(first,middle)+browser.slice(last,end),{
    assert,process:local,alone,eventually,readFile,once,spawn:binary,tmpdir,mkdtemp,rm,stat,join,
    it:(name,fn)=>cases.push({name,fn})
  });
  assert.equal(cases.length,8);
  for(const test of cases){
    let skipped=false;
    const start=performance.now();
    await test.fn({signal:AbortSignal.timeout(90000),skip:()=>{skipped=true}});
    console.log(skipped?'SKIP':'PASS',test.name,Math.round(performance.now()-start)+' ms');
  }
}

if(process.argv[1]===current){
  if(process.env.VROOM_PROCESS_CASE)await runChild();
  else await processChecks(process.env.HASHISH_BROWSER_DRIVER);
}
