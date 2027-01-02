// In-process Pi kind hosts for comparison tests. Load the selected hooks,
// Things and Chord from the immutable Git objects. No package installation,
// account, worker process, HTTP listener or provider is involved.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync} from 'node:fs';
import {pathToFileURL} from 'node:url';
import {createRequire,registerHooks,stripTypeScriptTypes} from 'node:module';
import {revision} from './lib-pinned-roam.mjs';

const roam='apps/roam/',api=roam+'src/api/v1/',prefix='kind:/';
const native=new Set(['node:assert/strict','node:crypto','node:fs/promises','node:path','node:os',
  'node:url','node:v8','node:vm','node:sqlite','node:async_hooks','node:timers/promises','node:test',
  'node:util','node:module','node:events','node:buffer','node:zlib','node:fs','node:stream']);
const base=new URL('../test/integration/',import.meta.url);
const local=createRequire(new URL('package.json',base));
function git(args,input){
  return execFileSync('git',['--no-replace-objects','-C',process.argv[2],...args],
    {input,maxBuffer:32000000,env:{...process.env,GIT_NO_LAZY_FETCH:'1'}});
}
const files=new Map();
const roots=['apps/roam/src','apps/roam/plugins/canvas','apps/roam/test/things/kind-hooks.ts',
  ...['agent-make','get-thing','role-fix','harness-part','contract','own'].map(n=>roam+'plugins/harness/'+n+'.ts'),
  'apps/roam/test/until.ts','apps/roam/test/things/catalog.ts','packages/chord/package.json','package-lock.json',
  ...['chord','schema','durable','telemetry'].map(n=>'packages/'+n+'/src')];
const paths=git(['ls-tree','-r','--name-only',revision,'--',...roots]).toString().split('\n')
  .filter(path=>/^[\w./-]+\.(?:ts|json)$/.test(path));
