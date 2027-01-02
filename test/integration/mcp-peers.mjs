// Test the exact transport, sanitized process environment and the real
// system vault with a fresh random identity and synthetic bearer for each run.
import assert from 'node:assert/strict';
import {spawn,spawnSync} from 'node:child_process';
import {createHash,randomBytes} from 'node:crypto';
import {once} from 'node:events';
import {createInterface} from 'node:readline';
import {chmodSync,copyFileSync,mkdirSync,mkdtempSync,readdirSync,readFileSync,realpathSync,rmSync,writeFileSync} from 'node:fs';
import {createServer} from 'node:http';
import {tmpdir} from 'node:os';
import {join,resolve} from 'node:path';
import test from 'node:test';
import {isolatedKeyring} from './keyring.mjs';
import {oauthFailures} from './mcp-oauth.mjs';
import './mcp-lifetime.test.mjs';

const windows=process.platform==='win32';
const program=resolve(process.env.HASHISH_MCP_FIXTURE || (windows?'bin/mcp-catalog.exe':'bin/mcp-catalog'));
const worker=resolve(process.env.HASHISH_MCP_STDIO || (windows?'bin/mcp-stdio.exe':'bin/mcp-stdio'));
const base=windows?{SystemRoot:process.env.SystemRoot,Path:process.env.PATH}:{};
const random=()=>randomBytes(32).toString('hex');

function homeFor(t){
  const home=realpathSync(mkdtempSync(join(tmpdir(),'vroom-peer-')));
  t.after(()=>rmSync(home,{recursive:true,force:true,maxRetries:5}));
  return home;
}
async function probe(home,type,endpoint,mode,env,secret=''){
  const child=spawn(program,['--peers',type,random(),endpoint,mode],{
    cwd:home,windowsHide:true,timeout:mode==='benchmark'?60000:18000,
    env:{...env,HASHISH_PARENT_TEST:'private-parent',HASHISH_EXTENSIONS_DIR:home,LD_LIBRARY_PATH:process.env.LD_LIBRARY_PATH},
  });
  const finished=once(child,'close');
  let stdout='',stderr='';
  child.stdout.setEncoding('utf8').on('data',s=>{stdout+=s});
  child.stderr.setEncoding('utf8').on('data',s=>{stderr+=s});
  child.stdin.end(secret?secret+'\n':'');
  const [code,signal]=await finished;
  assert.ok(!secret || !(stdout+stderr).includes(secret),'Credential reached diagnostics');
  assert.ok(!/private diagnostic|private-parent/.test(stdout+stderr),'Private peer text escaped');
  assert.equal(signal,null,mode);
  assert.equal(code,0,mode+' probe failed');
  assert.equal(stderr,'');
  const lines=stdout.trim().split(/\r?\n/);
  assert.equal(lines.pop(),'Checked '+mode);
  if(mode==='benchmark'){
    const ns=JSON.parse(lines.shift());
    assert.equal(ns.length,100);
    assert.ok(ns.every(n=>Number.isSafeInteger(n) && n>0));
    const sorted=ns.toSorted((a,b)=>a-b);
    console.log('MCP peer timing',type,JSON.stringify({warmup:10,samples:100,
      p50Ns:sorted[49],p95Ns:sorted[94],p99Ns:sorted[98],ns}));
  }
  assert.equal(lines.length,0);
}

test('A pinned MCP executable runs with private pipes and current grants',async t=>{
  const home=homeFor(t);
  const image=join(home,windows?'ext.mcp-review.exe':'ext.mcp-review');
  copyFileSync(worker,image);
  chmodSync(image,0o700);
  // Check that the installed program starts without the parent's PATH or
  // shared libraries before exercising V's digest and private process gates.
  const launch=spawnSync(image,[],{
    cwd:home,env:windows?{SystemRoot:base.SystemRoot,LC_ALL:'C'}:{LC_ALL:'C'},
    encoding:'utf8',timeout:5000,windowsHide:true,
    input:JSON.stringify({jsonrpc:'2.0',id:'probe',method:'initialize'})+'\n',
  });
  assert.ifError(launch.error);
  assert.equal(launch.status,0,'Isolated stdio fixture failed to start');
  assert.equal(launch.stderr,'');
  const response=JSON.parse(launch.stdout);
  assert.equal(response.id,'probe');
  assert.equal(response.result.protocolVersion,'2025-06-18');
  const pin='sha256:'+createHash('sha256').update(readFileSync(image)).digest('hex');
  await probe(home,'stdio','sha256:'+random(),'invalid',base);
  for(const mode of ['ready','exit','duplicate','overflow','stall','benchmark'])await probe(home,'stdio',pin,mode,base);
});

