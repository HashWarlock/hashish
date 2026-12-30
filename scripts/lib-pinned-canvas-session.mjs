// In-process adapter for Pi's six unchanged board send assertions. Chord,
// Things, the board server, session gates in sent(), inputDraft, Durable
// admission and inbox placement run from the pin. This fixture replaces
// device links, the sessions service, transaction storage and the model.
import assert from 'node:assert/strict';
import {BACKGROUND_CONTEXT as context,constant,defineFacet} from '@earendil-works/pi-roam/v1';
import {kindServer} from '@earendil-works/pi-roam/v1/testing';
import {callerKey,Gives,SessionAccess,thingServer,workspaceServer} from '@earendil-works/pi-roam/v1/server';
import {AgentConversation,AgentKind,SessionControl,SessionWorkspace} from '@earendil-works/pi-roam/v1/sessions';
import {inputDraft} from '@earendil-works/pi-roam/v1/harness';
import {BoardKind} from 'kind:/apps/roam/plugins/canvas/contract.ts';
import server from 'kind:/apps/roam/plugins/canvas/server.ts';
import {admitSubmission,LiveDoc} from 'kind:/packages/durable/src/harness/submissions.ts';
import {InboxDoc} from 'kind:/packages/durable/src/harness/inbox.ts';
export {ids,refused,within} from '@earendil-works/pi-roam/v1/testing';

export const TEST_MODEL_PROVIDER={},harnessBuiltIns=()=>[];
export const testModelProvider=async()=> 'fixture';
export const trace=[],entries=[];
const submissions=new Map();
let n,user,place;

async function placeInput(packet){
  assert.equal(packet.author.person,user.person);
  const draft=inputDraft(packet.author,packet.text,[],packet.entry);
  const before=entries.length, live={}, inbox={items:[]};
  const tx={
    async submissionByRequest(id,key){assert.equal(id,1);return submissions.get(key)},
    async doc(token,id){
      assert.equal(id,1);assert.ok(token===LiveDoc||token===InboxDoc);
      return token===LiveDoc?live:inbox;
    },
    async latestHeadMarker(){return undefined},
    async createSubmission(record){
      const row={...record,id:submissions.size+1};
      assert.ok(!submissions.has(record.requestId));
      submissions.set(record.requestId,row);return row;
    },
    async appendEntry(id,value){
      assert.equal(id,1);
      const entry={...value,id:entries.length+1,conversationId:1};
      entries.push(entry);return entry;
    },
    placeSubmission(id,entry){
      const row=submissions.get(packet.requestId);
      assert.equal(row.id,id);row.status='placed';row.entry=entry;
    },
    start(id,doc,run){
      assert.equal(doc,live);assert.equal(id,1);assert.equal(run.inputs.length,1);
      entries.push({kind:'pi.assistant',id:entries.length+1,conversationId:1,
        model:[{role:'assistant',content:[{type:'text',text:'Seen.'}]}]});
    }
  };
  const {requestId,whenBusy}=packet;
  const result=await admitSubmission(tx,1,{...draft,requestId,whenBusy},1780000000000,
    {steeringMode:'one-at-a-time',followUpMode:'one-at-a-time'});
  assert.equal(inbox.items.length,0);
  const placed=entries.length>before;
  if(placed){
    assert.equal(entries.length,before+2);
    assert.deepEqual(entries[before].data,draft.entry.data);
    assert.deepEqual(entries[before].model[0].content,draft.content);
  }
  trace.push({packet,draft,placed,id:result.id});
  return null;
}

const facet=defineFacet(host=>{
  workspaceServer(host,SessionWorkspace,{making:async()=>({private:false})});
  thingServer(host,AgentKind,{implement:()=>({main:constant('1')})});
  host.serve(SessionAccess,({session,callerKey:key},principal,self)=>{
    if(principal.kind!=='server')assert.equal(key,callerKey(principal));
    const state=self.get(Gives,{workspace:session,callerKey:key}).answers;
    return {answer:self.derive([state],([all])=>{
      const found=Object.entries(all).find(([id,row])=>row.depth===0&&row.kind===AgentKind.name);
      return found?{agentThing:found[0],ticks:found[1].ticks}:null;
    })};
  });
  host.serve(SessionControl,({session},principal)=>{
    assert.equal(session,place);assert.equal(principal.kind,'server');
    return {send:placeInput};
  });
});

export async function testServer(){
  n=await kindServer({name:'pi.canvas',root:'/fixture/canvas',server},BoardKind,context,[{name:'pi.sessions',facet}]);
  user=await n.person('Anna');
  const by={kind:'person',person:user.person};
  await n.role(n.pi,n.pi,by,'admin');
  return {
    close:()=>n.close(context),
    host:{root:async(fn,ctx)=>{
      const id=await n.host.root(fn,ctx);
      if(!place){
        place=id;
        await n.things.make({kind:AgentKind.name,workspace:place,input:{},name:'Agent',by},ctx);
      }
      return id;
    }},
    client:async who=>({root:(fn,ctx)=>n.host.root(root=>fn(new Proxy(root,{get(target,prop){
      if(prop!=='get'){
        const value=target[prop];
        return typeof value==='function'?value.bind(target):value;
      }
      return async(kind,args)=>{
      if(kind!==AgentConversation)return root.get(kind,args);
      assert.equal(who,user);assert.equal(args.session,place);assert.equal(args.conversation,'1');
      return {view:constant({entries:entries.slice()}),granted:new Set(['read'])};
      };
    }})),ctx,{principal:who})})
  };
}
export const owner=async()=>user;
export const thingsStore=async()=>n.things;
export async function person(t,{name,role,in:places}){
  assert.deepEqual(places,[place]);
  const p=await n.person(name,place);
  await n.role(place,place,{kind:'person',person:p.person},role);
  return p;
}
