// Execute the MCP naming and declaration logic from the reviewed Git tree.
// The V catalog and worker traces use the same reference implementation.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {stripTypeScriptTypes} from 'node:module';
import {revision,evaluate} from './lib-pinned-roam.mjs';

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
  'export function declare(things,linked){',
  'const entries=serversOf(things).flatMap(({held,use,part})=>{',
  ' const server=held.ref.name.value;',
  ' const namespace=namespaceOf(part,server,"",use.instructions);',
  ' return use.tools.map(row=>({part,tool:row.name,make:name=>({name,namespace,...(linked?{thing:held.thing}:{}),',
  '   ...toolShape(server,{description:"",title:"",...row},row.inputSchema,row.outputSchema)})}));',
  '});',
  section(worker,'const plainOf =','const followed:'),
  'return tools.sort((a,b)=>a.name<b.name?-1:a.name>b.name?1:0);}',
].join('\n'));
assert.deepEqual(js.match(/^import .*$/gm),['import { createHash } from "node:crypto";']);
const {declare}=await import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));
export function listed(servers,linked=false){
  return declare(servers.map(({id,name,alias,instructions,tools,granted})=>({
    thing:id,ref:{name:{value:name}},use:{alias:{value:alias},tools,instructions},
    granted:new Set(granted?['use']:[]),
  })),linked);
}

// Follow the original code-mode renderer and Things resolver. Only the
// installed tools enter these projections, never an endpoint or credential.
export function workerViews(){
  const names=evaluate(source('packages/codemode/src/names.ts'),{},'{toCodemodeIdentifier,pendingNamespaceOf,findToolNamed}');
  const declarations=evaluate(source('packages/codemode/src/declarations.ts'),names,
    '{describeToolOutput,renderToolSample,resolveSchemaRef}');
  const catalog=evaluate(source('packages/codemode/src/discovery.ts'),{...names,...declarations},
    '{discover,codemodeSection}');
  const parts=source('apps/roam/plugins/harness/agent-tools.ts');
  const describe=source('packages/durable/src/codemode/describe.ts');
  const methods=evaluate([
    section(describe,'export function namespacesOf(', '/**'),
    section(parts,'export function toolNamespaces(', '/**'),
    section(parts,'export function toolsIn(', '/**'),
  ].join('\n'),{},'{toolNamespaces,toolsIn}');
  const {firstConnect}=evaluate(section(source('apps/roam/plugins/mcp/own.ts'),
    'export function firstConnect(', '/**'),{},'{firstConnect}');
  const {mcpServerSummary}=evaluate(source('packages/mcp/src/naming.ts'),{},'{mcpServerSummary}');
  const {namePart,namespaceOf}=evaluate(section(code,'export function namePart','/** Whether'),
    {mcpServerSummary},'{namePart,namespaceOf}');
  const pendingNamespace=evaluate(section(worker,'function pendingNamespace(', '/**'),
    {firstConnect,namespaceOf},'pendingNamespace');
  const {pendingNamespaces}=evaluate(source('packages/durable/src/harness/namespaces.ts'),{},'{pendingNamespaces}');
  const tool=source('packages/durable/src/harness/tool.ts');
  const {missingTool,resolveTool}=evaluate([
    section(tool,'async function resolveTool(', '/** The call as it runs'),
    section(tool,'async function missingTool(', '/** The tool'),
  ].join('\n'),{...names,pendingNamespaces},'{missingTool,resolveTool}');
  return {
    ...names,...catalog,missingTool,resolveTool,
    connecting(name){
      return pendingNamespace({held:{ref:{name:{value:name}}},part:namePart(name),
        use:{tools:{value:[]},instructions:{value:''},status:{value:{kind:'connecting',problem:null}}}});
    },
    api(tools,namespace){
      const declarations=tools.map(t=>({name:t.name,description:t.description,inputSchema:t.parameters,
        outputSchema:t.structuredOutputSchema,namespace:t.namespace.name}));
      const namespaces=[...new Map(tools.map(t=>[t.namespace.name,t.namespace])).values()];
      return catalog.discover({tools:declarations,namespaces},'api',[namespace]);
    },
    rows(tools,active){
      const scopes=methods.toolNamespaces({extensions:[{tools}],callable:tools});
      return active.filter(s=>scopes.things.has(s.id)).map(s=>({
        name:s.name,toolsIn:methods.toolsIn({thing:s.id},scopes)
      }));
    },
  };
}