const content=git(['cat-file','--batch'],paths.map(path=>revision+':'+path+'\n').join(''));
let offset=0;
for(const path of paths){
  const line=content.indexOf(10,offset);
  const header=content.toString('utf8',offset,line);
  assert.match(header,/^[0-9a-f]{40} blob [0-9]+$/);
  const length=Number(header.split(' ')[2]);
  files.set(path,content.toString('utf8',line+1,line+1+length));
  offset=line+length+2;
}
assert.equal(offset,content.length);
function blob(path){assert.ok(files.has(path),path);return files.get(path)}
export {blob as kindSource};
const lock=JSON.parse(blob('package-lock.json'));
const installed=JSON.parse(readFileSync(new URL('package-lock.json',base)));
for(const name of ['articulated','sparse-array-rled','@codemirror/state','@marijn/find-cluster-break']){
  const k='node_modules/'+name;
  assert.equal(installed.packages[k].integrity,lock.packages[k].integrity);
  assert.equal(JSON.parse(readFileSync(new URL(k+'/package.json',base))).version,lock.packages[k].version);
}
const idList=pathToFileURL(local.resolve('articulated')).href;
local('articulated');
const state=pathToFileURL(local.resolve('@codemirror/state')).href;
local('@codemirror/state');
const aliases=new Map([
  ['node:child_process',api+'unused.ts'],
  ['@earendil-works/pi-roam/v1',api+'index.ts'],
  ['@earendil-works/pi-roam/v1/server',api+'server.ts'],
  ['@earendil-works/pi-roam/v1/testing',api+'kind-tests.ts'],
  ['@earendil-works/pi-roam/v1/sessions',api+'session-marker.ts'],
  ['@earendil-works/pi-durable','packages/durable/src/entries.ts'],
  ['@earendil-works/pi-schema','packages/schema/src/index.ts'],
  ['@earendil-works/pi-telemetry','packages/telemetry/src/index.ts']
]);
const chord=JSON.parse(blob('packages/chord/package.json'));
for(const key of ['.','./context','./watch','./json','./delta','./sqlite/node']){
  aliases.set('@earendil-works/chord'+key.slice(1),'packages/chord/'+chord.exports[key].source.slice(2));
}
const fixtures=new Map([
  [api+'kind-tests.ts',`export * from "./testing/kind-server.ts";export * from "./testing/waits.ts";export {ids} from "./testing/test-ids.ts";`],
  // Neither of the two send denials under test can reach a session worker.
  [api+'session-marker.ts',`export const SessionWorkspace={name:"pi.sessions.session"};
    export const SessionControl=Object.freeze({});`],
  [api+'unused.ts',`export function execFile(){throw Error("No config subprocess in this fixture")}
    export function testPlugin(){throw Error("Worker not requested")}
    export const ThingHarnessParts={};export function openConfig(){throw Error("Admin config not requested")}`],
  [api+'http-off.ts',`import {defineFacet} from "@earendil-works/chord";
    export function createHttp(){return {facet:defineFacet(()=>{}),close:async()=>{}}}`]
]);
function source(path){
  if(fixtures.has(path))return fixtures.get(path);
  let code=stripTypeScriptTypes(blob(path));
  if(path===api+'index.ts'||path===api+'server.ts'){
    // Exclude unrelated re-exports (models, plugin installers and services).
    code=code.replace(/^export (?:\{[^}]*\}|\*) from "([^"]+)";/gm,(line,name)=>
      name.startsWith('../../things/')||name==='../../app.ts'||name==='../../config/config-file.ts'||
      (name.startsWith('./shared/')&& !['./shared/control.ts','./shared/providers.ts'].includes(name))||aliases.has(name)?line:'');
    if(path===api+'server.ts')code+='\nexport {createHttp} from "./http-off.ts";';
  }
  if(path===api+'testing/kind-server.ts'){
    code=code.replace('"./test-server.ts"','"../unused.ts"')
      .replace('"@earendil-works/pi-roam/v1/worker/harness"','"../unused.ts"');
  }
  if(path===api+'testing/things-host.ts'){
    code=code.replace('"../../../config/config-reader.ts"','"../unused.ts"');
  }
  if(path===roam+'plugins/canvas/test/send.test.ts'){
    code=code.replace('"@earendil-works/pi-roam/v1/testing"','"kind:/fixture/session.ts"')
      .replace('"../../../test/support.ts"','"kind:/fixture/session.ts"');
  }
  if(path===roam+'plugins/canvas/test/worker.test.ts'){
    code=code.replace('"@earendil-works/pi-roam/v1/testing"','"kind:/fixture/canvas.ts"');
  }
  if(path.includes('/plugins/canvas/test/')){
    code=code.replaceAll('import.meta.url','"file:///fixture/plugins/canvas/test/case.ts"')
      .replace('"node:test"','"kind:/fixture/tests.ts"');
  }
  return code;
}

