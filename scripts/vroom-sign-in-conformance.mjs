// Exercise Pi's pinned assertion bodies against the V sign-in host.
// Prompt and catcher decisions are compared with the actual Pi modules.
// The HTTP callback goes to a V loopback socket. No providers, real
// accounts or native vaults are exposed to the pinned test code.
import assert from 'node:assert/strict';
import {spawn,execFileSync} from 'node:child_process';
import {createHash} from 'node:crypto';
import {addAbortListener,once} from 'node:events';
import {mkdtempSync,rmSync} from 'node:fs';
import {createServer,request as httpRequest} from 'node:http';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {createInterface} from 'node:readline';
import {source,evaluate} from './lib-pinned-roam.mjs';

const src=name=>source('plugins/auth/'+name+'.ts');
const {PROBE_FLOW,PROBE_HOST:HTTPS_HOST,ACCEPTS}=evaluate(source('test/plugins/redirect-probe/own.ts'),
  {},'({PROBE_FLOW,PROBE_HOST,ACCEPTS})');
const OAUTH_CALLBACK_PATH='/x/pi.auth/callback';
assert.match(src('contract.server'),/OAUTH_CALLBACK_PATH = authPlugin\.route\("callback"\)/);
const Original=evaluate(src('oauth-returns'),{addAbortListener},'OAuthReturns');
const needs=evaluate(src('browser-return')+src('attempt-needs'),{},'attemptNeeds');
const catcher=evaluate(src('browser-return')+src('redirect-catcher'),{OAUTH_CALLBACK_PATH},'redirectCatcher');
const temp=mkdtempSync(join(tmpdir(),'vroom-sign-in-'));
const driver=process.env.HASHISH_SIGN_IN_DRIVER??join(temp,'actions');
let stream,child,finished,port,seq=0,operations=0;
async function response(){
  let timer;
  try{
    const line=await Promise.race([stream.next(),new Promise((_,reject)=>{
      timer=setTimeout(()=>reject(Error('V sign-in driver timed out')),15000);
    })]);
    assert.ok(!line.done,'V sign-in driver exited');
    return JSON.parse(line.value);
  }finally{clearTimeout(timer)}
}
async function call(cmd){
  child.stdin.write(JSON.stringify(cmd)+'\n');
  if(cmd.op!=='reset')operations++;
  return response();
}

// Capture the original test callbacks and their suite-local setup.
let before,steps;
const cases=[];
function register(file,scope,start=''){
  before=undefined;
  const code=src('test/'+file+'.test');
  assert.ok(code.includes(start));
  evaluate(code.slice(code.indexOf(start)),{
    assert,describe:(_,cb)=>cb(),beforeEach:cb=>{before=cb},
    it:(name,run)=>cases.push({file,name,run,setup:before}),...scope,
  });
}
register('attempt-needs',{
  attemptNeeds(a,page){
    const expected=needs(a,page);
    const options=x=>x?.others?.map(o=>o.option)??[];
    steps.push([{op:'need',origin:page,working:a?.status==='working',
      waiting:a?.notices.some(n=>n.type==='auth_url')??false,
      prompt:a?.prompt?.type??'',address:a?.prompt?.returnTo??'',
      alternate:a?.chose?.option!==a?.chose?.default,others:options(a?.chose)},
    {ask:!!expected.asking,paste:!!expected.paste,help:expected.offersHelp,
      unreachable:expected.unreachable??'',others:options(expected)}]);
    return expected;
  }
});
class Receiver {
  actual=new Original();
  expect=(...args)=>this.actual.expect(...args);
  receive=arg=>{
    const answer=this.actual.receive(arg);
    steps.push([{op:'receive',...arg,query:arg.query.toString()},answer]);
    return answer;
  };
}
register('redirect-catcher',{
  OAuthReturns:Receiver,OAUTH_CALLBACK_PATH,crypto:{randomUUID:()=>'demo-'+ ++seq},
  redirectCatcher(origin,returns,attempt){
    const take=catcher(origin,returns,attempt);
    return async request=>{
      const picked=await take(request);
      steps.push([{op:'catch',origin,kind:request.accepts.type,path:request.accepts.path??'',
        state:request.state??''},picked?{uri:picked.uri}:{}]);
      if(!picked)return;
      for(const [kind,signal] of [['flow',request.signal],['attempt',attempt]]){
        signal.addEventListener('abort',()=>steps.push([{op:'stop',kind},{}]),{once:true});
      }
      return {...picked,async wait(){
        try{
          const address=await picked.wait();
          steps.push([{op:'wait'},address]);
          return address;
        }catch(error){
          assert.match(error.message,/ended/);
          steps.push([{op:'wait'},'ended']);
          throw error;
        }
      }};
    };
  },
});

