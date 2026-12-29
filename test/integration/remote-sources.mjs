// Real npm view and git ls-remote against isolated metadata servers.
import assert from 'node:assert/strict';
import {execFile,execFileSync} from 'node:child_process';
import {existsSync,mkdtempSync,readFileSync,rmSync,writeFileSync} from 'node:fs';
import {createServer as plain} from 'node:http';
import {createServer as tls} from 'node:https';
import {tmpdir} from 'node:os';
import {dirname,join,resolve} from 'node:path';
import {promisify} from 'node:util';

const program=resolve(process.argv[2]??(process.platform==='win32'?'bin/remote-source.exe':'bin/remote-source'));
const git=execFileSync(process.platform==='win32'?'where.exe':'which',['git'],{encoding:'utf8'}).trim().split(/\r?\n/)[0];
const npm=['../lib/node_modules/npm/bin/npm-cli.js','node_modules/npm/bin/npm-cli.js']
  .map(s=>resolve(dirname(process.execPath),s)).find(p=>existsSync(p));
assert.ok(npm);
const tmp=mkdtempSync(join(tmpdir(),'vroom-source-'));
const cert=join(tmp,'cert.pem'), key=join(tmp,'key.pem'), config=join(tmp,'test.cnf');
const host='127.0.0.1';
const logs=[];
const secret='fixture-inaccessible-description';
const first='1'.repeat(40),next='2'.repeat(40),tag='3'.repeat(40),peeled='4'.repeat(40);
const listen=server=>new Promise((res,rej)=>server.once('error',rej).listen(0,host,()=>res(server.address().port)));
const servers=[];
try {
  writeFileSync(config,'[req]\nprompt=no\ndistinguished_name=name\nx509_extensions=v3\n[name]\nCN=127.0.0.1\n[v3]\nsubjectAltName=IP:127.0.0.1\nbasicConstraints=critical,CA:TRUE\n');
  execFileSync('openssl',['req','-x509','-newkey','rsa:2048','-nodes','-days','1','-config',config,
    '-keyout',key,'-out',cert],{stdio:'pipe'});
  const registry=plain((req,res)=>{
    logs.push(req.url);
    assert.equal(req.headers.authorization,undefined);
    res.setHeader('content-type','application/json');
    if(req.url!=='/billing'){
      res.writeHead(403);res.end(JSON.stringify({error:secret}));return;
    }
    const versions=Object.fromEntries([['1.0.0','*'],['1.3.0','^1.12.0'],['1.4.0','^2.0.0']].map(([version,peer])=>[
      version,{name:'billing',version,peerDependencies:{'@earendil-works/pi-roam':peer},
        dist:{tarball:'https://invalid.invalid/do-not-fetch.tgz'}}
    ]));
    res.end(JSON.stringify({name:'billing','dist-tags':{latest:'1.3.0'},versions}));
  });
  servers.push(registry);
  const origin=tls({key:readFileSync(key),cert:readFileSync(cert)},(req,res)=>{
    logs.push(req.url);
    assert.equal(req.headers.authorization,undefined);
    res.setHeader('content-type','text/plain');
    if(req.url.startsWith('/releases/app/info/refs')){
      res.end(`${first}\trefs/heads/main\n${next}\trefs/heads/next\n${tag}\trefs/tags/v1\n${peeled}\trefs/tags/v1^{}\n`);
    }else if(req.url==='/releases/app/HEAD'){
      res.end('ref: refs/heads/main\n');
    }else{
      res.writeHead(403);res.end(secret);
    }
  });
  servers.push(origin);
  const npmPort=await listen(registry),gitPort=await listen(origin);
  const gitSource=`git:${host}:${gitPort}/releases/app `;
  const {stdout,stderr}=await promisify(execFile)(program,[git,process.execPath,npm,cert,String(npmPort),String(gitPort)],{
    timeout:110000,encoding:'utf8',cwd:tmp,env:{...process.env,NPM_TOKEN:secret,GIT_CONFIG_COUNT:'1',
      GIT_CONFIG_KEY_0:'http.extraHeader',GIT_CONFIG_VALUE_0:'Authorization: Bearer '+secret}
  });
  assert.ok(!stdout.includes(secret)&&!stderr.includes(secret));
  assert.deepEqual(stdout.trim().split(/\r?\n/),[
    'npm:billing 1.3.0','npm:billing 1.3.0','Remote plugin source unavailable',
    'Remote plugin source is not approved',gitSource+first,gitSource+peeled,
    gitSource+next,'No matching remote plugin version','Remote plugin source unavailable'
  ]);
  assert.ok(logs.includes('/billing')&&logs.includes('/missing')&&!logs.includes('/private'));
  assert.ok(logs.some(s=>s.startsWith('/releases/private/info/refs')));
  assert.ok(logs.every(s=>/^\/(billing|missing|releases\/(app|private)\/(info\/refs(\?service=git-upload-pack)?|HEAD))$/.test(s)));
  console.log('Vroom remote sources passed 9 lookups, including two inaccessible sources and one policy denial.');
} finally {
  for(const server of servers) server.close();
  rmSync(tmp,{recursive:true,force:true});
}
