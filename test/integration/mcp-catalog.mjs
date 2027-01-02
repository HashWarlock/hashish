import assert from 'node:assert/strict';
import {execFile} from 'node:child_process';
import {createHash} from 'node:crypto';
import {once} from 'node:events';
import {mkdtempSync,rmSync} from 'node:fs';
import {createServer} from 'node:http';
import {tmpdir} from 'node:os';
import {join,resolve} from 'node:path';
import test from 'node:test';
import {promisify} from 'node:util';

const windows=process.platform==='win32';
const program=resolve(process.env.HASHISH_MCP_FIXTURE || (windows?'bin/mcp-catalog.exe':'bin/mcp-catalog'));
const env=windows?{SystemRoot:process.env.SystemRoot,Path:process.env.PATH}:{};
const sha=value=>createHash('sha256').update(value).digest('hex');
const schema=(key,type)=>({type:'object',required:[key],properties:{[key]:{type}},additionalProperties:false});
const component={name:'lookup',description:'Verify a component',inputSchema:schema('id','integer')};
const status=name=>({name,description:'Review Billing',inputSchema:schema('product','string')});
const blocked={name:'blocked',inputSchema:{}};
const messages=new Set();

async function openPeer(t,product) {
  let stage=0,round=0,pending=false,withdrawn=false;
  const calls=[],errors=[];
  function exchange({method,id,jsonrpc,params}) {
    assert.equal(jsonrpc,'2.0');
    if(method==='notifications/initialized'){
      assert.equal(stage,1);
      assert.equal(id,undefined);
      stage=2;
      return;
    }
    assert.equal(typeof id,'string');
    assert.ok(id && !messages.has(id));
    messages.add(id);
    if(method==='initialize'){
      assert.equal(stage,0);
      assert.equal(params.clientInfo.name,'hashish-vroom');
      assert.equal(params.protocolVersion,'2025-11-25');
      assert.deepEqual(params.capabilities,{});
      stage=1;
      return {protocolVersion:params.protocolVersion,serverInfo:{name:product,version:'1'},
        capabilities:{tools:{listChanged:true}},instructions:'Read selected products.'};
    }
    assert.equal(stage,2);
    if(method==='tools/list') {
      if(product==='gateway'){
        assert.deepEqual(params,{});
        return {tools:[blocked,status(withdrawn?'release':'lookup')]};
      }
      const tools=[component,{name:'a_b',inputSchema:{}},{name:'a-b',inputSchema:{}}];
      if(round%2)tools.reverse();
      if(!pending){
        assert.deepEqual(params,{});
        pending=true;
        return {tools:tools.slice(0,1),nextCursor:'second/'+round};
      }
      assert.deepEqual(params,{cursor:'second/'+round});
      pending=false;
      round++;
      return {tools:tools.slice(1)};
    }
    assert.equal(method,'tools/call');
    assert.equal(pending,false);
    calls.push(params.name);
    let text;
    if(product==='billing'){
      assert.deepEqual(params,{name:'lookup',arguments:{id:7}});
      text='Component ready';
    }else{
      assert.deepEqual(params,{name:withdrawn?'release':'lookup',arguments:{product:'Billing'}});
      text=withdrawn?'Billing approved':'Billing in review';
      withdrawn=true;
    }
    return {content:[{type:'text',text}],_meta:{private:'Do not forward'}};
  }
  const server=createServer(async (req,res)=>{
    try {
      assert.equal(req.url,'/mcp');
      assert.equal(req.method,'POST');
      assert.equal(req.headers['content-type'],'application/json');
      assert.equal(req.headers.authorization,undefined);
      assert.equal(req.headers['mcp-protocol-version'],'2025-11-25');
      let wire='';
      for await(const piece of req)wire+=piece;
      const request=JSON.parse(wire);
      const result=exchange(request);
      if(result===undefined)res.writeHead(202).end();
      else res.writeHead(200,{'Content-Type':'application/json'}).end(JSON.stringify({jsonrpc:'2.0',id:request.id,result}));
    } catch(e) {
      errors.push(e);
      res.writeHead(400).end();
    }
  });
  server.listen(0,'127.0.0.1');
  await once(server,'listening');
  t.after(()=>new Promise(done=>server.close(done)));
  return {port:String(server.address().port),calls,errors};
}

test('Two MCP peers refresh colliding, paged catalogs across private Vroom turns',async t=>{
  const root=mkdtempSync(join(tmpdir(),'vroom-catalog-'));
  t.after(()=>rmSync(root,{recursive:true,force:true}));
  const billing=await openPeer(t,'billing');
  const gateway=await openPeer(t,'gateway');
  const {stdout,stderr}=await promisify(execFile)(program,[billing.port,gateway.port,root],
    {cwd:root,env,windowsHide:true,timeout:30000}).catch(e=>{
      if(billing.errors.length || gateway.errors.length)throw billing.errors[0]??gateway.errors[0];
      throw Error('Billing calls '+JSON.stringify(billing.calls)+', gateway calls '+JSON.stringify(gateway.calls)+'\n'+e.stderr);
    });
  assert.equal(stderr,'');
  assert.deepEqual([...billing.errors,...gateway.errors],[]);
  const [listing,script,...answers]=stdout.trim().split(/\r?\n/);
  const declarations=JSON.parse(listing);
  const alias='Product_API_'+sha('billing').slice(0,6);
  const suffix=raw=>'mcp__'+alias+'__a_b_'+sha(alias+'\0'+raw).slice(0,8);
  const expected=['mcp__Product_API__lookup','mcp__'+alias+'__lookup',suffix('a_b'),suffix('a-b')];
  assert.deepEqual(declarations.map(row=>row.name),expected.sort());
  assert.deepEqual(declarations.find(row=>row.name==='mcp__Product_API__lookup').parameters,status('lookup').inputSchema);
  assert.deepEqual(declarations.find(row=>row.name==='mcp__'+alias+'__lookup').parameters,component.inputSchema);
  assert.deepEqual(answers,['Billing in review','Billing approved']);
  const {api,rows,result}=JSON.parse(script);
  assert.deepEqual(rows,[['billing','mcp__'+alias]]);
  assert.ok(api.includes('tools.mcp__'+alias+'__lookup(args: { id: number })'));
  assert.ok(!api.includes('mcp__Product_API__lookup') && !api.includes('a_b') && !api.includes('blocked'));
  assert.deepEqual(result,{content:[{type:'text',text:'Component ready'}]});
  // Script and direct call. Reopening the script must not send a third request.
  assert.deepEqual(billing.calls,['lookup','lookup']);
  assert.deepEqual(gateway.calls,['lookup','release']);
});