export async function kindReference({canvasWorker=false,canvasSend=false}={}){
  if(canvasSend){
    // Only load the input author and draft functions. No provider, worker
    // scheduler, shell, route or credentials participate in this comparison.
    const harness=roam+'plugins/harness/contract.ts', code=blob(harness);
    const begin=code.indexOf('export function inputDraft(');
    const end=code.indexOf('/**',code.indexOf('function drawnOf('));
    assert.ok(begin>0&&end>begin);
    fixtures.set(harness,'import {senderText} from "./own.ts";const INPUT_ENTRY="pi.harness.input";\n'+
      stripTypeScriptTypes(code.slice(begin,end)));
    aliases.set('@earendil-works/pi-roam/v1/harness',harness);
    aliases.set('@earendil-works/pi-roam/v1/sessions','fixture/session-contract.ts');
    const submissions='packages/durable/src/harness/submissions.ts', original=blob(submissions);
    const start=original.indexOf('function checkInputEntry(');
    assert.ok(start>0);
    fixtures.set(submissions,`import {copyJson} from "@earendil-works/chord/json";
      import {ConversationBusy,ConversationIdle} from "../errors.ts";
      import {appendInput,applyBoundary,hasQueuedReset,InboxDoc,isDisplayOnly,isStale,pickInputEntry,
        prepareBoundary,removeInboxItem} from "./inbox.ts";
      export const LiveDoc=Symbol('live');
      const startRun=async (tx,id,live,run)=>tx.start(id,live,run);\n`+
      stripTypeScriptTypes(original.slice(start)));
    for(const part of ['session-contract','session']){
      fixtures.set('fixture/'+part+'.ts',readFileSync(new URL('./lib-pinned-canvas-'+part+'.mjs',import.meta.url),'utf8'));
    }
  }
  if(canvasWorker){
    const adapter='fixture/canvas.ts';
    fixtures.set(adapter,readFileSync(new URL('./lib-pinned-canvas-worker.mjs',import.meta.url),'utf8'));
    for(const suffix of ['','/harness','/mentions'])aliases.set('@earendil-works/pi-roam/v1/worker'+suffix,adapter);
  }
  const hooks=registerHooks({
    resolve(specifier,{parentURL}){
      if(specifier==='@codemirror/state')return {url:state,shortCircuit:true};
      if(specifier==='articulated')return {url:idList,shortCircuit:true};
      if(native.has(specifier))return {url:specifier,shortCircuit:true};
      const url=aliases.has(specifier)?prefix+aliases.get(specifier):new URL(specifier,parentURL).href;
      assert.match(url,/^kind:\/(?:packages\/(?:chord|schema|telemetry|durable)\/src|apps\/roam\/(?:src|plugins\/(?:canvas|harness)|test)|fixture)\/[\w./-]+\.ts$/,specifier+' from '+parentURL);
      assert.ok(specifier.startsWith('.')||specifier.startsWith(prefix)||aliases.has(specifier),specifier+' from '+parentURL);
      return {url,shortCircuit:true};
    },
    load(url,context,next){
      if(url===idList||url===state)return next(url,context);
      if(native.has(url))return {format:'builtin',shortCircuit:true};
      return {format:'module',source:source(url.slice(prefix.length)),shortCircuit:true};
    }
  });
  const get=path=>import(prefix+roam+path);
  fixtures.set('fixture/tests.ts',`
    let scope, list;
    function suite(){return {before:[],after:[],start:[],end:[]}}
    export function reset(){list=[];scope=suite()}
    export const before=f=>scope.before.push(f),after=f=>scope.after.push(f),
      beforeEach=f=>scope.start.push(f),afterEach=f=>scope.end.push(f);
    export function describe(name,f){
      const previous=scope;scope=suite();list.push({name,scope,tests:[]});f();scope=previous;
    }
    export function it(title,f){list.at(-1).tests.push({title,f})}
    async function run(all){for(const f of all)await f()}
    export async function replay(){
      const passed=[];
      try{
        await run(scope.before);
        for(const group of list){
          try {
            await run(group.scope.before);
            for(const t of group.tests){
              try {
                await run(scope.start);await run(group.scope.start);
                await t.f();passed.push({group:group.name,title:t.title});
              }catch(e){console.error(t.title);throw e}
              finally{await run(group.scope.end);await run(scope.end)}
            }
          }finally{await run(group.scope.after)}
        }
      }finally{await run(scope.after)}
      return passed;
    }
  `);
  try{
    const tests=await import('kind:/fixture/tests.ts');
    const base=await get('src/api/v1/index.ts');
    const server=await get('src/api/v1/server.ts');
    const testing=await get('src/api/v1/kind-tests.ts');
    return {base,server,testing,get,sender:canvasSend?await import('kind:/fixture/session.ts'):undefined,
      worker:canvasWorker?await import('kind:/fixture/canvas.ts'):undefined,close:()=>hooks.deregister(),async run(name){
      assert.match(name,canvasSend?/^send$/:canvasWorker?/^worker$/:/^(server|here|messages)$/);
      tests.reset();
      await get('plugins/canvas/test/'+name+'.test.ts');
      return tests.replay();
    }};
  }catch(e){hooks.deregister();throw e}
}
