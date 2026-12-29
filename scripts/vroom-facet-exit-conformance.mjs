// Exercise the pinned test-server exit listener. As in Roam's own child,
// the memo supplies a fixed answer. V replays each case using real files.
import assert from 'node:assert/strict';
import {execFileSync, spawnSync} from 'node:child_process';
import {readFileSync, writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';
import {runInNewContext} from 'node:vm';

const [repo,mode]=process.argv.slice(2);
assert.ok(repo && process.argv.length===4 && ['--write','--check'].includes(mode));
const {revision}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.equal(revision,'24110871cb139a4a4cfb77fcec32cc6ceb147708');
const source=name=>execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',
  revision+':apps/roam/'+name],{encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}});
function block(text,from,to){
  const first=text.indexOf(from),last=text.indexOf(to,first+1);
  assert.ok(first>=0 && last>first,from);
  return text.slice(first,last);
}
const listener=block(source('src/api/v1/testing/test-server.ts'),'process.once("exit",','/** `testServer`');
const childFixture=source('test/memo-guard.ts');
const fixture=childFixture.slice(childFixture.indexOf('BuildMemo.prototype.changedInputs ='));
const page='apps/roam/src/page.tsx',style='apps/roam/src/style.css';
function child(changes){
  const set=changes===undefined?fixture:'BuildMemo.prototype.changedInputs = () => '+
    JSON.stringify(changes.map(name=>'/checkout/'+name))+';';
  const body='class BuildMemo {}\n'+set+'\nconst MEMO = new BuildMemo();\n'+listener;
  // Only the pinned listener and the child fixture are evaluated. Do not
  // give the fixture a module loader, filesystem or a process environment.
  const script=`require('node:vm').runInNewContext(${JSON.stringify(body)},{
    console:{error:text=>console.error(text)},
    process:{once:(event,fn)=>{if(event!=='exit')throw Error();process.once(event,fn)},
      set exitCode(code){process.exitCode=code}}
    },{timeout:2000,codeGeneration:{strings:false,wasm:false}})`;
  const result=spawnSync(process.execPath,['-e',script],{encoding:'utf8',timeout:10000,env:{}});
  assert.equal(result.error,undefined);
  assert.equal(result.signal,null);
  assert.equal(result.stdout,'');
  return {code:result.status,stderr:result.stderr.trim()};
}
let verify;
runInNewContext(stripTypeScriptTypes(block(source('test/testing.test.ts'),
    'it("fails a test process at its exit','it("discovers a builtIn copy')),{
    it:(_name,run)=>{verify=run;},assert,
    child:async file=>{assert.equal(file,'test/memo-guard.ts');return child();}
  },{timeout:2000,codeGeneration:{strings:false,wasm:false}});
await verify();
const cases=[];
for(const [action,files] of [['clean',[]],['edit',[page]],['delete',[page]],['restore',[]],
    ['early_close',[page]],['teardown',[page]],['installed',[]],['failed',[]],['unused',[]],
    ['pair',[page,style]]]){
  const {code,stderr}=child(action==='edit'?undefined:files);
  assert.equal(code,files.length?1:0);
  if(files.length){
    assert.ok(stderr.includes('the checkout changed during this process'));
    assert.ok(stderr.endsWith(files.map(name=>'/checkout/'+name).join(', ')));
  }else assert.equal(stderr,'');
  cases.push({action,code,files});
}
const file=new URL('../hashish/testing/testdata/pi-facet-exit.json',import.meta.url);
const body=JSON.stringify({revision,cases},null,2)+'\n';
if(mode==='--write')writeFileSync(file,body);
else assert.equal(readFileSync(file,'utf8'),body);
console.log(cases.length,'exit outcomes and the original Roam child assertion passed');
