// A private pipe simulates the authenticated page's browser interaction.
// Never log the URL, redirect, credentials or output of a failed child.
import {strict as assert} from 'node:assert';
import {spawn} from 'node:child_process';
import {createHash,randomBytes} from 'node:crypto';
import {once} from 'node:events';
import {createServer} from 'node:http';
import {mkdtempSync,readdirSync,readFileSync,realpathSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join,resolve} from 'node:path';
import {createInterface} from 'node:readline';
import {isolatedKeyring} from './keyring.mjs';

const https='https://vroom.example.org/x/pi.auth/callback';
const local='http://127.0.0.1:8127/callback';
const windows=process.platform==='win32';
const fixture=resolve(process.env.HASHISH_MCP_FIXTURE || (windows?'bin/mcp-catalog.exe':'bin/mcp-catalog'));

export async function oauthClient(t){
  const home=realpathSync(mkdtempSync(join(tmpdir(),'vroom-mcp-')));
  const env=process.platform==='linux'?await isolatedKeyring(t,home):
    windows?{SystemRoot:process.env.SystemRoot,Path:process.env.PATH}:{};
  t.after(()=>rmSync(home,{recursive:true,force:true,maxRetries:5}));
  const who=randomBytes(32).toString('hex');
  const times=[];
  async function run(server,mode,browse,custom=false){
    const endpoint=new URL(server.url);
    assert.equal(endpoint.hostname,'127.0.0.1');
    const at=process.hrtime.bigint();
    const child=spawn(fixture,['--oauth',who,endpoint.port,mode,custom?'custom':'standard'],{
      cwd:home,windowsHide:true,timeout:60000,env:{...env,LD_LIBRARY_PATH:process.env.LD_LIBRARY_PATH??''},
    });
    const finished=once(child,'close');
    let seen=0,checked=false,unexpected=false;
    const sensitive=['access-1','refresh-1','access-2','refresh-2','code_verifier','code_challenge'];
    child.stderr.on('data',()=>{unexpected=true});
    try {
      for await(const line of createInterface({input:child.stdout,crlfDelay:Infinity})){
        if(line==='Checked OAuth' && !checked){checked=true;continue}
        assert.ok(!checked && line.startsWith('Open ') && !!browse && ++seen===1,'Unexpected sign-in output');
        const address=new URL(line.slice(5));
        assert.ok(address.origin===endpoint.origin && address.pathname==='/authorize' && !address.hash);
        const query=address.searchParams;
        assert.equal(query.get('code_challenge_method'),'S256');
        assert.equal(query.get('response_type'),'code');
        assert.equal(query.get('resource'),server.url);
        assert.equal(query.get('redirect_uri'),mode==='loopback'?local:https);
        assert.ok(/^[\da-f]{64}$/.test(query.get('state')) && /^[\w-]{43}$/.test(query.get('code_challenge')));
        assert.ok(!query.has('code_verifier') && !query.has('client_secret'));
        sensitive.push(query.get('state'),query.get('code_challenge'));
        const back=new URL(await browse(address.href));
        if(mode==='issuer')back.searchParams.set('iss','https://wrong.example.org');
        if(mode==='denied'){
          back.searchParams.delete('code');
          back.searchParams.set('error','access_denied');
        }
        child.stdin.end(back.href+'\n');
      }
    } finally {
      child.stdin.end();
      await finished;
    }
    assert.deepEqual(await finished,[0,null],'MCP OAuth process failed at '+mode);
    assert.ok(checked && !unexpected && seen===Number(!!browse),'Unexpected diagnostics at '+mode);
    const data=join(home,'.hashstack');
    for(const item of readdirSync(data,{withFileTypes:true})){
      if(!item.isFile())continue;
      const bytes=readFileSync(join(data,item.name));
      assert.ok(!sensitive.some(s=>bytes.includes(s)),'Private OAuth value persisted in product data');
    }
    times.push({mode,elapsedNs:Number(process.hrtime.bigint()-at)});
  }
  return {run,times};
}

