// Exercise Pi's server selection, name collision handling and schema generation.
// Read only the pinned Git blobs. No MCP processes, configuration or credentials.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo,mode]=process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length!==4)
  throw Error('Usage: node scripts/vroom-mcp-catalog-conformance.mjs <pi-repository> --check|--write');
const {revision}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[0-9a-f]{40}$/);
function source(path) {
  return execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',revision+':'+path],
    {encoding:'utf8'});
}
function section(text,from,until) {
  const start=text.indexOf(from), end=until?text.indexOf(until,start):text.length;
  assert.ok(start>=0 && end>start,'Missing pinned declaration '+from);
  return text.slice(start,end);
}

const worker=source('apps/roam/plugins/mcp/worker.ts');
const code=source('apps/roam/plugins/mcp/code-mode-tools.ts');
const js=stripTypeScriptTypes([
  source('packages/mcp/src/naming.ts'),
  source('packages/mcp/src/result-schema.ts'),
  section(source('packages/mcp/src/input-schema.ts'),'export function normalizeMcpInputSchema','/** Property names'),
  section(code,'export function namePart','/** The answer'),
  'const withUse = held => held.use;',
  section(worker,'function serversOf(','function pendingNamespace('),
  'export function declare(things){',
  'const entries=serversOf(things).flatMap(({held,use,part})=>{',
  ' const server=held.ref.name.value;',
  ' const namespace=namespaceOf(part,server,"",use.instructions);',
  ' return use.tools.map(row=>({part,tool:row.name,make:name=>({name,namespace,',
  '   ...toolShape(server,{description:"",title:"",...row},row.inputSchema,row.outputSchema)})}));',
  '});',
  section(worker,'const plainOf =','const followed:'),
  'return tools.sort((a,b)=>a.name<b.name?-1:a.name>b.name?1:0);}',
].join('\n'));
assert.deepEqual(js.match(/^import .*$/gm),['import { createHash } from "node:crypto";']);
const {declare}=await import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));
function listed(servers){
  return declare(servers.map(({id,name,alias,instructions,tools,granted})=>({
    thing:id,ref:{name:{value:name}},use:{alias:{value:alias},tools,instructions},
    granted:new Set(granted?['use']:[]),
  })));
}
const lookup={
  name:'lookup',description:'  Find a product  ',
  inputSchema:{properties:{id:{type:'string'}},required:['id'],additionalProperties:false},
  outputSchema:{type:'object',properties:{open:{type:'boolean'}}},
};
const label=name=>({name,inputSchema:{}});
const billing={id:'billing',name:'Billing',alias:'Product / API',granted:true,
  instructions:'Use:\n  Read the product catalog.\nCheck the owner.',tools:[
    lookup,{...label('a-b'),title:'  Staged release  '},label('a_b'),label('🚀 launch'),
    {name:'reference',inputSchema:{type:'object'},outputSchema:{
      type:'object',$defs:{item:{type:'string'}},properties:{default:{$ref:'#/$defs/item'},
        example:{default:{$ref:'#'}},nested:{anyOf:[{$ref:'#'},{$ref:'https://example.org/spec'}]}}}},
  ]};
const gateway={id:'gateway',name:'Product_API',alias:'',granted:true,instructions:'',tools:[
  {...lookup,description:'Gateway status',inputSchema:{type:'object',properties:{status:{type:'integer'}}}},
  label('trace-'+'x'.repeat(80)),
]};
const hidden={...billing,id:'private',granted:false};
const reserved='Product_API_'+listed([billing,gateway]).find(t=>t.description==='Find a product').namespace.name.slice(-6);
const extra={id:'extension',name:reserved,alias:'',granted:true,instructions:'詳細'.repeat(140),tools:[label('lookup')]};
const cases=[
  [billing,gateway,hidden],[gateway,billing],[billing,gateway,extra],
  [{...gateway,alias:'★',tools:[label('run')]},{...billing,alias:'a'.repeat(29)+'--b',tools:[lookup]}],
  [hidden],
].map(servers=>{
  const expected=listed(servers);
  assert.deepEqual(listed(servers.map(s=>({...s,tools:s.tools.toReversed()}))),expected);
  assert.equal(new Set(expected.map(t=>t.name)).size,expected.length);
  assert.ok(expected.every(t=>/^[a-zA-Z0-9_]{1,64}$/.test(t.name)));
  return {servers,expected};
});
assert.ok(cases[0].expected.some(t=>t.name==='mcp__Product_API__lookup' && t.description==='Gateway status'));
assert.ok(cases[1].expected.some(t=>t.name==='mcp__Product_API__lookup' && t.description==='Find a product'));
const path=new URL('../hashish/internal/durable/testdata/pi-mcp-catalog.json',import.meta.url);
const content=JSON.stringify({revision,cases},null,2)+'\n';
if(mode==='--write')writeFileSync(path,content);
else assert.equal(readFileSync(path,'utf8'),content,'Vroom MCP tool declarations changed');
console.log('MCP catalogs',cases.length,'configurations',cases.flatMap(c=>c.expected).length,'declarations in both orders',mode);
