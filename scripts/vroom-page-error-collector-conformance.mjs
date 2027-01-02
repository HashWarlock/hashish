// Run Pi's actual browser-independent collector callbacks under a virtual
// event loop. Record inputs, error identity, and every timed transmission.
import assert from 'node:assert/strict';
import {evaluate,source,save} from './lib-pinned-roam.mjs';

const wire=source('src/page-errors.ts'),limits={};
for(const [,key,n] of wire.matchAll(/export const (PAGE_\w+) = ([0-9_]+);/g)){
  limits[key]=Number(n.replaceAll('_',''));
}
let start,finish,now,serial,objects,clock,events,transmissions;
const tests=[];
function advance(ms){
  const target=now+ms;
  while(true){
    const ready=[...clock.entries()].filter(([,t])=>t.at<=target).sort((a,b)=>a[1].at-b[1].at)[0];
    if(!ready)break;
    now=ready[1].at;clock.delete(ready[0]);ready[1].send();
  }
  now=target;
}
const mock={timers:{
  enable:options=>{now=options.now},
  tick:ms=>{events.push({op:'tick',at:now+ms});advance(ms)},
  reset:()=>clock.clear()
}};
const web=evaluate(source('src/web/page-errors.ts'),{
  ...limits,Date:{now:()=>now},crypto:{randomUUID:()=>'page-'+(++serial)},
  setTimeout:(send,ms)=>{const id=Symbol();clock.set(id,{at:now+ms,send});return id},
  clearTimeout:id=>clock.delete(id)
},'{PageErrorCollector,NEW_MS,COUNTS_MS,NEW_PER_MINUTE}');
class Capture extends web.PageErrorCollector{
  page='page-'+serial;
  event(op,data={}){events.push({op,page:this.page,at:now,...data})}
  note(kind,value,props={}){
    if(!objects.has(value))objects.set(value,objects.size+1);
    this.event('error',{kind,message:String(value),stack:value.stack,id:objects.get(value),...props});
  }
  connect(send){
    this.event('connect');
    super.connect(report=>{transmissions.push({at:now,report});send(report)});
  }
  rejection(value){this.note('rejection',value);super.rejection(value)}
  render(value,components){this.note('render',value,{components});super.render(value,components)}
  reported(what,value){this.note('reported',value,{what});super.reported(what,value)}
  scriptsChanged(){this.event('changed');super.scriptsChanged()}
  uncaught(event){
    assert.equal(event.error,null);
    this.event('error',{kind:'uncaught',message:event.message,filename:event.filename,line:event.lineno,column:event.colno});
    super.uncaught(event);
  }
}
evaluate(source('test/page-errors-collector.test.ts'),{
  ...limits,...web,PageErrorCollector:Capture,assert,mock,describe:(_name,run)=>run(),
  beforeEach:fn=>{start=fn},afterEach:fn=>{finish=fn},it:(name,run)=>tests.push({name,run})
});
const traces=[];
for(const {name,run} of tests){
  serial=0;objects=new Map();clock=new Map();events=[];transmissions=[];
  start();run();finish();
  traces.push({name,events,transmissions});
}
assert.equal(traces.length,7);
save('testing/testdata/pi-page-error-collector.json',{traces});
console.log('Page error collector matched '+tests.length+' Pi callbacks and '+traces.flatMap(t=>t.transmissions).length+' timed transmissions.');
