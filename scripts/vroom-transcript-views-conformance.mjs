// Pi transcript reveal and committed-row playback (MIT, docs/vroom/PI-LICENSE).
// Record opaque identities. The trace never retains a live card registry.
import assert from 'node:assert/strict';
import {setFlagsFromString} from 'node:v8';
import {runInNewContext} from 'node:vm';
import {evaluate,save,source} from './lib-pinned-roam.mjs';

const read=name=>source('plugins/transcript/'+name+'.ts');
const tests=[],checks=[],sessions=[],openings=[],views=[];
const suite={assert,describe:(_,fn)=>fn(),it:(title,run)=>tests.push({title,run})};
const ids={session:x=>x},base={INPUT_ENTRY:'pi.input',ChatEntry:{kind:'pi.chat'},epochOf:x=>x};
const content=evaluate(read('content'),base,'{answerOf,entryTime,contextText}');
const cards=evaluate(read('cards'),{},'{standaloneTools,resultPlacement,isStandalone,listedArgs,listedCalls}');
const detail=evaluate(read('detail').split('export const DetailLevel')[0],{},'{groupsNotes}');
const rows=evaluate(read('rows'),{...base,...content,...detail,...cards,githubTags:[]},
  '{stepId,thoughtId,answerKey,CallCache,committedRows}');
const spec=evaluate(read('reveals'),{...rows,TextReveal:{createHandle:()=>({revealing:false})}},
  '{Reveals,openedTexts}');
const convert=list=>list.map(({key,kind,steps})=>({key,kind,
  thoughts:(steps??[]).filter(s=>s.kind==='thought').map(s=>content.entryTime(s.entry))}));
function openedTexts(list,stream){
  const result=spec.openedTexts(list,stream);
  openings.push({list:convert(list),at:stream?.timestamp??-1,keys:[...result]});
  return result;
}
let next=0;
const objects=new WeakMap(),scalars=new Map();
function ref(item){
  if(item===undefined)return 0;
  const map=item!==null&&['function','object'].includes(typeof item)?objects:scalars;
  if(!map.has(item))map.set(item,++next);
  return map.get(item);
}
class Reveals extends spec.Reveals {
  events=[];
  constructor(opened){
    super(opened);
    sessions.push({opened:[...opened],events:this.events});
    const register=this.subscribe;
    this.subscribe=callback=>{
      this.events.push({op:'listen'});
      const stop=register(callback);
      return ()=>{stop();this.events.push({op:'stop'});};
    };
  }
  of(key){
    const reveal=super.of(key);
    if(!this.building)this.events.push({op:'of',key,origin:reveal.from,id:ref(reveal)});
    return reveal;
  }
  kept(key){
    const reveal=super.kept(key);
    this.events.push({op:'kept',key,origin:reveal?.from??'',id:ref(reveal)});
    return reveal;
  }
  arrived(list){
    this.building=true;
    super.arrived(list);
    this.building=false;
    this.events.push({op:'arrived',list:convert(list)});
  }
  writing(key,writing){
    super.writing(key,writing);
    this.events.push({op:'writing',key,writing,any:this.anyWriting()});
  }
}
evaluate(read('test/reveals.test'),{...suite,...rows,openedTexts,Reveals});
const NativeCache=evaluate(read('row-cache'),{},'RowCache');
let inputs;
class RowCache extends NativeCache {
  row(key,deps,build){
    inputs.push({key,deps:deps.map(ref)});
    return super.row(key,deps,build);
  }
}
const shared=evaluate(read('committed-rows'),{...detail,...cards,...rows,RowCache},'sharedRows');
const until=source('test/until.ts');
const collected=evaluate(until.slice(until.indexOf('export async function collected'),until.indexOf('/** A deadline code')),
  {setFlagsFromString,runInNewContext},'collected');
function sharedRows(model,items,cards,session,detail,reveal){
  inputs=[];
  const result=shared(model,items,cards,session,detail,reveal);
  const version={session,items:ref(items),cards:ref(cards),detail,reveal:reveal??0};
  views.push({model:ref(model),version,inputs,id:ref(result),rows:result.map(ref)});
  return result;
}
evaluate(read('test/committed-rows.test'),{...suite,sharedRows,ids,collected});
assert.equal(tests.length,8);
for(const {title,run} of tests){
  await run();
  checks.push(title);
}
assert.equal(views.length,11);
save('internal/roomtranscript/testdata/pi-views.json',{checks,sessions,openings,views});
