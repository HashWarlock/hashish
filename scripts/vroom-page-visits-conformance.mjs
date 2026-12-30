// Exercise the actual Pi handshake, frame scheduling, fake page and
// transport. Record inputs and deliveries at each turn for V replay.
import assert from 'node:assert/strict';
import {source,evaluate,save} from './lib-pinned-roam.mjs';

const file=name=>source('plugins/host-bridge/'+name+'.ts');
const VERSION=evaluate(file('spec/wire'),{},'VERSION');
const frames=evaluate(file('frames'),{},'({whenShown,afterFrames})');
const Handshake=evaluate(file('handshake'),{VERSION,...frames},'Handshake');
const Page=evaluate(file('test/fake-page'),{},'FakePage');
const messages=evaluate(file('test/page-messages'),{},'({HELLO,ready,VALUES})');
const pointer=evaluate(file('spec/conformance'),{},'HOST_MESSAGES.find(c=>c.expect==="take" && c.message?.kind==="pointer").message');
const cases=[],sessions=[];
let before,after,current,painted=false,record=true,label;
const add=(kind,details={})=>{
  if(record)current.events.push({kind,...details});
};
class CapturedPage extends Page {
  constructor(){super();painted=false}
  paint(){painted=true;add('paint');super.paint()}
  hide(){add('hide');super.hide()}
  restore(){add('restore');super.restore()}
  async frames(n){for(let i=0;i<n;i++){add('frame');await super.frames(1)}}
}
class CapturedHandshake extends Handshake {
  constructor(transport,read,hooks,...args){
    const events=[{kind:'arrive'}],answers=[],heard=[];
    current={label,painted,metrics:!!hooks.values,events,answers,heard};
    sessions.push(current);
    const send=transport.send.bind(transport);
    const host=transport.host.bind(transport);
    transport.send=message=>{
      if(record)answers.push({step:events.length,...message});
      send(message);
    };
    transport.host=message=>{
      const wire=message.kind==='pointer'?pointer:
        {...message,version:VERSION,values:messages.VALUES,...(message.kind==='hello'?{capabilities:['route']}: {})};
      add('message',{wire:JSON.stringify({channel:'pi-host',message:wire})});
      host(message);
    };
    const observe=Object.fromEntries(Object.entries(hooks).map(([key,fn])=>[key,(...args)=>{
      if(record)heard.push({step:events.length,hook:key,kind:args[0]?.kind??'',sequence:args[0]?.sequence??0});
      return fn(...args);
    }]));
    super(transport,read,observe,...args);
  }
  setAppearance(value){add('appearance',{value});super.setAppearance(value)}
  stop(){add('stop');super.stop()}
}
evaluate(file('test/handshake.test'),{assert,...messages,Handshake:CapturedHandshake,FakePage:CapturedPage,
  describe:(_,run)=>run(),it:(name,run)=>cases.push({name,run}),beforeEach:f=>{before=f},afterEach:f=>{after=f}});
assert.equal(cases.length,12);
for(const {name,run} of cases){
  label=name;record=true;
  before();
  try{await run()}finally{record=false;after()}
}
assert.equal(sessions.length,13);
save('internal/roombridge/testdata/pi-visits.json',{checks:cases.map(t=>t.name),sessions});
console.log('PASS',cases.length,'Pi handshake tests,',sessions.length,'sessions,',
  ...['events','answers','heard'].map(key=>sessions.reduce((sum,s)=>sum+s[key].length,0)+' '+key));
