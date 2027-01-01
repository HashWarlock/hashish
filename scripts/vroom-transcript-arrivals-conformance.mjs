// Trace the pinned suite's real calls to Arrivals. Compare each delivery
// after the event that produced it, including all the empty results.
import assert from 'node:assert/strict';
import {evaluate,save,source} from './lib-pinned-roam.mjs';

const transcript = name => source('plugins/transcript/'+name+'.ts');
const CODEMODE_TOOL=transcript('cards').match(/export const CODEMODE_TOOL = "([^"]+)";/)[1];
const Arrivals=evaluate(transcript('arrivals'),{CODEMODE_TOOL},'Arrivals');
const rows=[];
const data=x=>x==null?'':JSON.stringify(x);
let testName,tests=0;
const view=({name,session,args,details})=>({name,session,args:data(args),details:data(details)});
class Trace extends Arrivals {
  constructor(session,wanted,tell) {
    const inbox=[];
    super(session,wanted,call=>{tell(call);inbox.push(view(call));});
    this.row={name:testName,session,events:[]};
    rows.push(this.row);
    this.inbox=inbox;
  }
  record(event) {this.row.events.push({...event,delivered:this.inbox.splice(0)});}
  refs(refs) {
    super.refs(refs);
    this.record({op:'refs',refs:Object.fromEntries([...refs].map(([id,r])=>[id,data(r.args)]))});
  }
  live(slots,nested) {
    super.live(slots,nested);
    const view=(s,parent='')=>({id:s.callId,name:s.name,parent,status:s.status,args:data(s.arguments),
      details:data(s.details),summary:s.summary!==undefined,failed:s.summary?.isError===true});
    this.record({op:'live',slots:[...[...slots.values()].map(s=>view(s)),
      ...[...nested].flatMap(([id,group])=>group.map(s=>view(s,id)))]});
  }
  items(items) {
    super.items(items);
    this.record({op:'items',entries:items.filter(i=>i.kind==='entry').map(({entry})=>{
      const m=entry.model?.[0];
      return {id:entry.id,kind:entry.kind,call:m?.toolCallId??'',name:m?.toolName??'',
        failed:m?.isError===true,details:data(m?.details),calls:m?.details?.calls??[]};
    })});
  }
}
const test=transcript('test/arrivals.test');
const wanted=test.match(/const OPEN = "([^"]+)";/)[1];
evaluate(test,{Arrivals:Trace,assert,describe:(_,f)=>f(),it:(name,f)=>{testName=name;f();tests++;}});
assert.equal(tests,7);

// Additional transitions cover an old suffix, a skipped non-entry row,
// cut arguments and an ignored tool in the same result as a delivered one.
testName='Replay and malformed listed calls';
const a=new Trace('s2',tool=>tool===wanted,()=>{});
const id='s3';
const parent=new Map([[id,{name:CODEMODE_TOOL,status:'running',callId:id}]]);
a.live(parent,new Map());
const calls=['{"partial":','[1]','true','null','{"ok":1}'].map((args,i)=>({id:i+1,name:wanted,args,status:'ok'}));
calls.push({id:6,name:wanted,args:'{}',status:'error'},{id:7,name:'ignored',args:'{}',status:'ok'});
const suffix=[{kind:'entry',entry:{id:1,kind:'pi.user'}},{kind:'other'},
  {kind:'entry',entry:{id:2,kind:'pi.tool-result',model:[{toolName:CODEMODE_TOOL,toolCallId:id,details:{calls}}]}}];
a.items(suffix);
a.live(parent,new Map());
a.items(suffix);
a.live(new Map(),new Map());
assert.deepEqual(a.row.events[1].delivered.map(x=>x.args),['{}','{}','{}','{}','{"ok":1}']);
assert.equal(a.row.events[3].delivered.length,0);

const events=rows.flatMap(row=>row.events);
console.log('Pi transcript arrivals',tests,'tests,',rows.length,'sessions,',events.length,'events,',
  events.flatMap(e=>e.delivered).length,'deliveries');
save('internal/roomtranscript/testdata/pi-arrivals.json',{wanted,rows});
