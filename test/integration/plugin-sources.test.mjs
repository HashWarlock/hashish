// The CLI reconciles installer metadata only. Each call starts a fresh process.
import assert from 'node:assert/strict';
import {execFile} from 'node:child_process';
import {cpSync,existsSync,mkdtempSync,readFileSync,realpathSync,renameSync,rmSync,writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import test from 'node:test';
import {fileURLToPath} from 'node:url';
import {promisify} from 'node:util';

const run=promisify(execFile);
const cli=process.env.HASHISH_STORE_CLI??fileURLToPath(new URL(
  process.platform==='win32'?'../../bin/hashish.exe':'../../bin/hashish',import.meta.url));
const example=new URL('../../examples/vroom/installed/',import.meta.url);

function fixture(t) {
  const root=realpathSync(mkdtempSync(join(tmpdir(),'vroom-origin-')));
  t.after(()=>rmSync(root,{recursive:true,force:true,maxRetries:3}));
  const dir=join(root,'release');
  cpSync(example,dir,{recursive:true,filter:path=>!String(path).endsWith('.hashstack')});
  const file=join(dir,'sources.json');
  const spec=JSON.parse(readFileSync(file));
  const write=data=>writeFileSync(file,JSON.stringify(data));
  const call=async (...args)=>{
    const env={PATH:process.env.PATH,SystemRoot:process.env.SystemRoot,HOME:root,USERPROFILE:root};
    try {
      const result=await run(cli,['vroom','plugin-sources','release',...args],{
        cwd:root,windowsHide:true,env,timeout:30000,
      });
      return JSON.parse(result.stdout);
    } catch (e) {
      if (e.code===2) return {...JSON.parse(e.stdout),exit:2};
      if (e.code!==1) throw e;
      return {exit:1,error:e.stderr};
    }
  };
  return {root,dir,spec,write,call};
}

test('a reviewed override is durable, scoped to the installation and reversible by exact pin',async t=>{
  const {dir,spec,write,call}=fixture(t);
  const preview=await call();
  assert.equal(preview.status,'ready');
  assert.equal(preview.applied,false);
  assert.deepEqual(preview.sources[0].shadows,['app']);
  assert.equal(preview.sources[0].selected.version,'2.0.0');
  assert.equal(existsSync(join(dir,'.hashstack')),false);
  const applied=await call('follow',preview.review);
  assert.equal(applied.revision,2);
  assert.equal(applied.sources[0].running.version,'2.0.0');
  assert.equal((await call('follow',preview.review)).exit,1);
  assert.equal((await call('follow',applied.review)).applied,false);
  const path=join(dir,'plugin-copies','release-one');
  renameSync(path,join(dir,'away'));
  write({...spec,file:[]});
  const unavailable=await call();
  assert.equal(unavailable.exit,2);
  const [row]=unavailable.sources;
  assert.equal(row.layer,'app');
  assert.equal(row.case,'unshadowed');
  assert.equal(row.running,null);
  assert.equal(row.wanted.version,'1.0.0');
  assert.equal(row.action,'stop');
  assert.equal((await call('follow',unavailable.review)).exit,2);
  const after=await call();
  assert.equal(after.sources[0].case,'exact_recovery');
  assert.equal(after.sources[0].running,null);
  renameSync(join(dir,'away'),path);
  assert.equal((await call('follow',after.review)).exit,1);
  const back=await call('follow',(await call()).review);
  assert.equal(back.sources[0].running.version,'1.0.0');
  assert.equal(back.sources[0].case,'current');
  assert.equal(back.revision,6);
  assert.equal((await call()).review,back.review);
});

test('an identical installation cannot reuse a review from a different root',async t=>{
  const first=fixture(t),second=fixture(t);
  const {review}=await first.call();
  assert.notEqual(review,(await second.call()).review);
  assert.equal((await second.call('follow',review)).exit,1);
  assert.equal(existsSync(join(second.dir,'.hashstack')),false);
});

test('only one process can follow the same changed preview',async t=>{
  const {call}=fixture(t);
  const {review}=await call();
  const result=await Promise.all([call('follow',review),call('follow',review)]);
  assert.equal(result.filter(r=>r.applied===true).length,1);
  assert.equal(result.filter(r=>r.exit===1).length,1);
  assert.equal((await call()).revision,2);
});

test('a denied file does not expose an app selection and a corrupt database cannot reset approval',async t=>{
  const {dir,spec,write,call}=fixture(t);
  await call('follow',(await call()).review);
  write({...spec,allow:[]});
  const blocked=await call();
  assert.equal(blocked.exit,2);
  assert.equal(blocked.sources[0].failure,'denied');
  assert.equal(blocked.sources[0].running,null);
  assert.equal(blocked.sources[0].selected,null);
  const store=join(dir,'.hashstack','plugin-sources.sqlite');
  const corrupt=Buffer.from('invalid synthetic database');
  writeFileSync(store,corrupt);
  const result=await call('follow',blocked.review);
  assert.equal(result.exit,1);
  assert.deepEqual(readFileSync(store),corrupt);
});

test('malformed inputs and credentials never appear in diagnostics',async t=>{
  const {dir,write,call}=fixture(t);
  const secret='synthetic-invalid-account';
  const url='https://'+secret+'@forge.test/plugin';
  write({app:[{request:'git:'+url,artifact:{kind:'git',url,ref:{kind:'head'},commit:'a'.repeat(40)}}]});
  for (const result of [await call(),await call('follow','invalid'),await call('approve','invalid')]) {
    assert.equal(result.exit,1);
    assert.doesNotMatch(result.error,new RegExp(secret));
  }
  assert.equal(existsSync(join(dir,'.hashstack')),false);
});
