// Local Chromium I/O for the V lifetime controller. All pages and
// process IDs are owned by this disposable fixture.
import assert from 'node:assert/strict';
import {spawn,execFile} from 'node:child_process';
import {once} from 'node:events';
import {appendFile,lstat,mkdtemp,readFile,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {createInterface} from 'node:readline';
import {setTimeout as delay} from 'node:timers/promises';
import {promisify} from 'node:util';
import {chromium} from 'playwright';

const ended="Browser: the file's tests ended";
const readIdentity=async dir=>{
  const info=await lstat(dir,{bigint:true});
  assert.ok(info.isDirectory()&&!info.isSymbolicLink());
  return [info.dev,info.ino].join('/');
};
async function helpers(dir) {
  if(process.platform==='win32')return [];
  const escaped=dir.replace(/[\\^$.*+?()[\]{}|]/g,'\\$&');
  try {
    const {stdout}=await promisify(execFile)('pgrep',['-f','--','--user-data-dir='+escaped+'( |$)'],{timeout:1000});
    return stdout.trim().split(/\s+/).filter(id=>/^\d+$/.test(id));
  }catch(e){
    if(e.code!==1)console.warn('Browser: profile helper query unavailable');
    return [];
  }
}

export function lifetime({file,runner,launches,mode,exe}){
  const policy=spawn(file,['--lifetime',runner?'runner':'plain'],{stdio:['pipe','pipe','inherit']});
  const done=once(policy,'exit');
  const lines=createInterface({input:policy.stdout})[Symbol.asyncIterator]();
  let generation=0,live,finished=false,pending=Promise.resolve();
  const serialize=fn=>{
    const result=pending.then(fn);
    pending=result.catch(()=>{});
    return result;
  };
  const observe=async(event,extra={})=>{
    policy.stdin.write(JSON.stringify({event,generation,ms:Math.trunc(performance.now()),...extra})+'\n');
    const row=await lines.next();
    assert.equal(row.done,false,'V lifetime controller exited');
    const result=JSON.parse(row.value);
    if(result.action!=='refused')generation=result.generation;
    return result;
  };
  const onExit=()=>{if(live&&!live.exited)live.child.kill('SIGKILL')};
  const interrupted=()=>{onExit();process.exit(1)};
  process.on('exit',onExit);
  process.once('SIGTERM',interrupted);
  async function drain(step){
    const owned=live;
    for(;;){
      switch(step.action){
        case 'keep':case 'done': return;
        case 'close':
          // The close itself must not block the V stop timer.
          owned.connection?.newBrowserCDPSession().then(c=>c.send('Browser.close')).catch(()=>{});
          break;
        case 'term': if(!owned.exited)owned.child.kill('SIGTERM');break;
        case 'kill': if(!owned.exited)owned.child.kill('SIGKILL');break;
        case 'cleanup':{
          assert.ok(owned.exited);
          const dir=owned.dir;
          for(let attempt=0;;){
            const ids=await helpers(dir);
            const same=await readIdentity(dir)===owned.identity;
            const result=await observe('profile',{same,helpers:!!ids.length});
            if(result.action==='wait'){await delay(80);continue}
            assert.equal(result.action,'remove');
            if(ids.length)console.warn('Browser: processes '+ids.join(', ')+' still run on private profile');
            assert.equal(await readIdentity(dir),owned.identity);
            try {await rm(dir,{recursive:true})}catch(err){
              if(++attempt>5)throw err;
              await observe('retry');await delay(100);continue;
            }
            live=undefined;
            assert.equal((await observe('removed')).action,'done');
            return;
          }
        }
        case 'wait': break;
        default: throw Error('Unexpected V stop instruction '+step.action);
      }
      if(!owned.exited)await delay(25);
      step=await observe(owned.exited?'exit':'tick');
    }
  }
  async function launch(){
    const dir=await mkdtemp(join(tmpdir(),'vroom-chromium-'));
    const identity=await readIdentity(dir);
    const args=['--headless=new','--disable-gpu','--disable-background-networking',
      '--disable-dev-shm-usage','--no-first-run','--no-default-browser-check',
      '--no-proxy-server','--host-resolver-rules=MAP * ~NOTFOUND','--use-mock-keychain',
      '--remote-debugging-address=127.0.0.1','--remote-debugging-port=0','--user-data-dir='+dir,'about:blank'];
    const env={HOME:dir,TMPDIR:tmpdir(),PATH:process.env.PATH,SystemRoot:process.env.SystemRoot};
    // Use self-contained stand-ins for the two failures before DevTools.
    const child=mode?spawn(process.execPath,['-e',mode==='exits'?'process.exit(1)':'setTimeout(()=>{},60000)'],{stdio:'ignore',env}):
      spawn(exe,args,{stdio:'ignore',env});
    const entry=live={child,dir,identity,exited:false};
    const exited=()=>{entry.exited=true};
    child.once('error',()=>{if(!child.pid)exited()});
    child.once('exit',exited);
    await appendFile(launches,child.pid+' --user-data-dir='+dir+'\n',{mode:0o600});
    const until=performance.now()+18000;
    while(!finished && !entry.exited && performance.now()<until){
      const ready=await readFile(join(dir,'DevToolsActivePort'),'utf8').catch(()=>'');
      const [port,route]=ready.split('\n');
      if(/^\d{1,5}$/.test(port)&&/^\/devtools\/browser\/[a-f0-9-]+$/.test(route)){
        entry.connection=await chromium.connectOverCDP('ws://127.0.0.1:'+port+route,{timeout:5000});
        if(!finished&&!entry.exited){
          assert.equal((await observe('ready')).action,'keep');
          return;
        }
        break;
      }
      await delay(10);
    }
    if(!finished&&!entry.exited)throw Error('Browser: timed out waiting for DevTools');
    throw Error(finished?ended:'Browser: Chromium exited before it answered on DevTools');
  }
  async function acquire(){
    if(live?.exited)await drain(await observe('exit'));
    const choice=await observe('acquire');
    if(choice.action==='refused')throw Error(finished?ended:'Browser: page unavailable');
    try{
      if(choice.action==='launch')await launch();
      else assert.equal(choice.action,'reuse');
      const owner=live;
      const ctx=await owner.connection.newContext({serviceWorkers:'block'});
      await ctx.route('**/*',r=>r.abort());
      const page=await ctx.newPage();
      return {
        evaluate:async expression=>{
          try {return await page.evaluate(expression)}
          catch(err){
            if(!owner.connection.isConnected()||owner.exited){
              if(live===owner)await serialize(async()=>{
                if(live===owner)await drain(await observe(owner.exited?'exit':'failed'));
              });
              throw Error('DevTools socket closed');
            }
            throw err;
          }
        },
        close:()=>serialize(async()=>{
          if(live!==owner)return;
          await ctx.close();
          await drain(await observe('release',{page:choice.page}));
        })
      };
    }catch(err){
      if(live)await drain(await observe(live.exited?'exit':finished?'finish':'failed'));
      throw finished?Error(ended):err;
    }
  }
  return {
    start:()=>serialize(acquire),
    get idle(){return !live},
    signal(pid,signal){
      assert.ok(live&&!live.exited&&live.child.pid===pid);
      assert.ok(['SIGSTOP','SIGKILL'].includes(signal));
      return live.child.kill(signal);
    },
    async finish(){
      finished=true;
      await serialize(async()=>drain(await observe('finish')));
    },
    async disconnect(){
      try {await this.finish()}
      finally{
        if(live&&!live.exited)onExit();
        policy.stdin.end();
        assert.deepEqual(await done,[0,null]);
        process.removeListener('exit',onExit);
        process.removeListener('SIGTERM',interrupted);
      }
    }
  };
}
