// Only run the scripts embedded in these two reviewed Git blobs. No
// submitted plugin code is imported. The local session supplies the API
// surface the original callback uses, including its script result feed.
import assert from 'node:assert/strict';
import {appendFile,mkdir,mkdtemp,readFile,rm,stat,writeFile} from 'node:fs/promises';
import {join,dirname} from 'node:path';
import {evaluate,source} from './lib-pinned-roam.mjs';
import {cases} from './lib-pinned-panel.mjs';
import {runtime,agentWire} from './lib-pinned-agent-runtime.mjs';

const actor={name:'Ann',person:'owner',owner:true};
const support=source('test/support.ts');
export const {manifestOf,pluginFile}=evaluate(support.slice(support.indexOf('export function manifestOf('),
  support.indexOf('/** The contract of a plugin `constantPlugin`')), {join,dirname,mkdir,writeFile},
  '({manifestOf,pluginFile})');
const AsyncFunction=Object.getPrototypeOf(async function(){}).constructor;
const ServerCommands={},ServerRuntime={},OneThing={},ThingsList={},WorkerRunners={},AgentConversation={};
const AgentKind={name:'agent',contract:{}};
const empty=async()=>{};
async function eventually(read,check){
  for(let i=0;i<50;i++){
    const value=await read();
    if(check(value))return value;
    await new Promise(r=>setTimeout(r,5));
  }
  assert.fail('Pending fixture action did not complete');
}

