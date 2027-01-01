// Execute the MCP naming and declaration logic from the reviewed Git tree.
// The V catalog and worker traces use the same reference implementation.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {stripTypeScriptTypes} from 'node:module';
import {revision} from './lib-pinned-roam.mjs';

const repo=process.argv[2];
function source(path) {
  return execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',revision+':'+path],
    {encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}});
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
export function listed(servers){
  return declare(servers.map(({id,name,alias,instructions,tools,granted})=>({
    thing:id,ref:{name:{value:name}},use:{alias:{value:alias},tools,instructions},
    granted:new Set(granted?['use']:[]),
  })));
}
