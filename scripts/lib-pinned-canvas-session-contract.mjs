// Minimal session fixture for send.test.ts. Read and Send have the
// thresholds of Pi sessions/contract.ts. Things calculates both ticks.
import {plugin,editor,viewer,participant,method,str,SessionId,Server,obj} from '@earendil-works/pi-roam/v1';
import {unknown} from '@earendil-works/chord';
const sessions=plugin('pi.sessions');
const words=sessions.messages({en:{read:'Read',send:'Send'}});
export const SessionWorkspace=sessions.workspace('session',{
  leaf:true,make:{atLeast:editor},input:obj({model:unknown()})
});
export const AgentKind=sessions.thing('agent',{
  version:1,make:{atLeast:editor},input:obj({}),state:{main:str()},
  ticks:{read:{label:words.message('read'),for:'all',atLeast:viewer},
    send:{label:words.message('send'),for:'people',gives:['read'],atLeast:participant}}
});
export const SessionControl=sessions.remote('control',{
  version:1,hostAddress:()=>Server(),params:{session:SessionId},methods:{send:method(unknown())}
});
export const AgentConversation=Object.freeze({});
