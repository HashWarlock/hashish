// Exercise Pi's server selection, name collision handling and schema generation.
// Read only the pinned Git blobs. No MCP processes, configuration or credentials.
import assert from 'node:assert/strict';
import {listed} from './lib-pinned-mcp-catalog.mjs';
import {save} from './lib-pinned-roam.mjs';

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
save('internal/durable/testdata/pi-mcp-catalog.json',{cases});
console.log('MCP catalogs',cases.length,'configurations',cases.flatMap(c=>c.expected).length,'declarations in both orders',process.argv[3]);