// Reuse the same vault and product across V process restarts. The
// provider and the browser helper are Pi's own pinned test functions.
export async function upstreamOAuth(t,oauthMcp,browse,reference){
  const {run,times}=await oauthClient(t);
  const rounds=[],requests=[];
  const oauthOnly=trace=>trace.filter(line=>line!=='GET /authorize' && !line.endsWith(' /mcp'));
  for(const config of [{},{metadataAt:'/meta/mcp'},{rejectHttpsRegistration:true}]){
    const server=await oauthMcp(config);
    try{
      if(config.metadataAt){
        await run(server,'paste',browse,true);
        assert.deepEqual(server.trace.slice(0,2),['GET /mcp','GET /meta/mcp']);
        await run(server,'logout',null,true);
        await run(server,'empty',null,true);
      }else if(config.rejectHttpsRegistration){
        await run(server,'declined');
        assert.equal(server.registrationRequests(),1);
        assert.equal(server.registrations(),0);
        await run(server,'loopback',browse);
        await run(server,'logout');
      }else{
        await run(server,'setup');
        await run(server,'viewer');
        assert.equal(server.registrationRequests(),0);
        for(const phase of ['cancel','abort','withdraw','supersede','issuer','denied']){
          await run(server,phase,browse);
          assert.equal(server.exchanges(),0,phase);
        }
        server.trace.length=0;
        await run(server,'browser',browse);
        assert.equal(server.trace[0],'GET /mcp');
        const sign=oauthOnly(server.trace);
        assert.deepEqual(sign,reference[0].requests);
        requests.push(sign);
        assert.equal(server.exchanges(),1);
        await run(server,'resume');
        server.expire();
        server.trace.length=0;
        await run(server,'rotate');
        requests.push(sign.concat(oauthOnly(server.trace)));
        assert.deepEqual(requests.at(-1),reference[1].requests);
        assert.equal(server.refreshes(),1);
        await run(server,'resume');
        server.expire();
        server.refuseRefresh();
        server.trace.length=0;
        await run(server,'refuse');
        requests.push(sign.concat(oauthOnly(server.trace)));
        assert.deepEqual(requests.at(-1),reference[2].requests);
        await run(server,'empty');
      }
      assert.equal(server.exchanges(),1);
      rounds.push([server.registrationRequests(),server.registrations(),server.exchanges(),server.refreshes()]);
    }finally{await server.close()}
  }
  assert.deepEqual(rounds,[[7,7,1,1],[1,1,1,0],[2,1,1,0]]);
  console.log('MCP provider checks',JSON.stringify({rounds,requests,times}));
}

