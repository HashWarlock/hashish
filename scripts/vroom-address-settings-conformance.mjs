// Run only the reviewed, pinned Pi tests, bound to a disposable V editor.
// Nothing in this harness grants a host, publishes a link or resolves DNS.
import assert from 'node:assert/strict';
import {execFileSync,spawn} from 'node:child_process';
import {once} from 'node:events';
import {mkdtempSync,readFileSync,rmSync} from 'node:fs';
import {createServer,request} from 'node:http';
import {tmpdir} from 'node:os';
import {join,resolve} from 'node:path';
import {createInterface} from 'node:readline';
import {evaluate,source,save,revision} from './lib-pinned-roam.mjs';
import {contract,file,hostNameOf,referenceAddress} from './lib-pinned-public-address.mjs';
import {translationReference} from './vroom-translations-reference.mjs';
import {browserTests} from './lib-pinned-address-browser.mjs';

const address='public-address',context={},pi='pi';
const tests={};
async function run(fileName,code,scope){
  const cases=[];
  evaluate(code,{assert,context,describe:(_,fn)=>fn(),it:(name,fn)=>cases.push({name,fn}),...scope});
  for(const {fn} of cases)await fn();
  tests[fileName]=cases.length;
}

async function labels(call){
  const git=(...args)=>execFileSync('git',['--no-replace-objects','-C',process.argv[2],...args],
    {encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}});
  const {projects}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
  const chord=await translationReference(git,revision,projects);
  const plugin=name=>({messages:rows=>chord.defineMessages(name,rows)});
  const publicAddressPlugin=evaluate(file('plugin'),{plugin},'publicAddressPlugin');
  const messages=evaluate(file('messages'),{publicAddressPlugin},'messages');
  const checkCatalog=evaluate(source('test/things/catalog.ts'),{assert,plugin},'checkCatalog');
  await run('messages',file('test/messages.test'),{messages,checkCatalog});
  const own=messages.translations[0].messages;
  const values=Object.keys(own);
  const rendered=await call({op:'labels',values,value:'site.example'});
  const table=Object.fromEntries(values.map((key,i)=>{
    const label=rendered[i];
    assert.ok(label?.length && label!==key);
    if(typeof own[key]==='function')assert.equal(label,messages(key,'site.example'));
    return [key,label];
  }));
  checkCatalog(plugin(messages.namespace).messages({en:table}));
  return table;
}

async function names(call){
  const values=[],expected=[];
  await run('hostName',source('test/host-name.test.ts'),{hostNameOf:typed=>{
    const name=hostNameOf(typed);
    values.push(typed);expected.push(name??'');return name;
  }});
  assert.equal(values.length,17);
  assert.deepEqual(await call({op:'normalize',values}),expected);
  return expected;
}

// The test actor selects a real live V grant. Only projection shapes and
// the loopback HTTP response are adapted to the Pi test server protocol.
async function server(call){
  const {HOSTS_MAX,PublicAddressKind}=contract,admin={role:'admin'};
  const Http={},PublicAddresses={},statuses=[];
  let current=(await call({op:'open',role:'admin',other:['other.example']})).state.view;
  const observed=key=>({get value(){return current[key];}});
  const held={hosts:observed('hosts'),others:observed('others'),async change(delta){
    const reply=await call({op:'change',delta});
    if(reply.denied)throw Object.assign(Error('invalid'),{code:'invalid'});
    current=reply.state.view;
    assert.deepEqual(reply.config.hosts,current.hosts);
    return reply.config.hosts;
  }};
  const http=createServer(async(req,res)=>{
    try{
      const {admit}=await call({op:'admit',value:req.headers.host});
      res.writeHead(admit?200:403).end();
    }catch{res.writeHead(500).end();}
  });
  http.listen(0,'127.0.0.1');
  await once(http,'listening');
  const host={
    async root(fn,_,{principal}){
      const reply=await call({op:'role',role:principal.role});
      assert.equal(reply.denied,false);
      current=reply.state.view;
      return fn({get:async()=>({read:held,edit:reply.state.editable?held:undefined})});
    },
    registry(kind){
      if(kind===Http)return {get value(){return {hosts:new Set([...current.hosts,...current.others])};}};
      assert.equal(kind,PublicAddresses);
      return {get value(){return current.origin?[{kind:'host',origin:current.origin}]:[];}};
    }
  };
  try{
    const code=file('test/server.test');
    await run('server',code.slice(code.indexOf('function editing')),{
      t:{host,port:http.address().port},pi,admin,address,HOSTS_MAX,PublicAddressKind,Http,PublicAddresses,
      person:async(_,options)=>({role:options.role}),withTicks:(hold,tick)=>hold[tick],
      until:(stream,test)=>{const value=stream.value;assert.ok(test(value));return value;},
      within:()=>context,isChordError:(err,code)=>err.code===code,
      request:(options,cb)=>request(options,res=>{statuses.push(res.statusCode);cb(res);}),
    });
    assert.deepEqual(statuses,[403,200,403]);
    return statuses;
  }finally{
    http.close();await once(http,'close');
    await call({op:'close'});
  }
}

