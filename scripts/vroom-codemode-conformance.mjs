// Compare the reviewed Pi functions under the pinned source. The scripts
// are fixture inputs for V. Never evaluate a supplied script as JavaScript.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';
import {toolReference} from './vroom-tool-loop-reference.mjs';

const [repo,mode]=process.argv.slice(2);
if(!repo||!['--check','--write'].includes(mode)||process.argv.length!==4)
  throw Error('Usage: node scripts/vroom-codemode-conformance.mjs <pi-repository> --check|--write');
const {pi,revision}=await toolReference(repo);
assert.equal(revision,'24110871cb139a4a4cfb77fcec32cc6ceb147708');
const read=path=>execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',revision+':packages/'+path+'.ts'],{
  encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'},
});
const durable=path=>read('durable/'+path);
const src=durable('src/codemode/codemode');
const tool=durable('src/harness/tool');
const status=durable('src/codemode/nested-status');
const test=durable('test/codemode-park-restart.test');
const block=(s,start)=>{
  const i=s.indexOf(start),j=s.indexOf('\n}',i);
  assert.ok(i>=0 && j>i);
  return s.slice(i,j+2);
};
const replay=tool.match(/if \((replay === "safe" && tool\?\.replay === "safe")\) \{/)[1];
const ts=[
  read('codemode/src/names'),read('codemode/src/source'),
  src.match(/^export const CODEMODE_TOOL_NAME = .*;$/m)[0],
  durable('src/codemode/models').match(/^export const CODEMODE_INTERNAL_PREFIX = .*;$/m)[0],
  block(status,'export function parkedStatus('),
  block(src,'async function scriptOnlyHint('),
  block(src,'function sameJson('),
  'export {scriptOnlyHint,sameJson};',
  'export const recover=(replay,tool)=>'+replay+';',
].join('\n');
const js=stripTypeScriptTypes(ts,{mode:'strip'});
assert.doesNotMatch(js,/^\s*import\b/m);
const ref=await import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));
const yes=[false,true],scopes=[];
function resolve(model,script,enabled,granted){
  const callers=[...(model?['model']:[]),...(script?['tools']:[])];
  const ext={name:'fixture',tools:[...(enabled?[{name:'codemode',callers:['model']}]:[]),
    ...(granted?[{name:'grep',callers}]:[])]};
  return pi.resolveAgent(undefined,{installed:()=>[ext],extension:()=>ext},{},e=>{throw e});
}
for (const model of yes)for(const script of yes)for(const enabled of yes)for(const granted of yes){
  const agent=resolve(model,script,enabled,granted);
  const offered=n=>agent.tools.some(t=>t.name===n);
  scopes.push([+model,+script,+enabled,+granted,+offered('grep'),
    +(offered('codemode')&&agent.callable.some(t=>t.name==='grep'))]);
}
const hint=(await ref.scriptOnlyHint({name:'grep'},{diagnostics:[{code:'tool_unavailable'}]},
  {agent:async()=>resolve(false,true,true,true)},{})).diagnostics[0].message;
assert.ok(durable('test/codemode.test').includes(hint));
const policies=[];
for(const saved of yes)for(const now of yes)
  policies.push([+saved,+now,+ref.recover(saved?'safe':'unsafe',{replay:now?'safe':'unsafe'})]);
const interrupted=tool.match(/const message = .Tool \$\{call\.name\} (was interrupted and may have partially run)/)[1];
const states=['sleeping','waiting','pending','running','terminal','completing'];
const parked=states.filter(ref.parkedStatus);
const catalog=['get-file','writeFile','set_limit','set-limit','mcp__docs__fetch','2fa'];
const names=['getFile','get_file','WRITE_FILE','writeFile','setlimit','set_limit','set-limit','mcpDocsFetch','2fa','_fa','other']
  .map(q=>[q,ref.findToolNamed(catalog.map(name=>({name})),q)?.name??'']);
const timeouts=[-1,0,1,1000,3600000,2147483647,2147483648].map(n=>{
  let parsed=-1;
  try { parsed=ref.parseCodemodeSource('// @options: '+JSON.stringify({timeout_ms:n})+'\nreturn await tools.read({});').options.timeoutMs }
  catch(e){ assert.match(e.message,/timeout_ms/) }
  return [n,parsed];
});
const equalities=[['{}','{}'],['{"x":1,"y":2}','{"y":2,"x":1}'],['{"x":1}','{"x":true}'],
  ['[1,2]','[2,1]'],['{"x":null}','{}'],['{"id":"a"}','{"id":"b"}']].map(([left,right])=>
  ({left,right,same:ref.sameJson(JSON.parse(left),JSON.parse(right))}));
const script=test.match(/const SCRIPT = \x60([^\x60]+)\x60;/)[1];
const unsafe=test.match(/\x60(try \{ return await tools\.charge[^\x60]+)\x60/)[1];
const expected=JSON.parse(test.match(/text: '(\["fast p","gated a","gated b"\])'/)[1]);
assert.equal(ref.parseCodemodeSource(script).options.timeoutMs,3600000);
assert.ok(test.includes('expect(chat.counters.effects.get("c")).toBe(1)'));
assert.ok(test.includes('toEqual({ p: 1, a: 1, b: 1 })'));
const fixture={revision,scopes,hint,policies,interrupted,parked,catalog,names,timeouts,equalities,script,unsafe,expected};
const file=new URL('../hashish/internal/durable/testdata/pi-codemode.json',import.meta.url);
const text=JSON.stringify(fixture,null,2)+'\n';
if(mode==='--check') assert.equal(readFileSync(file,'utf8'),text);
else writeFileSync(file,text);
console.log('Durable code mode',2*scopes.length,'caller decisions,',policies.length,'replay policies and two reference scripts');