// Simulate issuance by the pinned probe's three methods. A server
// start receives no page origin. Only the synthetic HTTPS origin is
// simulated. Requests to the HTTP return path use a real V listener.
let sent;
const local=()=>'127.0.0.1:'+port;
async function begin(method,origin){
  const {type:kind,path}=ACCEPTS[method];
  sent=await call({op:'start',flow:PROBE_FLOW,method,origin,kind,path,state:'state-'+ ++seq});
  return sent.attempt;
}
const start=(method,{host=local()}={})=>begin(method,(host===HTTPS_HOST?'https://':'http://')+host);
function sentTo(id){
  assert.equal(id,sent.attempt);
  return {redirect:new URL(sent.uri),state:sent.state};
}
const adopted=attempt=>call({op:'adopted',attempt,flow:PROBE_FLOW});
async function send(method,path,{host=local(),headers={}}={}){
  const action=call({op:'http'});
  const result=new Promise((resolve,reject)=>{
    const request=httpRequest({hostname:'127.0.0.1',port,agent:false,method,path,headers:{...headers,Host:host}},res=>{
      let body='';
      res.setEncoding('utf8');
      res.on('data',chunk=>{body+=chunk});
      res.on('end',()=>resolve({body,headers:res.headers,status:res.statusCode}));
      res.on('error',reject);
    });
    request.setTimeout(10000,()=>request.destroy(Error('V callback timed out')));
    request.on('error',reject);
    request.end();
  });
  const [reply]=await Promise.all([result,action]);
  assert.equal(reply.headers['cache-control'],'no-store');
  assert.equal(reply.headers['referrer-policy'],'no-referrer');
  assert.ok(!reply.headers.location && !reply.headers['set-cookie']);
  if(method==='HEAD')assert.equal(reply.body,'');
  // Normalize only the product name in the two receipt sentences.
  return {...reply,csp:reply.headers['content-security-policy'],
    body:reply.body.replace(/<p>[^<]+<\/p>/g,p=>p.replaceAll('Vroom','Pi'))};
}
const context={},CredentialSignIns={},ann={person:'ann'};
const probe={
  start:({method})=>begin(method,''),
  cancel:({attempt})=>call({op:'cancel',attempt}),
};
const pi={get port(){return port},host:{root:fn=>fn({get:async()=>probe})}};
const route=src('test/callback-route.test');
register('callback-route',{start,sentTo,adopted,send,createHash,pi,context,CredentialSignIns,ann,
  PROBE_FLOW,HTTPS_HOST,OAUTH_CALLBACK_PATH,
  back:evaluate(route.slice(route.indexOf('function back('),route.indexOf('describe("a start over')),{send},'back'),
},'describe("a start over');

// A disposable in-process store stands in for Secrets. The V host
// decides whether preparation can run, and owns all writes and reads.
const person='ann',otherPerson='leo',thing='board',otherThing='other',Badge='badge',Secrets={};
const flowOf=kind=>'test.'+kind;
const {FLOW,GRANT}=evaluate(src('test/save-sign-in-credential.test').match(/const FLOW = [^\n]+\nconst GRANT = [^\n]+/)[0],
  {flowOf,Board:'board'},'({FLOW,GRANT})');
const MAX_SECRET_VALUE_BYTES=evaluate(source('plugins/secrets/contract.server.ts')
  .match(/export const MAX_SECRET_VALUE_BYTES = [^;]+;/)[0],{},'MAX_SECRET_VALUE_BYTES');
const signIns={
  async start({flow,method,thing}){
    this.attempt=await call({op:'finish',flow,method,thing,value:JSON.stringify(GRANT)});
    return this.attempt.attempt;
  },
  async hold({flow,credential}){
    return (await call({op:'hold',flow,value:JSON.stringify(credential)})).attempt;
  },
};
const vault={w:{host:{root:fn=>fn({get:async key=>{
  if(key===CredentialSignIns)return signIns;
  assert.equal(key,Secrets);
  return Secrets;
}})}}};
async function saveSignInCredential(dest,prepare){
  let answer=await call({op:'save',...dest});
  if('prepare' in answer){
    const {value,metadata}=await prepare(JSON.parse(answer.prepare));
    answer=await call({op:'prepare',value:JSON.stringify(value),metadata:JSON.stringify(metadata)});
  }
  if('refused' in answer)throw Object.assign(Error(answer.refused),{code:'invalid',reason:answer.refused});
  return {token:answer.token,metadata:JSON.parse(answer.metadata)};
}
register('save-sign-in-credential',{context,CredentialSignIns,person,otherPerson,thing,otherThing,FLOW,
  Badge,flowOf,GRANT,MAX_SECRET_VALUE_BYTES,vault,Secrets,saveSignInCredential,within:()=>{},
  until:async (result,check)=>assert.ok(check(result)),unexpected:()=>assert.fail('Unexpected preparation'),
  refused:(promise,code,reason)=>assert.rejects(promise,{code,reason}),
  bindings:thing=>call({op:'bindings',flow:FLOW,thing}),
  withSecret:async (_,{thing,token},use)=>use(Buffer.from(await call({op:'read',flow:FLOW,thing,token}))),
},'describe("saving a sign-in credential');

