// Imported as kind:/fixture/canvas.ts only by the pinned test adapter.
// This replaces the test device, model and code-mode transport. The tools,
// their Chord references, maker checks, grants and board storage are Pi's.
import assert from 'node:assert/strict';
import {runInNewContext} from 'node:vm';
import {BACKGROUND_CONTEXT as context, Workspace, agentTool} from '@earendil-works/pi-roam/v1';
import {kindServer,ids} from '@earendil-works/pi-roam/v1/testing';
import {BoardKind} from 'kind:/apps/roam/plugins/canvas/contract.ts';
import server from 'kind:/apps/roam/plugins/canvas/server.ts';
export {within} from '@earendil-works/pi-roam/v1/testing';
export {Place} from 'kind:/apps/roam/src/api/v1/testing/places/contract.ts';
export {defineTool,answered} from 'kind:/apps/roam/plugins/harness/harness-part.ts';
export {getThingWith} from 'kind:/apps/roam/plugins/harness/get-thing.ts';
export {MAKER_NOTE,makeAsAgents,WORKSPACE_FROM} from 'kind:/apps/roam/plugins/harness/agent-make.ts';

export const ROOT_CONVERSATION=1, TEST_MODEL_PROVIDER={}, TEST_PLACES={}, Expansion={};
export const fauxAssistantMessage=content=>({content}), fauxToolCall=(name,args)=>({name,args}), fauxText=text=>({text});
export const chord=(run,ctx)=>run(ctx);
export const thingTools=(self,kind,d)=>{assert.equal(kind,BoardKind);self.board=d};
export const thingMention=(self,kind,d)=>{assert.equal(kind,BoardKind);self.expand=d.expand};
export const trace=[], descriptions=[], expansions=[];
let world, user;
export const activity=[];
export async function testServer(){
  world=await kindServer({name:'pi.canvas',root:'/fixture/canvas',server},BoardKind,context);
  user=await world.person('Ann');
  await world.role(world.pi,world.pi,{kind:'person',person:user.person},'admin');
  return world;
}
export const owner=async()=>user;
export const thingsStore=async()=>world.things;

export async function testHarness(t){
  assert.equal(t,world);
  const staging=ids.session('setup');
  const workspace=await t.workspace(staging);
  await t.role(workspace,workspace,{kind:'agent',session:staging},undefined);
  await t.role(workspace,workspace,{kind:'agent',session:workspace},'editor');
  const principal={kind:'worker',session:workspace};
  const self={};
  const {default:facet}=await import('kind:/apps/roam/plugins/canvas/worker.ts');
  facet.setup({},self);
  const run=f=>t.host.root(f,context,{principal});
  const names=self.board.tools({here:null}).map(tool=>{
    const full=agentTool(BoardKind.name,tool.name);
    descriptions.push({name:full,safe:tool.replay==='safe'});
    return full;
  });
  const titles=new Map();
  const tools=Object.fromEntries(names.map((name,i)=>[name,async raw=>{
    // Strip the VM realm's prototypes at the normal JSON boundary.
    const args=JSON.parse(JSON.stringify(raw));
    const rec={name,args}; trace.push(rec);
    try{
      const invoke=()=>run(async ctx=>{
        const here=await ctx.get(Workspace,{workspace});
        const tool=self.board.tools({here})[i];
        const answer=await tool.execute(args,{},ctx);
        const result=answer.structuredOutput;
        rec.subject=tool.subject(args,answer);
        if(tool.name==='make')titles.set(result.board,args.name);
        rec.result=result;
        return result;
      });
      if(name.endsWith('__draw') && ['Watched','Unwatched'].includes(titles.get(args.board))){
        return await t.holding(user,workspace,args.board,async (board,ctx)=>{
          const events=[];
          await board.motion.on(({value})=>events.push(value),ctx);
          const result=await invoke();
          activity.push({title:titles.get(args.board),events});
          return result;
        });
      }
      return await invoke();
    }catch(e){rec.error=e.message;throw e}
  }]));
  const expand=async request=>run(async ctx=>{
    const {subject}=request.mentions[0];
    const ref=await ctx.get(BoardKind.contract,subject);
    const full=await self.expand(ref,{bytes:51200,images:1},ctx);
    for(const budget of [{bytes:51200,images:1},{bytes:64,images:0},{bytes:51200,images:0}]){
      const result=budget.images===1?full:await self.expand(ref,budget,ctx);
      expansions.push({board:subject.thing,budget,result});
    }
    return {mentions:[full]};
  });
  const history=[];
  let script;
  return {
    workspace,
    host:{root:async fn=>fn({get:async kind=>{assert.equal(kind,Expansion);return {expand}}})},
    harness:async()=>{},results:()=>history,
    async close(){
      // Additional calls after the original test callbacks, before the
      // host is released. Check continuation pictures and UTF-8 budgeting.
      const call=(verb,params)=>tools[agentTool(BoardKind.name,verb)](params);
      const lookup=name=>[...titles].find(([,title])=>title===name)[0];
      await call('view',{board:lookup('Picture'),after:0});
      const board=lookup('Mentioned');
      await call('draw',{board,items:Array.from({length:30},(_,x)=>({kind:'text',x,y:0,text:'é🌎'.repeat(360),size:4,width:40}))});
      const page=await call('read',{board});
      assert.ok(page.next>0);
      await call('read',{board,after:page.next});
      await call('read',{board,after:0,region:{x:30000,y:30000,w:5,h:5}});
    },
    respond(turns){
      const call=turns[0].content[0];
      assert.equal(call.name,'codemode');
      script=call.args.code;
    },
    async ask(text){
      assert.equal(text,'go');
      const code=script;script=undefined;
      // The only input is the original worker.test.ts callback at the pin.
      // No checkout module, external prompt or model output is accepted.
      try{
        const result=await runInNewContext('(async()=>{'+code+'\n})()', {tools,atob},
          {timeout:5000,contextCodeGeneration:{strings:false,wasm:false}});
        history.push({tool:'codemode',text:JSON.stringify(result),isError:false});
      }catch(e){
        history.push({tool:'codemode',text:'Error: '+e.message+'\n',isError:true});
      }
      return {status:'done'};
    }
  };
}
