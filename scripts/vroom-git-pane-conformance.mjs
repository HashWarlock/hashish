// Pinned ChangesPane callbacks, MIT, docs/vroom/PI-LICENSE. Replace only
// the Pi page host and the component mount. Every V response is rendered in
// the browser, including while a fixture leaves a request unresolved.
import assert from 'node:assert/strict';
import {execFileSync,spawn} from 'node:child_process';
import {mkdtemp,rm} from 'node:fs/promises';
import {stripTypeScriptTypes} from 'node:module';
import {tmpdir} from 'node:os';
import {join,resolve} from 'node:path';
import {createInterface} from 'node:readline';
import {git,project} from '../test/integration/git-review-fixture.mjs';
import {source} from './lib-pinned-roam.mjs';
import {replay} from '../test/integration/git-pane-fixture.mjs';

const sourceTest=source('plugins/vcs/test/changes-pane.stand-ins.test.tsx');
function part(start,end){
  const i=sourceTest.indexOf(start),j=end?sourceTest.indexOf(end,i):sourceTest.length;
  assert.ok(i>=0&&j>i);
  return sourceTest.slice(i,j);
}
const body=stripTypeScriptTypes(
  part('const NOTHING','const pi =')+part('const where =','/** The session')+
  part('const COMMIT:',"/** The review:")+part('const NO_FILES:',"/**")+
  part('describe("the range shown"').replaceAll('<ChangesPane {...PROPS} />','null'));
assert.doesNotMatch(body,/\bimport\s*[('"{}]/);
const dir=await mkdtemp(join(tmpdir(),'git-pane-'));
try{
  const exe=process.env.VROOM_GIT_PANE||join(dir,process.platform==='win32'?'pane.exe':'pane');
  if(!process.env.VROOM_GIT_PANE){
    execFileSync(process.env.VEXE||resolve('.tools/v/v'),['-cc','gcc','-o',exe,'test/integration/git_pane'],
      {timeout:300000,stdio:'inherit'});
  }
  await project(async env=>{
    env.put('a.txt','first\n');
    env.commit('Baseline');
    env.put('a.txt','second\n');
    const outcome=execFileSync(exe,[env.mount,git],{encoding:'utf8',timeout:60000});
    assert.match(outcome,/^PASS workspace Git patch/);
    console.log(outcome.trim());
  });
  const child=spawn(exe,[],{stdio:['pipe','pipe','inherit']});
  const replies=createInterface({input:child.stdout})[Symbol.asyncIterator]();
  const samples=[];
  async function step(event){
    const start=process.hrtime.bigint();
    assert.ok(child.stdin.writable,'V pane host is unavailable');
    child.stdin.write(JSON.stringify(event)+'\n');
    const result=await replies.next();
    assert.equal(result.done,false,'No V frame for '+event.op);
    const frame=JSON.parse(result.value);
    samples.push(Number(process.hrtime.bigint()-start)/1e3);
    return frame;
  }
  try{
    const passed=await replay(body,step);
    assert.equal(passed.length,29);
    samples.sort((a,b)=>a-b);
    console.log(JSON.stringify({cases:passed.length,frames:samples.length,case_ms:passed.map(row=>row.elapsed_ms),
      p50_us:samples[Math.ceil(samples.length*.5)-1],p95_us:samples[Math.ceil(samples.length*.95)-1]}));
  }finally{child.stdin.end();child.kill();}
}finally{await rm(dir,{recursive:true,force:true});}
