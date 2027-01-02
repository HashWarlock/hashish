// Execute the pinned tool page registrations, components and test callbacks
// using the same host adapters as the other isolated React comparisons.
import assert from 'node:assert/strict';
import {source as part,renderCases} from './lib-pinned-react.mjs';
import {source,save,evaluate} from './lib-pinned-roam.mjs';

const h='plugins/harness/';
const specs=[
  ['harness','PlacesToolsKind','PLACES_SWITCHES','places','pi__things__workspace__'],
  ['vcs','ReviewToolsKind','REVIEW_SWITCHES','tools','pi__vcs__tools__'],
  ['control','PluginToolsKind','PLUGIN_SWITCHES','tools','pi__control__plugins__'],
  ['terminals','TerminalToolsKind','TERMINAL_SWITCHES','tools','pi__terminals__tools__'],
  ['docs','DocsToolsKind','DOCS_SWITCHES','tools','pi__docs__tools__'],
  ['agent-to-agent','MessagesKind','A2A_SWITCHES','messages','pi__agent_to_agent__messages__']
];
const show=spec=>{
  const [plugin,kind,keys,suffix]=spec;
  const folder='plugins/'+plugin+'/';
  const contract=folder+(plugin==='harness'?'places-kind':'contract')+'.ts';
  const install=part(folder+'web.tsx','switchesPage(self, '+kind+',','\n\t});')+'\n});';
  return `
const ${kind}={name:"pi.${plugin}.${suffix}"};
{
  const self={};
  ${part(contract,'export const '+keys+' =',';')};
  ${part(folder+'messages.ts','export const messages =')}
  ${install}
}
${['docs','agent-to-agent'].includes(plugin)?'extra.push('+kind+');':''}`;
};
const fragment=`
${part(h+'tool-switches.ts','export const MANAGE =',';')};
${part('src/api/v1/web/action.ts','export function useAction(')}
${part('src/things/overridden-start.ts','export function useOverriddenStart')}
${part(h+'messages.ts','export const messages =')}
${part(h+'manage-row.tsx','export function ManageRow(')}
${part(h+'tool-switches-page.tsx','export function switchesPage')}
${specs.map(show).join('\n')}
${part('test/agent-tool-pages.stand-ins.test.tsx','const pi = ids.workspace(')}
`;
const {titles,observed}=await renderCases('agent-tool-pages-frame.tsx',fragment);
assert.equal(titles.length,4);
assert.equal(observed.length,6);

// Exercise every single-switch change through the pinned store and worker.
// A management operation and a plugin operation can share a suffix.
const block=(file,start,end)=>{
  const code=source(h+file+'.ts'),i=code.indexOf(start),j=end?code.indexOf(end,i+1):code.length;
  assert.ok(i>=0&&j>i);return code.slice(i,j);
};
let store,give;
const MANAGE='manage';
const {serveToolSwitches}=evaluate(block('tool-switches-server','export function serveToolSwitches'),
  {MANAGE,thingServer:(_,k,impl)=>{store=impl;}},'{serveToolSwitches}');
const {switchOf}=evaluate(block('tool-switches','export function switchOf'),{},'{switchOf}');
const {switchedTools}=evaluate(block('tool-switches-worker','function withTick(','const Applies ='),
  {MANAGE,switchOf,thingHarness:(_,k,fn)=>{give=fn;},managedPart:off=>({manage:!off.includes(MANAGE)}),
    againWhen:()=>{},forbidden:Error,until:async signal=>{signal.value.kind='live';}},'{switchedTools}');
let total=0;
for(const entry of observed) {
  const spec=specs.find(([plugin,,,suffix])=>entry.kind==='pi.'+plugin+'.'+suffix);
  const order=entry.frames[0].flatMap(g=>g.rows.map(r=>r.name));
  assert.equal(order.pop(),MANAGE);
  const tools=order.map(verb=>({name:spec[4]+verb,execute:()=>verb}));
  const off={value:[]};
  const values={at:()=>({value:off,update:async fn=>{off.value=fn(off.value);}}),
    start:async (_,next)=>{off.value=next;}};
  serveToolSwitches({},entry.kind,order,values);
  const service=store.implement({thing:'tools',self:{derive:([v],fn)=>fn([v.value])}});
  const held={thing:'tools',ref:{granted:new Set(['use']),state:{value:{kind:'live'}},disabled:off}};
  switchedTools({},entry.kind,tools);
  entry.prefix=spec[4];
  entry.transitions=[];
  for(const tool of [...order,MANAGE]){
    await store.making({thing:'tools',input:{disabled:[]}},{});
    const before=give([held]);
    const disabled=await service.switchTool({tool,on:false},{});
    assert.deepEqual(disabled,service.disabled());
    const after=give([held]);
    const removed=before.tools.filter(a=>!after.tools.some(b=>a.name===b.name));
    for(const old of removed)await assert.rejects(old.execute({}, {}, {}),/switched off/);
    entry.transitions.push({tool,removed:removed.map(t=>t.name),manage:after.manage});
    assert.deepEqual(await service.switchTool({tool,on:true},{}),[]);
    total++;
  }
}
assert.equal(total,73);
save('internal/roomplugins/testdata/pi-agent-tool-pages.json',{titles,observed});
console.log(titles.length+' pinned cases, '+observed.length+' settings and override pairs, '+total+' switch transitions');