test('HTTP MCP binds the system credential, protocol and session to one approved destination',
  {skip:process.env.HASHISH_TEST_KEYSTORE!=='1'},async t=>{
  const home=homeFor(t);
  const env=process.platform==='linux'?await isolatedKeyring(t,home):base;
  let mode='',secret='',methods=[],faults=[],session='';
  const server=createServer(async(req,res)=>{
    try{
      assert.equal(req.url,'/mcp');
      assert.equal(req.method,'POST');
      assert.ok(req.headers.authorization==='Bearer '+secret,'Expected the synthetic current credential');
      assert.equal(req.headers['content-type'],'application/json');
      assert.equal(req.headers.accept,'application/json, text/event-stream');
      let body='';
      for await(const piece of req)body+=piece;
      assert.ok(!body.includes(secret) && !body.includes(session),'Private data in RPC body');
      const {method,id,params}=JSON.parse(body);
      methods.push(method);
      let result={};
      if(method==='initialize'){
        assert.equal(req.headers['mcp-protocol-version'],undefined);
        assert.equal(req.headers['mcp-session-id'],undefined);
        if(mode==='redirect'){res.writeHead(307,{location:'/other'}).end();return}
        if(mode==='challenge'){res.writeHead(401,{'www-authenticate':'Bearer'}).end();return}
        result={protocolVersion:'2025-06-18',serverInfo:{name:'peer',version:'1'},capabilities:{tools:{}}};
        res.setHeader('Mcp-Session-Id',mode==='double-session'?[session,'other']:session);
      }else{
        assert.equal(req.headers['mcp-protocol-version'],'2025-06-18');
        assert.ok(req.headers['mcp-session-id']===session,'Unbound session');
        if(method==='notifications/initialized'){res.writeHead(202).end();return}
        if(method==='tools/list'){
          if(mode==='expired'){res.writeHead(404).end();return}
          if(mode==='wrong-session')res.setHeader('Mcp-Session-Id','other');
          if(mode==='oversize'){res.writeHead(200,{'content-type':'application/json'}).end(' '.repeat(262145));return}
          result={tools:[{name:'hidden',inputSchema:{}},{name:'echo',inputSchema:{type:'object',
            properties:{text:{type:'string'}},required:['text']}}]};
        }else{
          assert.equal(method,'tools/call');
          assert.equal(params.name,'echo');
          if(mode==='uncertain'){req.socket.destroy();return}
          assert.equal(params.arguments.text,'Release ready');
          const text=mode==='echo-token'?secret:mode==='echo-session'?session:params.arguments.text;
          result={content:[{type:'text',text}],_meta:{private:true}};
        }
      }
      const payload=JSON.stringify({jsonrpc:'2.0',id:mode==='wrong-id'?'wrong':id,result});
      if(mode==='event' || mode==='malformed-event'){
        const record=': heartbeat\r\nevent: message\r\ndata: '+payload+'\r\n\r\n';
        res.writeHead(200,{'content-type':'text/event-stream; charset=utf-8'}).end(mode==='event'?record:record+record);
      }else{
        res.writeHead(200,{'content-type':mode==='media'?'text/html':'application/json; charset=utf-8'}).end(payload);
      }
    }catch(e){faults.push(e);res.writeHead(400).end()}
  });
  server.listen(0,'127.0.0.1');
  await once(server,'listening');
  t.after(()=>new Promise(done=>server.close(done)));
  const port=String(server.address().port);
  for(mode of ['close','ready','event','replace','restore','erase','redirect','challenge','wrong-id','wrong-session',
    'double-session','media','expired','oversize','malformed-event','uncertain','echo-token','echo-session','benchmark']){
    methods=[];
    faults=[];
    secret=random();
    session=random();
    await probe(home,'http',port,mode,env,secret).catch(e=>{throw faults[0]??e});
    assert.deepEqual(faults,[]);
    const expected=['initialize','notifications/initialized','tools/list','tools/list','tools/call','tools/list'];
    if(mode==='benchmark'){
      assert.deepEqual(methods,expected.slice(0,3).concat(Array(110).fill(['tools/list','tools/call']).flat()));
      continue;
    }
    const count=mode==='close'?0:['ready','event'].includes(mode)?6:['uncertain','echo-token','echo-session'].includes(mode)?5:
      ['replace','restore','erase','wrong-session','expired','oversize'].includes(mode)?3:1;
    assert.deepEqual(methods,expected.slice(0,count),mode);
  }
});

