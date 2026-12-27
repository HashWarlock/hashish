// Native V process test. The worker runs from an isolated directory with
// a synthetic identity and no inherited user environment or credentials.
import assert from 'node:assert/strict';
import {spawn} from 'node:child_process';
import {createHash,randomBytes} from 'node:crypto';
import {once} from 'node:events';
import {chmodSync,copyFileSync,existsSync,mkdirSync,mkdtempSync,readFileSync,realpathSync,rmSync,writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join,resolve} from 'node:path';
import test from 'node:test';

const windows=process.platform==='win32';
const suffix=windows?'.exe':'';
const host=resolve(process.env.HASHISH_PLUGIN_HOST || 'bin/plugin-host'+suffix);
const fixture=resolve(process.env.HASHISH_PLUGIN_FIXTURE || 'bin/plugin-fixture'+suffix);
const principal=()=> 'sha256:'+randomBytes(32).toString('hex');
const pin='sha256:'+createHash('sha256').update(readFileSync(fixture)).digest('hex');
const deadline=windows?35000:24000;
async function trial(mode){
  const dir=realpathSync(mkdtempSync(join(tmpdir(),'vroom-plugin-')));
  const root=join(dir,'product'),install=join(dir,'install');
  mkdirSync(root,{mode:0o700});
  mkdirSync(install,{mode:0o700});
  const image=join(install,'ext.notes'+suffix);
  copyFileSync(fixture,image);
  chmodSync(image,0o700);
  const file=n=>join(install,n);
  if(mode==='startup-error')writeFileSync(file(mode),'1');
  const child=spawn(host,[mode,mode==='invalid'?principal():pin,principal()],{
    cwd:root,timeout:deadline,windowsHide:true,env:{
      ...(windows?{SystemRoot:process.env.SystemRoot,PATH:process.env.PATH}:{}),
      LD_LIBRARY_PATH:process.env.LD_LIBRARY_PATH,
      HASHISH_EXTENSIONS_DIR:install,HASHISH_PARENT_TEST:'parent-only',
    },
  });
  const end=once(child,'close');
  let text='',errors='';
  const marker='Checked '+mode+'\n';
  const checked=Promise.withResolvers();
  child.stdout.setEncoding('utf8').on('data',chunk=>{
    text+=chunk.replaceAll('\r','');
    if(text.endsWith(marker))checked.resolve(true);
  });
  child.stderr.on('data',chunk=>{errors+=chunk});
  try{
    assert.equal(await Promise.race([checked.promise,end.then(()=>false)]),true,mode+' host failed');
    assert.equal(child.exitCode,null);
    assert.ok(!text.includes('private')&&!text.includes('parent-only'));
    const trace=existsSync(file('events'))?readFileSync(file('events'),'utf8').trim().split(/\r?\n/):[];
    const starts=trace.filter(e=>e==='start').length;
    assert.equal(starts,mode==='ready'?2:['invalid','denied'].includes(mode)?0:1,mode);
    if(starts>0 && process.platform==='linux'){
      const pid=Number(readFileSync(file('pid'),'utf8'));
      assert.ok(Number.isSafeInteger(pid)&&pid>1);
      assert.ok(!existsSync('/proc/'+pid),mode+' left a child behind');
    }
    if(mode==='ready')assert.deepEqual(trace,['start','store','host','start','store','host']);
    if(mode==='benchmark')assert.deepEqual(trace,['start','store','host']);
    if(mode==='control')assert.deepEqual(trace,['start','call','store','host']);
    if(!['denied','invalid','ready','benchmark','startup-error','members','member'].includes(mode))
      assert.equal(trace.filter(e=>e==='call').length,1,mode+' dispatch count');
    else assert.ok(!trace.includes('call'));
    const data=text.slice(0,-marker.length);
    if(mode==='benchmark'){
      const ns=JSON.parse(data);
      assert.equal(ns.length,100);
      assert.ok(ns.every(n=>Number.isSafeInteger(n)&&n>0));
      const order=ns.toSorted((a,b)=>a-b);
      console.log('Vroom native plugin',JSON.stringify({warmup:10,samples:100,
        p50Ns:order[49],p95Ns:order[94],p99Ns:order[98],ns}));
    }else assert.equal(data,'');
    child.stdin.end('exit\n');
    assert.deepEqual(await end,[0,null]);
    assert.equal(errors,'');
  }finally{
    if(!child.stdin.writableEnded)child.stdin.end();
    await end;
    rmSync(dir,{recursive:true,force:true,maxRetries:8,retryDelay:80});
  }
}
test('Approved plugin starts once, keeps its address, calls Notes and releases in reverse order',async()=>{
  for(const mode of ['ready','benchmark'])await trial(mode);
});
test('Plugin registration, digest, startup and member refusals prevent a call',async()=>{
  for(const mode of ['denied','invalid','startup-error','members','member'])await trial(mode);
});
test('A pending plugin call cannot replay or disclose a late reply',async()=>{
  for(const mode of ['control','tool','server','expired','close'])await trial(mode);
});
test('Failed, malformed, stalled and noisy workers leave no reusable session',async()=>{
  for(const mode of ['throw','exit','wrong','overflow','diagnostics','stall'])await trial(mode);
});