export async function runAgentSuite(exe,root,replacing){
  const base=runtime(root,(k,v)=>trace(k,v)),tests=cases(),casesRun=[];
  const name=replacing?'agent-apply-replaced':'agent-tools';
  let current,prompt,ownCall,after;
  const trace=(k,v)=>current[k].push(v);
  await mkdir(base.data,{mode:0o700});
  await mkdir(base.plugins,{mode:0o700});
  base.replacing=replacing;
  const wire=await agentWire(exe,root,base,trace);
  const turnResults=[],messages=new Map(),view={value:{entries:[]}};
  async function run(code,conversation){
    const calls=[];
    const tools=new Proxy(Object.create(null),{get(_,tool){
      assert.match(tool,/^pi__control__plugins__[a-z_]+$/);
      return async args=>{
        const item={name:tool,status:'error'};
        calls.push(item);
        let result;
        try{result=await wire.invoke(tool,args,conversation)}
        catch(e){item.error=e.message;trace('calls',{tool,status:'denied'});throw e}
        const {status,body,lines}=result;
        trace('calls',{tool,status,kind:body.kind??null});
        assert.doesNotMatch(JSON.stringify(result),/SECRET-MARKER/);
        if(status==='ok' || status==='error' && body.kind){
          item.status=status;return body;
        }
        item.error=lines.join('\n');
        throw Error(item.error);
      };
    }});
    let content,isError=false;
    try{
      const value=await new AsyncFunction('tools','"use strict";\n'+code)(tools);
      content=JSON.stringify(value);
    }catch(error){content=error.message;isError=true}
    const result={role:'toolResult',content,isError,details:{calls}};
    messages.set(conversation,result);
    turnResults.push({tool:'codemode',text:content});
    return result;
  }
  const owner={async list(){return wire.exchange({owner:true,command:'plugin-list',args:{}})}};
  base.commands.set('plugin-list',{run:owner.list});
  const ownerState={get value(){return base.snapshot().lastApply}};
  const objects={async get(key){
    if(key===OneThing)return {thing:{value:'device'}};
    if(key===ThingsList)return {list:{value:{rows:[{}]}}};
    if(key===AgentKind.contract)return {main:{value:'root'}};
    if(key===AgentConversation)return {view,async submit(){
      const result=await run(ownCall.code,'main');
      view.value.entries=[{model:[result]},{model:[{role:'assistant',content:[{type:'text',text:after}]}]}];
    }};
    return {};
  }};
  const server={
    home:root,userRoot:base.plugins,dataDir:base.data,apply:base.apply,errors:base.errors,
    async client(){return {root:f=>f(objects),get:()=>({lastApply:ownerState})}},
    host:{root:f=>f(objects),async registry(key){
      if(key===WorkerRunners)return {value:base.runner};
      if(key===ServerCommands){
        const commands=new Map(base.commands);
        commands.set('plugin-list',{run:owner.list});
        return {value:commands};
      }
      assert.equal(key,ServerRuntime);
      return {value:{plugins:{async change({request}){
        const value=await wire.exchange({owner:true,command:'switch',args:request});
        assert.equal(value.kind,'delivered');trace('events','owner restored harness');
      }}}};
    }},close:empty
  };
  const session={
    durable:{
      commit:f=>f({createTask:()=>1,createConversation:()=>({id:'sub'})}),
      conversation:id=>({waitForIdle:empty,context:()=>({messages:[messages.get(id)]})})
    },submit:async id=>run(prompt,id)
  };
  const harness={
    session:'demo',workspace:'workspace',harness:()=>session,
    respond:reply=>{prompt=reply[0][0].code},
    async ask(){await run(prompt,'main');return {status:'done'}},
    results:()=>turnResults,close:empty
  };
  const scope={
    ...tests.scope,assert,context:{},TEST_MODEL_PROVIDER:{},defineTask:x=>x,
    machineOwner:()=>actor,person:(_,p)=>p,ServerCommands,ServerRuntime,WorkerRunners,ControlPlugins:{},
    until:async (ref,predicate)=>eventually(()=>ref.value,predicate),within:s=>s,eventually,
    testServer:async ()=>server,testHarness:async ()=>harness,manifestOf,pluginFile,
    ids:{pluginPath:x=>x,model:x=>x},appendFile,mkdtemp,rm,stat,writeFile,join,tmpdir:()=>root,
    // The V publisher requires an owner-only parent, even on runners
    // whose default directory permissions allow group or public reads.
    mkdir:(path,options)=>mkdir(path,{mode:0o700,...options}),
    // A disposable copy contains only the pinned control entry the test edits.
    async cp(_,dir){await mkdir(dir);await writeFile(join(dir,'server.ts'),source('plugins/control/server.ts'))},
    ROOT_CONVERSATION_ID:'main',fauxAssistantMessage:x=>x,fauxToolCall:(_,v)=>v,fauxText:x=>x,
    ThisDevice:{name:'device'},OneThing,ThingsList,AgentConversation,AgentKind,Things:{},
    thingsStore:()=>({pi:'workspace',setSwitch:({shown})=>{base.work=shown;trace('events',shown?'work granted':'work revoked')}}),
    conversationKey:x=>x,uuidv7:()=>crypto.randomUUID(),sessionOf:x=>x,
    callAnswer:(_,v)=>v,makeWorkspace:()=>({workspace:'demo'}),SessionWorkspace:{},idOf:()=>1,
    withTicks:x=>x,warmWorkers:empty,
    testModelProvider:(_,spec)=>{[ownCall,after]=spec.script;return 'test'},
    async publishedFrame(_,who,path,needle){
      const lines=(await readFile(join(base.plugins,path,'web.ts'),'utf8')).split('\n');
      const i=lines.findIndex(line=>line.includes(needle));
      assert.ok(i>=0);
      return {plugin:path,where:'web.ts:'+(i+1)+':'+lines[i].indexOf(needle)};
    },
    async reportPageErrors(_,who,items){
      for(const item of items){
        const {plugin=null,where=null}=item.frames[0]??{};
        base.problems.push({plugin,where,kind:'uncaught',name:who.name,owner:!!who.owner,
          message:item.message,count:1,pages:1,by:who.person??'guest',last:200+base.problems.length,
          first:200+base.problems.length,stack:[],component:null});
      }
    }
  };
  try{
    const file=source('plugins/control/test/'+name+'.test.ts')
      .replace(/^const (BUILT_IN|CONTROL) = fileURLToPath\(.+;$/m,'const $1 = "fixture";');
    // Keep the embedded fixture source and esbuild diagnostic literal
    // out of the import stripper, preserving their exact text.
    const body=file.replace(/(for import "defineFacet")/g,s=>s.replace('import','\\x69mport'))
      .replace(/^import \{ ServerCommands \} from /m,'\\x69mport { ServerCommands } from ')
      .replace(/^export default defineFacet/m,'\\x65xport default defineFacet');
    evaluate(body,scope);
    await tests.execute(replacing?1:13,meta=>{current={...meta,calls:[],effects:[],events:[]}},
      ()=>casesRun.push(current));
    if(replacing){
      await base.pending;
      assert.ok(base.snapshot().lastApply?.seq>0);
      assert.deepEqual(casesRun[0].calls.map(c=>c.kind),['replaced']);
    }else{
      assert.equal(casesRun[3].calls.filter(c=>c.status==='denied').length,9);
      assert.deepEqual(casesRun[3].effects,[]);
      assert.equal(casesRun.at(-1).calls[0].status,'interrupted');
      assert.equal(casesRun.at(-1).effects.filter(x=>x==='switch').length,2);
    }
    return casesRun;
  }catch(e){
    console.error(name,current?.title,current?.calls);
    throw e;
  }finally{await wire.close()}
}
