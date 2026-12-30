// Use Pi's original page tests and their stand-in services with a V
// controller and the shipped DOM bridge. No external pages or providers.
import assert from 'node:assert/strict';
import {spawn,execFileSync} from 'node:child_process';
import {once} from 'node:events';
import {mkdtempSync,readFileSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join,resolve} from 'node:path';
import {createInterface} from 'node:readline';
import {setTimeout as sleep} from 'node:timers/promises';
import {source} from './lib-pinned-roam.mjs';
import {integration} from './lib-pinned-react.mjs';

const {chromium}=integration('playwright');
const {transformSync}=integration('esbuild');
const temp=mkdtempSync(join(tmpdir(),'vroom-standins-'));
const driver=resolve(process.env.HASHISH_STANDIN_DRIVER||join(temp,'driver'));
const runtime=readFileSync('test/integration/provider-standins.js','utf8');
const bridge=readFileSync('hashish/internal/auth/provider_page.js','utf8');
const words=JSON.parse(readFileSync('hashish/internal/auth/provider-words.json','utf8'));
const compiled=new Map();
let browser;
function compile(suite){
  const file='plugins/auth/test/'+suite+'.stand-ins.test.tsx';
  const code=source(file).replace(/^import [^;]+;/gm,'');
  assert.doesNotMatch(code,/\bimport\s*[('"]|^\s*import\s/m);
  const compiled=transformSync(runtime+'\n'+code,{loader:'tsx',jsxFactory:'view',jsxFragment:'fragment',target:'es2023'});
  return '(()=>{'+compiled.code+'\n})();';
}
async function run(suite,program){
  const errors=[];
  const ctx=await browser.newContext({serviceWorkers:'block'});
  const page=await ctx.newPage();
  const child=spawn(driver,[],{env:{HASHISH_PROVIDER_STAND_IN:'1'},stdio:['pipe','pipe','inherit']});
  const closed=once(child,'exit');
  const lines=createInterface({input:child.stdout})[Symbol.asyncIterator]();
  let queue=Promise.resolve();
  function request(input){
    const next=async()=>{
      child.stdin.write(JSON.stringify(input)+'\n');
      if(input.op==='close')return;
      const row=await Promise.race([lines.next(),sleep(8000,undefined,{ref:false}).then(()=>assert.fail('V driver timed out'))]);
      assert.equal(row.done,false,'V driver exited');
      return JSON.parse(row.value);
    };
    queue=queue.then(next);
    return queue;
  }
  try{
    await ctx.route('**/*',route=>{errors.push('unexpected network request');return route.abort()});
    page.on('pageerror',error=>errors.push(error.message));
    await page.exposeFunction('providerFixture',request);
    await page.evaluate(({bridge,labels})=>{window.bridge=bridge;window.labels=labels},{bridge,labels:words.labels});
    await page.addScriptTag({content:program});
    assert.deepEqual(errors,[]);
    const names=await page.evaluate(()=>window.providerCases);
    const passed=[];
    for(const [i,name] of names.entries()){
      try{
        await page.evaluate(i=>window.providerCase(i),i);
        assert.deepEqual(errors,[]);
        console.log('ok',suite,name);
        passed.push(name);
      }catch(error){
        console.error('FAILED',suite,name,errors);
        throw error;
      }
    }
    return [names.length,passed.length];
  } finally {
    await ctx.close();
    child.stdin.end();
    const [status]=await closed;
    assert.equal(status,0);
  }
}
try{
  if(!process.env.HASHISH_STANDIN_DRIVER)execFileSync('.tools/v/v',
    ['-cc','gcc','-cflags','-pipe','-o',driver,'hashish/internal/auth/provider_standins_test.v'],{stdio:'inherit'});
  for(const suite of ['sign-in-press','sign-in-form'])compiled.set(suite,compile(suite));
  browser=await chromium.launch({headless:true,executablePath:process.env.CHROMIUM_PATH});
  for(const [suite,program] of compiled){
    const [total,passed]=await run(suite,program);
    assert.equal(total,suite==='sign-in-press'?8:25);
    assert.equal(passed,total);
    console.log('Matched',passed,'of',total,suite,'Pi cases');
  }
} finally {
  await browser?.close();
  rmSync(temp,{recursive:true,force:true});
}