// Pi's own HTTP stand-in issues the code and tokens. Only the test
// transport maps V's requests to this ephemeral loopback origin. The
// public API requires approved HTTPS origins for both endpoints.
const fake=source('test/radius-stand-in.ts');
const startOAuthRadius=evaluate(fake.slice(0,fake.indexOf('export async function signInRadius('))
  +fake.slice(fake.indexOf('function send(')),{createServer},'startOAuthRadius');
const RADIUS='pi.providers.radius',CredentialSignIn={};
let radius,login,credential;
async function gateway(message,issue){
  const {request,form}=await call(message);
  assert.equal(request,radius.gateway+(issue?'/v1/oauth/token':'/v1/oauth'));
  const init={redirect:'manual'};
  if(issue){
    const fields=new URLSearchParams(form);
    const shown=new URL(login.url).searchParams;
    assert.equal(fields.get('redirect_uri'),shown.get('redirect_uri'));
    assert.equal(fields.get('client_id'),'pi-gateway');
    assert.equal(shown.get('code_challenge_method'),'S256');
    assert.equal(shown.get('scope'),'gateway offline_access');
    const verifier=fields.get('code_verifier');
    assert.match(verifier,/^[a-zA-Z0-9._~-]{43,128}$/);
    assert.equal(createHash('sha256').update(verifier).digest('base64url'),shown.get('code_challenge'));
    assert.ok(!login.url.includes(verifier));
    Object.assign(init,{method:'POST',headers:{'content-type':'application/x-www-form-urlencoded'},body:form});
  }else assert.equal(form,'');
  const reply=await fetch(request,init);
  return call({op:'gateway',value:await reply.text()+'\n'+reply.status});
}
const radiusPage={
  async start({flow,method,way}){
    assert.equal(flow,RADIUS);
    assert.equal(method,'oauth');
    assert.equal(way.option,'browser');
    login=await gateway({op:'radius',origin:radius.gateway},false);
    return login.attempt;
  },
};
const radiusServer={
  get port(){return port},
  client:async()=>({get:async()=>radiusPage}),
  host:{root:fn=>fn({get:async()=>({adopt:async ({attempt,flow})=>{
    assert.equal(flow,RADIUS);
    assert.equal(attempt,login.attempt);
    const grant=credential;
    credential=undefined;
    return {credential:grant};
  }})})},
};
register('radius-redirect',{
  context,CredentialSignIn,CredentialSignIns,pi:radiusServer,ann,RADIUS,OAUTH_CALLBACK_PATH,
  // Resolve this accessor at execution, after starting the stand-in.
  radius:{get oauth(){return radius.oauth}},
  async attemptOf(done){
    const attempt={attempt:login.attempt,status:credential?'done':'working',
      notices:[{type:'auth_url',url:login.url}]};
    assert.ok(done(attempt));
    return attempt;
  },
  async fetch(url,opts){
    if(url.origin===radius.gateway){
      assert.equal(url.pathname,'/oauth/authorize');
      assert.equal(opts.redirect,'manual');
      return fetch(url,opts);
    }
    assert.equal(url.origin,'http://'+local());
    assert.equal(url.pathname,OAUTH_CALLBACK_PATH);
    const reply=await send('GET',url.pathname+url.search);
    credential=await gateway({op:'exchange',attempt:login.attempt},true);
    assert.equal(credential.gateway,radius.gateway);
    assert.ok(credential.expires>Date.now() && credential.expires<=Date.now()+3540000);
    return new Response(reply.body,{status:reply.status});
  },
},'describe("Radius');

try{
  assert.equal(cases.length,26);
  if(!process.env.HASHISH_SIGN_IN_DRIVER)execFileSync('.tools/v/v',
    ['-cc','gcc','-cflags','-pipe','-o',driver,'hashish/internal/auth/sign_in_replay_test.v'],{stdio:'inherit'});
  child=spawn(driver,[],{env:{PATH:process.env.PATH,LD_LIBRARY_PATH:process.env.LD_LIBRARY_PATH,
    HASHISH_SIGN_IN_REPLAY:'1'},stdio:['pipe','pipe','inherit']});
  finished=once(child,'exit');
  stream=createInterface({input:child.stdout})[Symbol.asyncIterator]();
  port=Number((await response()).port);
  assert.ok(port>0 && port<=65535);
  for(const {file,name,setup,run} of cases){
    steps=[];
    await call({op:'reset'});
    if(file==='radius-redirect')radius=await startOAuthRadius();
    await setup?.();
    await run();
    for(const [action,expected] of steps)assert.deepEqual(await call(action),expected,name);
    console.log('ok',file,name);
  }
  child.stdin.end();
  assert.deepEqual(await finished,[0,null]);
  console.log('Matched',cases.length,'Pi sign-in tests across five files and',operations,'V actions.');
}finally{
  child?.kill();
  await radius?.close();
  rmSync(temp,{recursive:true,force:true});
}
