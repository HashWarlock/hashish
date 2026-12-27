// Use the actual Pi AgentDoc, storage and historical fork behavior.
// Only named settings reviewed in the worker registry may enter Vroom.
import assert from 'node:assert/strict';
import {stripTypeScriptTypes} from 'node:module';

export async function profileCases({revision,git,agent,Session,MemoryStorage,UserEntry,ResetEntry,context}) {
  const src=git('cat-file','blob',revision+':packages/durable/src/harness/compaction.ts');
  const start=src.indexOf('export function compactionPolicy('),end=src.indexOf('\n}',start);
  assert(start>=0 && end>start);
  const code=stripTypeScriptTypes(src.slice(start,end+2));
  const {compactionPolicy}=await import('data:text/javascript;base64,'+Buffer.from(code).toString('base64'));
  const provider='review_choice',ids=['qwen3:0.6b','qwen3:1.7b'];
  const [fast,deep]=ids;
  const base={reserveTokens:80,keepRecentTokens:3,backgroundTokens:8,
    modelOverrides:{[fast]:{reserveTokens:90,enabled:true}}};
  const profiles={
    quiet:{backgroundTokens:0,reserveTokens:60},
    guided:{reserveTokens:70,modelOverrides:{[deep]:{reserveTokens:100,keepRecentTokens:5}}},
    manual:{enabled:false,modelOverrides:{[deep]:{enabled:true,backgroundTokens:0}}},
    special:{keepRecentTokens:8,modelOverrides:{[fast]:{reserveTokens:40,keepRecentTokens:3}}},
  };
  function scoped({modelOverrides,...values}) {
    if (modelOverrides) values.modelOverrides=Object.fromEntries(Object.entries(modelOverrides)
      .map(([id,v])=>[provider+'/'+id,v]));
    return values;
  }
  const settings=agent.resolveSettings({compaction:scoped(base)});
  const steps=[],rooms=new Map(),points=[];
  const session=new Session(new MemoryStorage(),()=>steps.length+1);
  const ownerless={ownership:{kind:'ownerless'}};
  async function step(room,input) {
    const {action,profile}=input;
    if(action==='create'||action==='fork'){
      const source=points.find(p=>p.room===input.sourceId && p.revision===input.sourceRevision);
      const {id}=await session.commit(tx=>action==='create'?tx.createConversation(ownerless):
        tx.forkConversation(rooms.get(source.room).id,source.entry,ownerless),context);
      rooms.set(room,{id,revision:0});
    }
    const r=rooms.get(room),id=r.id;
    if(action==='set_compaction'||action==='read'){
      const compaction=action==='read'?undefined:profile?scoped(profiles[profile]):null;
      await session.commit(tx=>agent.configure(tx,id,{compaction}),context);
    }else if(action==='message'){
      const model=[{role:'user',content:input.message,timestamp:steps.length+1}];
      const {id:entry}=await session.commit(tx=>tx.appendEntry(UserEntry,id,{model}),context);
      points.push({room,revision:r.revision+1,entry});
    }else if(action==='reset'){
      await session.commit(tx=>tx.appendEntry(ResetEntry,id,{head:'self'}),context);
    }
    if(action!=='read') r.revision++;
    const state=await session.snapshot(agent.AgentDoc,id,context);
    const expected=ids.map(modelId=>({modelId,...compactionPolicy(settings,{provider,modelId},state.compaction)}));
    steps.push({room,input,revision:r.revision,expected});
  }
  const choose=(room,profile)=>step(room,{action:'set_compaction',provider:profile?provider:'',profile,
    ...(profile?{modelId:fast,thinkingLevel:'off',runThinkingLevel:'off'}:{})});
  try{
    await step('root',{action:'create',title:'Budget review'});
    for(const name of Object.keys(profiles)){
      await choose('root',name);
      await step('root',{action:'read'});
      await step('root',{action:'message',message:'Review '+name});
      await step('root',{action:'reset'});
    }
    await choose('root','');
    await step('root',{action:'message',message:'Use worker defaults'});
    for(const [i,p] of points.entries()){
      const room='fork-'+i;
      await step(room,{action:'fork',sourceId:p.room,sourceRevision:p.revision,title:room});
      await step(room,{action:'read'});
      await choose(room,'quiet');
      await choose(room,'');
      await step('root',{action:'read'});
    }
  }finally{await session.close(context)}
  assert.equal(steps.length,44);
  return {revision,provider,ids,compaction:{...base,profiles},steps};
}
