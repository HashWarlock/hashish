// An isolated OpenSSH server, two temporary host keys and a throwaway agent.
// The client private key is generated in memory and passed only to ssh-add.
import assert from 'node:assert/strict';
import {spawn,execFileSync} from 'node:child_process';
import {generateKeyPairSync} from 'node:crypto';
import {once} from 'node:events';
import {existsSync,mkdtempSync,readFileSync,writeFileSync,rmSync} from 'node:fs';
import {createServer} from 'node:net';
import {userInfo} from 'node:os';
import {join,resolve} from 'node:path';
import {createInterface} from 'node:readline';
import {setTimeout as wait} from 'node:timers/promises';

const bin=resolve(process.argv[2]??'bin/ssh-host');
// StrictModes checks each parent up to the account home. Keep the server
// fixture in a fresh private directory there, away from the user's SSH files.
const dir=mkdtempSync(join(userInfo().homedir,'.vroom-host-'));
const env={HOME:dir,PATH:'/usr/bin:/bin',LC_ALL:'C',SSH_AUTH_SOCK:join(dir,'agent')};
const ssh='/usr/bin/ssh',sshd='/usr/sbin/sshd';
const user=userInfo().username;
const logs=[];
const run=(app,args,options={})=>execFileSync('/usr/bin/'+app,args,{encoding:'utf8',env,stdio:['pipe','pipe','pipe'],...options});
const free=createServer();
let port,agent,server,child;
async function end(p) {
  if(!p||p.exitCode!==null||p.signalCode!==null)return;
  const stopped=once(p,'close');
  p.kill();
  await stopped;
}
async function start(key) {
  const config=join(dir,'sshd_config');
  writeFileSync(config,[
    'ListenAddress 127.0.0.1','Port '+port,'HostKey '+join(dir,key),
    'AuthorizedKeysFile '+join(dir,'authorized_keys'),'PidFile '+join(dir,'pid'),
    'AllowUsers '+user,'AuthenticationMethods publickey','PasswordAuthentication no',
    'KbdInteractiveAuthentication no','DisableForwarding yes','PermitTTY no',
    'PermitUserRC no','ForceCommand echo vroom-ready','LogLevel VERBOSE',''
  ].join('\n'));
  const proc=spawn(sshd,['-D','-e','-f',config],{env,stdio:['ignore','ignore','pipe']});
  server=proc;
  let text='';
  proc.stderr.on('data',chunk=>{text+=chunk;logs.push(chunk.toString())});
  for(let i=0;i<400;i++) {
    if(text.includes('Server listening on 127.0.0.1'))return;
    if(proc.exitCode!==null)break;
    await wait(20);
  }
  throw Error('Loopback sshd did not start: '+text.replaceAll(dir,'[fixture]').slice(0,255));
}
try {
  free.listen(0,'127.0.0.1');
  await once(free,'listening');
  port=free.address().port;
  free.close();
  await once(free,'close');
  agent=spawn('/usr/bin/ssh-agent',['-D','-a',env.SSH_AUTH_SOCK],{env,stdio:'ignore'});
  for(let i=0;i<200&&!existsSync(env.SSH_AUTH_SOCK);i++)await wait(25);
  const {privateKey}=generateKeyPairSync('rsa',{modulusLength:2048,privateKeyEncoding:{format:'pem',type:'pkcs1'}});
  run('ssh-add',['-'],{input:privateKey});
  const identity=run('ssh-add',['-L']).trim().split(' ').slice(0,2).join(' ');
  writeFileSync(join(dir,'authorized_keys'),'restrict '+identity+'\n',{mode:0o600});
  for(const key of ['original','replacement'])run('ssh-keygen',['-q','-t','ed25519','-N','','-f',join(dir,key)]);
  const pin=readFileSync(join(dir,'original.pub'),'utf8').trim().split(' ').slice(0,2).join(' ');
  const expected=run('ssh-keygen',['-lf',join(dir,'original.pub')]).split(' ')[1];
  await start('original');
  child=spawn(bin,[ssh,env.SSH_AUTH_SOCK,user,String(port)],{env,stdio:['pipe','pipe','inherit'],timeout:60000});
  const stopped=once(child,'exit');
  const lines=createInterface({input:child.stdout,crlfDelay:Infinity})[Symbol.asyncIterator]();
  child.stdin.write(pin+'\n'+identity+'\n');
  const handshake=async(result)=>{
    const started=performance.now();
    child.stdin.write('connect\n');
    const line=await lines.next();
    assert.equal(line.value,result);
    return Math.round(1000*(performance.now()-started));
  };
  const first=await handshake('verified '+expected);
  await end(server);
  await start('original');
  const second=await handshake('verified '+expected);
  await end(server);
  await start('replacement');
  const changed=await handshake('refused');
  await end(server);
  child.stdin.end();
  assert.deepEqual(await stopped,[0,null]);
  const audit=logs.join('');
  assert.equal((audit.match(/Accepted publickey for /g)??[]).length,2);
  assert.equal((audit.match(/Connection from /g)??[]).length,3);
  console.log('Vroom OpenSSH passed, 2 authenticated connections, changed host key refused before login');
  console.log(JSON.stringify({first_us:first,reconnect_us:second,refusal_us:changed}));
} finally {
  await end(child);
  await end(server);
  await end(agent);
  if(free.listening)free.close();
  rmSync(dir,{recursive:true,force:true});
}