// Faults that the reference provider does not emit. Every destination
// is local. A second listener detects any unapproved discovery or redirect.
export async function oauthFailures(t){
  const {run,times}=await oauthClient(t);
  let unexpected=0,issue='',origin='',seen=[],proof='',redirect='',version=1;
  const listen=async handle=>{
    const listener=createServer(handle);
    await new Promise(ok=>listener.listen(0,'127.0.0.1',ok));
    t.after(()=>new Promise(ok=>{listener.closeAllConnections();listener.close(ok)}));
    return 'http://127.0.0.1:'+listener.address().port;
  };
  const other=await listen((req,res)=>{unexpected++;res.writeHead(404).end()});
  const meta='/.well-known/oauth-protected-resource/mcp';
  const issuer='/.well-known/oauth-authorization-server';
  origin=await listen(async(req,res)=>{
    const json=(data,code=200)=>res.writeHead(code,{'content-type':'application/json'}).end(JSON.stringify(data));
    try{
      seen.push(req.method+' '+req.url);
      let raw='';
      for await(const chunk of req)raw+=chunk;
      if(req.url!=='/mcp')assert.ok(!req.headers.authorization);
      if(req.url==='/mcp' && req.method==='GET'){
        assert.ok(!req.headers.authorization && !raw);
        const target=issue==='challenge'?other:origin;
        const value='Bearer resource_metadata="'+target+meta+'"'+(issue==='scope'?', scope="more"':'');
        return res.writeHead(401,{'www-authenticate':issue==='ambiguous'?[value,value]:value}).end();
      }
      if(req.url===meta){
        if(issue==='redirect')return res.writeHead(302,{location:other+'/meta'}).end();
        if(issue==='large')return json({filler:'x'.repeat(76000)});
        return json({resource:origin+(issue==='resource'?'/other':'/mcp'),
          authorization_servers:[issue==='unlisted'?other:origin]});
      }
      if(req.url===issuer)return json({
        issuer:issue==='issuer'?other:origin,
        authorization_endpoint:origin+'/authorize',token_endpoint:(issue==='token-url'?other:origin)+'/token',
        registration_endpoint:origin+'/register',response_types_supported:['code'],
        code_challenge_methods_supported:[issue==='plain'?'plain':'S256'],
        token_endpoint_auth_methods_supported:['none'],authorization_response_iss_parameter_supported:true,
      });
      if(req.url==='/register'){
        const data=JSON.parse(raw);
        assert.equal(data.token_endpoint_auth_method,'none');
        assert.deepEqual(data.redirect_uris,[https]);
        if(issue==='client-secret')data.client_secret='unused';
        if(issue==='redirect-uri')data.redirect_uris=[local];
        return json({...data,client_id:'test-client'},201);
      }
      if(req.url==='/token'){
        const body=new URLSearchParams(raw);
        assert.equal(body.get('client_id'),'test-client');
        assert.equal(body.get('resource'),origin+'/mcp');
        if(body.get('grant_type')==='authorization_code'){
          assert.equal(body.get('redirect_uri'),redirect);
          assert.equal(body.get('code'),'fixture-code');
          assert.ok(proof===createHash('sha256').update(body.get('code_verifier')).digest('base64url'));
          if(issue==='exchange')return json({error:'invalid_grant',error_description:'private provider failure'},400);
          if(issue==='type')return json({access_token:'unused',token_type:'Basic'});
          return json({access_token:'access-1',token_type:'Bearer',refresh_token:'refresh-1'});
        }
        assert.equal(body.get('grant_type'),'refresh_token');
        assert.ok(body.get('refresh_token')==='refresh-1');
        if(issue==='outage')return json({error:'temporarily_unavailable'},503);
        if(issue==='ambiguous-grant')return json({error:'invalid_grant',access_token:'unused'},400);
        if(issue==='refuse')return json({error:'invalid_grant'},400);
        // RFC 6749 permits omitting the refresh token in a refresh reply.
        version++;
        return json({access_token:'access-'+version,token_type:'Bearer'});
      }
      assert.ok(req.url==='/mcp' && req.method==='POST');
      assert.ok(req.headers.authorization==='Bearer access-'+version);
      if(['outage','ambiguous-grant','refuse','rotate'].includes(issue) && seen.length===1)
        return res.writeHead(401,{'www-authenticate':'Bearer'}).end();
      const {method,id,params}=JSON.parse(raw);
      let result;
      if(method==='initialize')result={protocolVersion:'2025-06-18',serverInfo:{name:'demo',version:'1'},capabilities:{tools:{}}};
      else if(method==='notifications/initialized')return res.writeHead(202).end();
      else if(method==='tools/list')result={tools:[{name:'echo',inputSchema:{type:'object',properties:{text:{type:'string'}}}}]};
      else{
        assert.equal(method,'tools/call');
        assert.equal(params.arguments.text,'checked');
        result={content:[{type:'text',text:'checked'}]};
      }
      return json({jsonrpc:'2.0',id,result});
    }catch{
      unexpected++;
      res.writeHead(500).end();
    }
  });
  const server={url:origin+'/mcp'};
  const browse=async link=>{
    const q=new URL(link).searchParams;
    proof=q.get('code_challenge');
    redirect=q.get('redirect_uri');
    return redirect+'?state='+q.get('state')+'&code=fixture-code'+
      (issue==='missing-issuer'?'':'&iss='+encodeURIComponent(origin));
  };
  const discovery=['GET /mcp','GET '+meta,'GET '+issuer,'POST /register','POST /token'];
  const series=[];
  await run(server,'setup');
  for(const [fault,n] of [['challenge',1],['ambiguous',1],['scope',1],['redirect',2],['resource',2],
    ['unlisted',2],['large',2],['issuer',3],['token-url',3],['plain',3],['client-secret',4],
    ['redirect-uri',4],['missing-issuer',4],['exchange',5],['type',5]]){
    issue=fault;seen=[];
    const returned=n===5 || fault==='missing-issuer';
    await run(server,returned?'exchange-failed':'blocked',returned?browse:null);
    assert.equal(unexpected,0,fault);
    assert.deepEqual(seen,discovery.slice(0,n),fault);
    series.push([fault,n]);
  }
  for(const fault of ['browser','outage','ambiguous-grant','rotate','refuse','empty']){
    issue=fault;seen=[];
    const step=fault==='ambiguous-grant'?'outage':fault;
    await run(server,step,fault==='browser'?browse:null);
    assert.equal(unexpected,0,fault);
    const echo=Array(5).fill('POST /mcp');
    const refresh=['POST /mcp','POST /token'];
    const calls=fault==='empty'?[]:fault==='browser'?discovery.concat(echo):fault==='rotate'?refresh.concat(echo):refresh;
    assert.deepEqual(seen,calls,fault);
    series.push([fault,seen.length]);
  }
  console.log('MCP OAuth safety',JSON.stringify({series,unexpected,times}));
}