// Independent process observation, including between reload and re-enable.
// No real machine configuration, network services or credentials are used.
test('An MCP files lock survives worker reload and an old offer cannot restart a process',async t=>{
  const home=homeFor(t);
  const image=join(home,windows?'ext.mcp-files.exe':'ext.mcp-files');
  copyFileSync(worker,image);
  chmodSync(image,0o700);
  const pids=join(home,'pids');
  mkdirSync(pids,{mode:0o700});
  writeFileSync(join(home,'mcp.json'),JSON.stringify({mcpServers:{fake:{command:'ext.mcp-files'}}}),{mode:0o600});
  writeFileSync(join(home,'project.json'),JSON.stringify({mcpServers:{fake:{enabled:false}}}),{mode:0o600});
  const pin='sha256:'+createHash('sha256').update(readFileSync(image)).digest('hex');
  const child=spawn(program,['--files',random(),pin],{
    cwd:home,windowsHide:true,timeout:60000,
    env:{...base,HASHISH_PARENT_TEST:'private-parent',HASHISH_EXTENSIONS_DIR:home,LD_LIBRARY_PATH:process.env.LD_LIBRARY_PATH??''}
  });
  const finished=once(child,'close');
  const expected=[
    ['echo',1,1], ['off',0,1], ['reload',0,1], ['on',1,2],
    ['project-off',0,2], ['project-release',1,3], ['lost-work',0,3],
    ['late-read',0,3], ['denied',0,3], ['reissued',1,4],
    ['exit',0,4], ['recovery',1,5], ['cancelled',0,5], ['close',0,5]
  ];
  function observe(){
    const ids=readdirSync(pids);
    const alive=ids.filter(id=>{
      assert.match(id,/^[1-9][0-9]*$/);
      try {process.kill(Number(id),0);return true}
      catch (e) {if(e.code!=='ESRCH')throw e; return false}
    });
    return [alive.length,ids.length];
  }
  let stderr='';
  child.stderr.setEncoding('utf8').on('data',s=>{stderr+=s});
  const got=[];
  const timings=[];
  let start=process.hrtime.bigint();
  try{
    for await (const line of createInterface({input:child.stdout,crlfDelay:Infinity})){
      const at=process.hrtime.bigint();
      timings.push(Number(at-start));
      const row=[line,...observe()];
      assert.deepEqual(row,expected[got.length],'MCP process checkpoint '+line);
      got.push(row);
      start=process.hrtime.bigint();
      child.stdin.write('continue\n');
    }
  } finally {
    child.stdin.end();
    await finished;
  }
  assert.equal(stderr,'','MCP file probe failed after '+(got.at(-1)?.[0]??'startup'));
  assert.deepEqual(await finished,[0,null]);
  assert.deepEqual(got,expected);
  assert.deepEqual(observe(),[0,5]);
  console.log('MCP file lifecycle',JSON.stringify({steps:got,elapsedNs:timings}));
});

