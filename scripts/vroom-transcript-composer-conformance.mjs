// Pinned field, panel and page callbacks (Pi, MIT, docs/vroom/PI-LICENSE).
// Compare the original handlers with the production V Wasm on independently
// matched commands. A key can match multiple personal bindings at once.
import assert from 'node:assert/strict';
import {source,evaluate} from './lib-pinned-roam.mjs';
import {replay} from '../test/integration/transcript-composer-fixture.mjs';
import '../hashish/internal/canvas/prompt.js';

const read=file=>source('plugins/transcript/'+file);
const body=read('composer.tsx');
function extract(marker,start,end) {
  const at=body.indexOf(marker);
  const i=body.indexOf(start,at),j=body.indexOf(end,i);
  assert.ok(at>=0&&i>=at&&j>i);
  return body.slice(i,j);
}
const field=extract('const onPromptKey','const native = event.nativeEvent;','\n\t\t},');
const stop=extract('function StoppingPanel','const { isComposing, keyCode }','\n\t\t\t}}');
const to=extract('function otherTo','function otherTo','\n/**');
const keyBindings={};
evaluate(read('composer-keys.ts'),{
  messages:{message:key=>key},transcriptPlugin:{id:x=>'pi.transcript.'+x},
  command:(_,cmd)=>{keyBindings[cmd.id]=cmd.keys;},
},'composerKeys({})');
assert.deepEqual(Object.keys(keyBindings).sort(),['chat-mode','queue','send','send-other','stop'].map(k=>'pi.transcript.'+k));

const runField=evaluate(to+'\nfunction act(event,latest,touch,isQueue,isSend,isChatMode,isSendOther,sendAs){\n'+field+'\n}',{},'act');
const runStop=evaluate('function act(event,isStop,stop,empty){\n'+stop+'\n}',{},'act');
const {sessionKey,delivery}=globalThis.VroomPrompt;
let combinations=0;
for(let mask=0;mask<16384;mask++){
  const bit=n=>!!(mask&(1<<n));
  const event={key:'Enter',isComposing:bit(0),keyCode:bit(1)?229:13,defaultPrevented:bit(2),ctrlKey:bit(3)};
  const match={queue:bit(4),send:bit(5),toggle:bit(6),other:bit(7),stop:bit(8)};
  const state={touch:bit(9),popup:bit(10),mode:bit(11)?'chat':'solo',running:bit(12),empty:bit(13)};
  const expected=[];
  const ctx={nativeEvent:event,defaultPrevented:event.defaultPrevented,
    currentTarget:{hasAttribute:name=>name==='data-popup-open'&&state.popup},
    preventDefault(){this.defaultPrevented=true;}};
  const chat=bit(11)?{on:true,toggle:()=>expected.push('toggle')}:undefined;
  runField(ctx,{current:{props:{chat}}},state.touch,()=>match.queue,()=>match.send,
    ()=>match.toggle,()=>match.other,(when,to)=>expected.push(to?'other':when==='followUp'?'queue':'send'));
  // The open picker consumes its keys before the panel's bubbling handler.
  if(!state.popup)runStop(ctx,()=>match.stop,state.running?()=>expected.push('stop'):undefined,state.empty);
  assert.ok(expected.length<=1);
  const action=expected[0]??(!event.defaultPrevented&&ctx.defaultPrevented?'consume':'pass');
  assert.equal(sessionKey(event,match,state),action,'mask '+mask);
  combinations++;
}
const otherTo=evaluate(to,{},'otherTo');
let deliveries=0;
for(const mode of ['solo','direct','chat','invalid']){
  for(const command of ['send','queue','other','pass','consume','stop','toggle','unknown']){
    for(let mask=0;mask<16;mask++){
      const state={mode,grant:!!(mask&1),pending:!!(mask&2),content:!!(mask&4),failed:!!(mask&8)};
      const valid=mask===5&&mode!=='invalid'&&['send','queue','other'].includes(command)&&!(command==='other'&&mode==='solo');
      assert.deepEqual(delivery(command,state),valid?{
        to:command==='other'?otherTo(mode==='chat'):mode==='chat'?'people':'agent',
        whenBusy:command==='queue'?'followUp':'steer'}:null);
      deliveries++;
    }
  }
}
const cases=await replay(read,keyBindings);
assert.equal(cases.length,8);
console.log(JSON.stringify({combinations,deliveries,cases}));