// Run the original tool scripts with Pi's actual worker and store. Compare
// every returned result with the V tool call. Pi's test session supplies
// its own elevation wording. V intentionally returns a redacted refusal.
async function worker(call){
  const {read,thing}=referenceAddress([]),identity=x=>x;
  const ref=evaluate(file('worker'),{
    ...contract,hostNameOf,defineFacet:identity,agentTool:()=>'',Workspace:{},defineTool:identity,
    obj:identity,opt:identity,str:identity,arr:identity,PublicAddressId:{},answered:identity,chord:fn=>fn(context),
    invalid:(_,message)=>Error(message),
    getThingWith:async(_,id,tick)=>{
      assert.equal(id,address);
      if(tick==='edit'&&role!=='admin')throw Error('you may read '+id+' but not edit it '+
        '(pi__things__workspace__ask_elevation asks for Admin for your session or a place above it)');
      return {hosts:{value:read().hosts},others:{value:read().others},change:thing.change};
    }
  },'{config:config(),configure:configure()}');
  let role='viewer';
  const results=[];
  await call({op:'open',role});
  const tools={};
  for(const op of ['config','configure']){
    tools['pi__public_address__address__'+op]=async args=>{
      const {address:id,...delta}=args;
      assert.equal(id,address);
      const [outcome,reply]=await Promise.all([Promise.allSettled([ref[op].execute(args,{},context)]),call({op,delta})]);
      const result=outcome[0];
      assert.equal(reply.denied,result.status==='rejected');
      if(reply.denied){results.push('refused');throw result.reason;}
      const actual=op==='config'?reply.config:{hosts:reply.config.hosts};
      assert.deepEqual(actual,result.value);
      results.push(op);
      return actual;
    };
  }
  const script=async code=>{
    // Only literal scripts from the pinned worker test reach this point.
    const AsyncFunction=Object.getPrototypeOf(async()=>{}).constructor;
    try{return await new AsyncFunction('tools','"use strict";\n'+code)(tools);}
    catch(err){if(err.code==='ERR_ASSERTION')throw err;return {error:String(err)};}
  };
  try{
    const code=file('test/worker.test');
    await run('worker',code.slice(code.indexOf('describe(')),{
      address,pi,script,agents:()=>({kind:'agent'}),by:{},
      store:{async setRole(grant){
        role=grant.role;
        assert.equal((await call({op:'role',role})).state.editable,true);
      }}
    });
    assert.equal(results.filter(x=>x==='refused').length,2);
    return results;
  }finally{await call({op:'close'});}
}


const temp=mkdtempSync(join(tmpdir(),'vroom-address-'));
const driver=process.env.HASHISH_ADDRESS_DRIVER??join(temp,process.platform==='win32'?'address.exe':'address');
let child;
try{
  if(!process.env.HASHISH_ADDRESS_DRIVER){
    execFileSync(resolve('.tools/v',process.platform==='win32'?'v.exe':'v'),
      ['-cc','gcc','-cflags','-pipe','-o',driver,'hashish/internal/roomplugins/address_settings_test.v'],{stdio:'inherit'});
  }
  child=spawn(driver,[],{env:{...process.env,HASHISH_ADDRESS_PIPE:'1'},stdio:['pipe','pipe','inherit']});
  const finished=once(child,'exit');
  const stream=createInterface({input:child.stdout})[Symbol.asyncIterator]();
  async function response(){
    let timer;
    try{
      const line=await Promise.race([stream.next(),new Promise((_,reject)=>{
        timer=setTimeout(()=>reject(Error('Address replay timed out')),30000);
      })]);
      assert.ok(!line.done,'V driver exited');
      return JSON.parse(line.value);
    }finally{clearTimeout(timer);}
  }
  assert.equal(await response(),true);
  let pending=Promise.resolve();
  const call=cmd=>pending=pending.then(()=>{
    child.stdin.write(JSON.stringify(cmd)+'\n');
    return response();
  });
  const normalized=await names(call);
  const catalog=await labels(call);
  const statuses=await server(call);
  const calls=await worker(call);
  Object.assign(tests,await browserTests(call,address,catalog));
  child.stdin.end();
  assert.equal((await finished)[0],0);
  assert.deepEqual(tests,{hostName:3,messages:1,server:7,worker:3,parts:2,settings:11,web:2});
  save('internal/roomplugins/testdata/pi-address-settings.json',{tests,normalized,keys:Object.keys(catalog),statuses,calls});
  console.log('Public address',tests,'HTTP',statuses,'agent calls',calls.length,'catalog keys',Object.keys(catalog).length);
}finally{
  if(child && child.exitCode===null)child.kill();
  rmSync(temp,{recursive:true,force:true});
}