// OAuth is a synthetic, machine-bound adapter. The registry, HTTP client,
// product store and isolated native vault cross five process boundaries.
test('Workspace sign-in rotates after 401 without replay and survives a process restart',
  {skip:process.env.HASHISH_TEST_KEYSTORE!=='1'},async t=>{
  const home=homeFor(t);
  const env=process.platform==='linux'?await isolatedKeyring(t,home):base;
  const who=random(), initial=random(), replacement=random(), refresh=random();
  const privateValues=[initial,replacement,refresh];
  const checkpoints=[];
  let phase='',expected='',methods=[],failed=false;
  const server=createServer(async(req,res)=>{
    try{
      assert.equal(req.method,'POST');
      assert.equal(req.url,'/mcp');
      assert.ok(expected!=='' && req.headers.authorization==='Bearer '+expected,'Unexpected credential');
      let text='';
      for await(const piece of req)text+=piece;
      assert.ok(!privateValues.some(value=>text.includes(value)));
      const {method,id,params}=JSON.parse(text);
      methods.push(method);
      let result;
      if(method==='initialize'){
        if(phase==='rotate' && methods.length===6){
          expected=replacement;
          res.writeHead(401,{'www-authenticate':'Bearer'}).end();
          return;
        }
        result={protocolVersion:'2025-06-18',serverInfo:{name:'workspace',version:'1'},capabilities:{tools:{}}};
      }else if(method==='notifications/initialized'){
        res.writeHead(202).end();
        return;
      }else if(method==='tools/list'){
        result={tools:[{name:'echo',inputSchema:{type:'object',properties:{text:{type:'string'}},required:['text']}}]};
      }else{
        assert.equal(method,'tools/call');
        assert.equal(params.name,'echo');
        if(params.arguments.text==='first'){
          assert.ok(methods.length===5);
          expected=phase==='rotate'?initial:'';
          res.writeHead(401,{'www-authenticate':'Bearer'}).end();
          return;
        }
        assert.equal(params.arguments.text,'explicit');
        assert.equal(phase,'rotate');
        result={content:[{type:'text',text:'explicit'}]};
      }
      res.writeHead(200,{'content-type':'application/json'}).end(JSON.stringify({jsonrpc:'2.0',id,result}));
    }catch{
      failed=true;
      res.writeHead(400).end();
    }
  });
  server.listen(0,'127.0.0.1');
  await once(server,'listening');
  t.after(()=>new Promise(done=>server.close(done)));
  const calls=['initialize','notifications/initialized','tools/list','tools/list','tools/call'];
  for(phase of ['start','rotate','refuse','logout','closed']){
    const at=process.hrtime.bigint();
    expected=phase==='rotate'?initial:phase==='refuse'?replacement:'';
    methods=[];
    const child=spawn(program,['--workspace',who,String(server.address().port),phase],{
      cwd:home,windowsHide:true,timeout:60000,env:{...env,LD_LIBRARY_PATH:process.env.LD_LIBRARY_PATH??''}
    });
    const done=once(child,'close');
    let output='',error='';
    child.stdout.on('data',chunk=>{output+=chunk});
    child.stderr.on('data',chunk=>{error+=chunk});
    child.stdin.end(privateValues.join('\n')+'\n');
    const exit=await done;
    assert.ok(!privateValues.some(token=>(output+error).includes(token)),'Credential in diagnostics');
    assert.deepEqual(exit,[0,null],'Workspace process failed at '+phase);
    assert.ok(error==='' && output.trim()==='Workspace '+phase);
    assert.ok(!failed,'Unexpected HTTP request');
    assert.deepEqual(methods,phase==='rotate'?calls.concat('initialize',calls):phase==='refuse'?calls:[]);
    const folder=join(home,'.hashstack');
    for(const item of readdirSync(folder,{withFileTypes:true})){
      if(!item.isFile())continue;
      const bytes=readFileSync(join(folder,item.name));
      assert.ok(!privateValues.some(token=>bytes.includes(token)),'Credential in workspace');
    }
    checkpoints.push({phase,requests:methods.length,calls:methods.filter(m=>m==='tools/call').length,
      elapsedNs:Number(process.hrtime.bigint()-at)});
  }
  console.log('MCP workspace sign-in',JSON.stringify(checkpoints));
});

test('OAuth protects discovery, registration and refresh across restarts',
  {skip:process.env.HASHISH_TEST_KEYSTORE!=='1'},oauthFailures);
