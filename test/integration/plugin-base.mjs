// Drive two independent native host processes across an operator update.
// Only this test has write access to the synthetic installation.
import assert from 'node:assert/strict';
import {spawn} from 'node:child_process';
import {createHash} from 'node:crypto';
import {once} from 'node:events';
import {chmodSync,copyFileSync,existsSync,mkdirSync,mkdtempSync,readFileSync,readdirSync,realpathSync,rmSync,statSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {dirname,join,resolve} from 'node:path';
import {createInterface} from 'node:readline';
import test from 'node:test';

const windows=process.platform==='win32';
const suffix=windows?'.exe':'';
const file=name=>resolve(process.env.HASHISH_BASE_BIN || 'bin',name+suffix);
const host=file('base-host'),v1=file('base-v1'),v2=file('base-v2');
const hash=path=>'sha256:'+createHash('sha256').update(readFileSync(path)).digest('hex');
const one=hash(v1),two=hash(v2);
assert.notEqual(one,two);
const expected=JSON.parse(readFileSync(new URL('../../hashish/internal/chord/testdata/worker-base.json',import.meta.url))).values;

async function exercise(fn){
  const root=realpathSync(mkdtempSync(join(tmpdir(),'vroom-base-')));
  const install=join(root,'install'),scratch=join(root,'scratch');
  mkdirSync(install,{mode:0o700});
  mkdirSync(scratch,{mode:0o700});
  const name='ext.release'+suffix;
  const source=join(install,name);
  const put=(from,to)=>{
    copyFileSync(from,to);
    chmodSync(to,0o700);
  };
  const stage=()=>{
    const dirs=readdirSync(scratch);
    assert.equal(dirs.length,1);
    assert.match(dirs[0],/^vroom-worker-[0-9a-f]{32}$/);
    const dir=join(scratch,dirs[0]);
    assert.deepEqual(readdirSync(dir),[name]);
    const image=join(dir,name);
    if(!windows){
      assert.equal(statSync(dir).mode&0o777,0o700);
      assert.equal(statSync(image).mode&0o777,0o700);
    }
    return image;
  };
  const empty=()=>assert.deepEqual(readdirSync(scratch),[]);
  async function run(mode,pin) {
    const child=spawn(host,[mode,pin],{
      cwd:root,timeout:windows?60000:30000,windowsHide:true,
      env:{...(windows?{SystemRoot:process.env.SystemRoot,PATH:process.env.PATH}:{}),
        LD_LIBRARY_PATH:process.env.LD_LIBRARY_PATH,HASHISH_EXTENSIONS_DIR:install},
    });
    const end=once(child,'close');
    let errors='',initial='';
    child.stderr.on('data',chunk=>{errors+=chunk});
    child.stdin.on('error',()=>{});
    const trace=[];
    try{
      for await(const line of createInterface({input:child.stdout,crlfDelay:Infinity})){
        const [event,value]=line.split(' ');
        trace.push(event);
        if(['built','closed'].includes(event)||mode==='invalid')empty();
        if(event==='built'&&mode==='timing')put(v2,source);
        if(event==='timing'){
          assert.equal(hash(source),two);
          assert.equal(hash(stage()),one);
          const [buildNs,firstNs,...ns]=JSON.parse(value);
          assert.equal(ns.length,10);
          assert.ok([buildNs,firstNs,...ns].every(n=>Number.isSafeInteger(n)&&n>0));
          const sorted=ns.toSorted((a,b)=>a-b);
          console.log('Vroom worker base',JSON.stringify({bytes:statSync(v1).size,
            buildNs,firstNs,p50Ns:sorted[4],maxNs:sorted[9],ns}));
        }else if(event==='initial'){
          initial=stage();
          assert.equal(hash(initial),pin);
          assert.equal(value,mode==='restart'?expected.restart:expected.initial);
          if(mode==='snapshot')put(v2,source);
        }else if(event==='installed'){
          assert.equal(hash(source),two);
          assert.equal(stage(),initial);
          assert.equal(value,expected.installed);
        }else if(event==='clean'){
          rmSync(stage());
        }else if(event==='restored'){
          assert.ok(!existsSync(dirname(initial)));
          assert.equal(hash(stage()),one);
          assert.equal(value,expected.restored);
        }else if(event==='held'){
          assert.equal(hash(stage()),one);
          assert.equal(value,expected.held);
        }else if(event==='replace'){
          put(v2,stage());
        }else if(event==='refused' && mode==='substitute'){
          assert.equal(hash(stage()),two);
          rmSync(stage());
        }
        child.stdin.write('resume\n');
      }
      const result=await end;
      assert.deepEqual(result,[0,null],mode+' '+JSON.stringify(trace)+' '+errors);
      assert.equal(errors,'');
      const steps={
        timing:['built','timing','closed'],
        unused:['built','closed'],
        invalid:['refused'],
        snapshot:['built','initial','installed','clean','restored','held','closed'],
        restart:['built','initial','closed'],
        substitute:['built','initial','replace','refused','closed'],
      };
      assert.deepEqual(trace,steps[mode]);
      empty();
    }finally{
      child.stdin.end();
      await end;
    }
  }
  try{
    put(v1,source);
    await fn(run);
  }finally{
    rmSync(root,{recursive:true,force:true,maxRetries:8,retryDelay:80});
  }
}
test('Approved V worker base keeps its input through replacement and cache loss until a fresh host starts',async()=>{
  await exercise(async run=>{
    await run('unused',one);
    await run('snapshot',one);
    await run('invalid',one);
    await run('restart',two);
  });
});
test('A substituted stage is refused without dispatching the replacement',async()=>{
  await exercise(run=>run('substitute',one));
});
test('Build captures the installed version before the first start and measures fresh launches',async()=>{
  await exercise(run=>run('timing',one));
});
