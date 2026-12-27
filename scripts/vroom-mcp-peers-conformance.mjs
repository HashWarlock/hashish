// Exercise the exact pinned HTTP headers, session capture and JSON-RPC line
// reader. No server is contacted. All credentials and messages are synthetic.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';
const [repo,mode]=process.argv.slice(2);
if(!repo || !['--check','--write'].includes(mode) || process.argv.length!==4)
  throw Error('Usage: node scripts/vroom-mcp-peers-conformance.mjs <pi-repository> --check|--write');
const {revision}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[0-9a-f]{40}$/);
function source(file) {
  return execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',
    revision+':packages/mcp/src/'+file+'.ts'],{encoding:'utf8'});
}
function section(text,from,to){
  const start=text.indexOf(from),end=to?text.indexOf(to,start):text.length;
  assert.ok(start>=0 && end>start,'Missing pinned section '+from);
  return text.slice(start,end);
}
const http=source('transports/streamable-http');
const definitions=stripTypeScriptTypes([
  source('protocol/jsonrpc'),
  'const DEFAULT_MAX_MESSAGE_BYTES=262144;',
  section(source('transports/lines'),'const DEFAULT_MAX_STDERR_BYTES'),
  section(http,'function contentType(','\n}'),'}',
  'export class Session { options={}; stateless=false; protocolVersion; sessionIdValue;',
  section(http,'private buildHeaders(','private async checkResponse('),
  '}', 'export {contentType};',
].join('\n'));
assert.doesNotMatch(definitions,/^import /m);
const {JsonRpcLineReader,Session,contentType}=await import('data:text/javascript;base64,'+Buffer.from(definitions).toString('base64'));
const transport=new Session();
const extra={'content-type':'application/json',accept:'application/json, text/event-stream'};
const first=Object.fromEntries(transport.buildHeaders(extra,'synthetic'));
transport.captureSession(new Response(null,{headers:{'Mcp-Session-Id':'sample-id'}}));
transport.protocolVersion='2025-06-18';
const next=Object.fromEntries(transport.buildHeaders(extra,'new'));
const media=['application/json','Application/JSON; charset=utf-8','text/event-stream','text/Event-stream; charset=utf-8','text/html'].map(raw=>{
  const type=contentType(new Response(null,{headers:{'Content-Type':raw}}));
  return {raw,kind:type==='application/json'?1:type==='text/event-stream'?2:0};
});
assert.equal(first.authorization,'Bearer synthetic');
assert.equal(next['mcp-session-id'],'sample-id');
assert.equal(next['mcp-protocol-version'],'2025-06-18');
const payload=JSON.stringify({jsonrpc:'2.0',id:'review',result:{text:'Billing ✓'}});
const lines=[];
for(const text of [payload+'\n',payload+'\r\n',payload,'{broken}\n',payload.replace('"2.0"','"1.0"')+'\n']){
  const bytes=Buffer.from(text);
  let reference;
  for(let cut=0;cut<=bytes.length;cut++){
    const events=[];
    const reader=new JsonRpcLineReader({onMessage:m=>events.push(m),onError:()=>events.push(null)});
    reader.readStdout(bytes.subarray(0,cut));
    reader.readStdout(bytes.subarray(cut));
    reader.end();
    assert.equal(events.length,1);
    if(cut===0)reference=events;
    else assert.deepEqual(events,reference);
  }
  lines.push({wire:text,valid:reference[0]!==null,cuts:bytes.length+1});
}
assert.deepEqual(lines.map(row=>row.valid),[true,true,false,false,false]);
const path=new URL('../hashish/internal/mcpclient/testdata/pi-mcp-peers.json',import.meta.url);
const data=JSON.stringify({revision,first,next,media,lines},null,2)+'\n';
if(mode==='--write')writeFileSync(path,data);
else assert.equal(readFileSync(path,'utf8'),data,'MCP transport expectations changed');
console.log('MCP transports',media.length,'content types',lines.reduce((n,l)=>n+l.cuts,0),'byte splits',mode);
