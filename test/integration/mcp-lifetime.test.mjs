// Direct process observations for Pi's file-kill test (MIT, docs/vroom/PI-LICENSE).
// The fixture records the server and its child. Never signal a PID from a file.
import assert from 'node:assert/strict';
import {spawn} from 'node:child_process';
import {createHash,randomBytes} from 'node:crypto';
import {once} from 'node:events';
import {chmodSync,copyFileSync,mkdirSync,mkdtempSync,readdirSync,readFileSync,realpathSync,rmSync,writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join,resolve} from 'node:path';
import {createInterface} from 'node:readline';
import test from 'node:test';
import {setTimeout as delay} from 'node:timers/promises';

const windows=process.platform==='win32';
const program=resolve(process.env.HASHISH_MCP_FIXTURE || (windows?'bin/mcp-catalog.exe':'bin/mcp-catalog'));
const worker=resolve(process.env.HASHISH_MCP_STDIO || (windows?'bin/mcp-stdio.exe':'bin/mcp-stdio'));
const base=windows?{SystemRoot:process.env.SystemRoot,Path:process.env.PATH}:{};
const reference=JSON.parse(readFileSync(new URL('../../hashish/internal/mcpclient/testdata/pi-mcp-lifetime.json',import.meta.url)));

function alive(pid){
  assert.ok(Number.isSafeInteger(pid) && pid>1);
  try {process.kill(pid,0);return true}
  catch(e){if(e.code!=='ESRCH')throw e;return false}
}

function install(t){
  const root=realpathSync(mkdtempSync(join(tmpdir(),'vroom-lifetime-')));
  const hosts=new Set();
  t.after(async()=>{
    for(const child of hosts){
      if(child.exitCode===null && child.signalCode===null){
        const finished=once(child,'close');
        child.kill('SIGKILL');
        await finished;
      }
    }
    rmSync(root,{recursive:true,force:true,maxRetries:5});
  });
  const image=join(root,windows?'ext.mcp-files.exe':'ext.mcp-files');
  copyFileSync(worker,image);
  chmodSync(image,0o700);
  const pin='sha256:'+createHash('sha256').update(readFileSync(image)).digest('hex');
  const who=randomBytes(32).toString('hex');
  const pids=join(root,'pids');
  mkdirSync(pids,{mode:0o700});
  mkdirSync(join(root,'lingering'),{mode:0o700});
  writeFileSync(join(root,'mcp.json'),JSON.stringify({mcpServers:{fake:{command:'ext.mcp-files'}}}),{mode:0o600});
  writeFileSync(join(root,'project.json'),'{}',{mode:0o600});

  async function observe(count,guard){
    const start=performance.now();
    for(;;){
      const running=readdirSync(pids).map(Number).filter(alive).sort((a,b)=>a-b);
      if(running.length===count && (!guard || !alive(guard)))return running;
      if(performance.now()-start>10000)assert.fail('MCP process group did not settle at '+count);
      await delay(10);
    }
  }
  async function start(reopen=false){
    const args=['--files',who,pin];
    if(reopen)args.push('reopen');
    const child=spawn(program,args,{
      cwd:root,windowsHide:true,timeout:60000,killSignal:'SIGKILL',
      env:{...base,HASHISH_PARENT_TEST:'private-parent',HASHISH_EXTENSIONS_DIR:root,LD_LIBRARY_PATH:process.env.LD_LIBRARY_PATH??''}
    });
    hosts.add(child);
    child.stderr.resume();
    const lines=createInterface({input:child.stdout,crlfDelay:Infinity});
    const line=await lines[Symbol.asyncIterator]().next();
    assert.equal(line.value,'echo','Expected a real MCP call before killing the owner');
    const pair=await observe(2);
    let guard;
    if(process.platform==='linux'){
      // The supervisor leads its own group. Both processes must belong
      // to that group and the leader must also disappear after the crash.
      const groups=pair.map(pid=>Number(readFileSync('/proc/'+pid+'/stat','utf8').split(') ').at(-1).split(' ')[2]));
      guard=groups[0];
      assert.equal(guard,groups[1]);
      assert.ok(!pair.includes(guard) && guard!==child.pid && alive(guard));
    }
    return {child,pair,guard};
  }
  async function crash({child,guard}){
    const finished=once(child,'close');
    const start=performance.now();
    assert.ok(child.kill('SIGKILL'));
    const [code,signal]=await finished;
    hosts.delete(child);
    assert.ok(signal==='SIGKILL' || (windows && code!==0));
    const survivors=await observe(0,guard);
    return {survivors,elapsedMs:Math.round((performance.now()-start)*100)/100};
  }
  return {start,crash,observe};
}

test('A hard crash removes the MCP server tree and a restart uses fresh processes',async t=>{
  const primary=install(t), other=install(t);
  const sibling=await other.start();
  const first=await primary.start();
  const stopped=await primary.crash(first);
  assert.deepEqual(await other.observe(2),sibling.pair);
  const second=await primary.start(true);
  const counts=[first.pair.length,stopped.survivors.length,second.pair.length];
  assert.deepEqual(counts,reference.counts);
  assert.equal(reference.requireFresh,true);
  assert.ok(second.pair.every(pid=>!first.pair.includes(pid)));
  const restarted=await primary.crash(second);
  assert.deepEqual(await other.observe(2),sibling.pair);
  const last=await other.crash(sibling);
  console.log('MCP crash recovery',JSON.stringify({counts,fresh:true,siblingPreserved:true,
    cleanupMs:[stopped.elapsedMs,restarted.elapsedMs,last.elapsedMs]}));
});
