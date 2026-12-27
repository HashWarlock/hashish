// Exercise the pinned event queue, Durable partial writer and Chord tracker
// with deterministic public markers. No provider call or private data.
import assert from 'node:assert/strict';
import {readFileSync,writeFileSync} from 'node:fs';

export async function compareBlocks(pi,createStream,revision,mode) {
  const copy=value=>JSON.parse(JSON.stringify(value));
  const binding={provider:'local',model:'billing/v1'};
  const head={role:'assistant',...binding};
  const cases=[];
  async function collect(label,events,reason) {
    const stream=createStream();
    const partial={...head,stopReason:'pending',content:[]};
    const tracker=pi.track({generation:{attempt:1}});
    const changes=new pi.PartialChanges();
    const steps=[];
    for(const frame of events) {
      const {type,contentIndex:i}=frame;
      const [kind,part]=type.split('_');
      if(part==='start') {
        assert.equal(i,partial.content.length);
        partial.content.push(kind==='toolcall' ?
          {type:'toolCall',id:frame.id,name:frame.name,arguments:{}}:
          {type:kind,[kind]:'',...(frame.redacted?{redacted:true}:{})});
      } else if(part==='delta' && kind!=='toolcall') {
        partial.content[i][kind]+=frame.delta;
      } else if(part==='end') {
        if(kind==='toolcall') partial.content[i]=copy(frame.toolCall);
        else partial.content[i][kind]=frame.content;
      }
      const event={...frame,partial};
      stream.push(event);
      changes.observe(event);
      const snapshot=copy(partial);
      const taken=changes.take(snapshot);
      const change=tracker.beginChange();
      changes.commit(change.state.generation,snapshot,taken);
      tracker.adopt(change.prepare());
      const content=copy(tracker.value.generation.message.content);
      steps.push({frame:{sequence:steps.length,...frame},content});
    }
    const error=['aborted','error'].includes(reason);
    const final={...head,stopReason:reason,content:copy(partial.content)};
    const type=error?'error':'done';
    const frame={sequence:steps.length,type,reason,...(error?{}:{message:copy(final)})};
    stream.push({type,reason,[error?'error':'message']:final});
    steps.push({frame,content:copy(final.content)});
    stream.push({type:'text_delta',contentIndex:0,delta:'late',partial});
    const observed=[];
    for await(const event of stream) observed.push(event.type);
    assert.deepEqual(observed,steps.map(s=>s.frame.type));
    assert.equal(await stream.result(),final);
    const answer=reason==='stop'?final.content.filter(b=>b.type==='text').map(b=>b.text).join(''):'';
    cases.push({label,steps,...(answer.trim()?{answer}:{})});
  }
  const start={type:'start',...binding};
  const begin=(type,contentIndex,data={})=>({type:type+'_start',contentIndex,...data});
  const part=(type,contentIndex,delta)=>({type:type+'_delta',contentIndex,delta});
  const end=(type,contentIndex,content)=>({type:type+'_end',contentIndex,content});
  const tool={type:'toolCall',id:'row',name:'lookup',arguments:{key:'A1',count:2}};
  const toolStart=begin('toolcall',2,{id:tool.id,name:tool.name});
  const toolEnd={type:'toolcall_end',contentIndex:2,toolCall:tool};
  const text=[begin('text',0),part('text',0,'Billing'),end('text',0,'Billing')];
  for(const first of ['thinking','text']) {
    const t=Number(first==='thinking'),s=1-t;
    const intro=[start,begin(first,0),begin(first==='thinking'?'text':'thinking',1),
      part('thinking',s,'A'),part('text',t,'Ship'),part('thinking',s,'🚀'),part('text',t,'?')];
    for(const suffix of ['same','replace','shorten']) {
      const final={same:'Ship?',replace:'Hold!',shorten:'Go'}[suffix];
      await collect(first+'-'+suffix,[...intro,end('text',t,final),begin('text',2),
        part('text',2,' April'),end('thinking',s,'A🚀'),end('text',2,' April')],'stop');
    }
    await collect(first+'-abort',intro,'aborted');
    await collect(first+'-tool',[...intro,toolStart,part('toolcall',2,'{"key":"A'),
      end('thinking',s,'A🚀'),part('toolcall',2,'1","count":'),end('text',t,'Ship?'),
      part('toolcall',2,'2}'),toolEnd],'toolUse');
  }
  await collect('redacted',[start,begin('thinking',0,{redacted:true}),end('thinking',0,''),
    begin('text',1),part('text',1,'Review'),end('text',1,'Review')],'stop');
  await collect('interleaved-summary',[start,begin('thinking',0),part('thinking',0,'A'),
    begin('thinking',1),part('thinking',1,'C'),part('thinking',0,'B'),end('thinking',1,'C'),
    end('thinking',0,'AB'),begin('text',2),end('text',2,'Ready')],'stop');
  await collect('no-deltas',[start,...text,begin('thinking',1),end('thinking',1,'B'),toolStart,toolEnd],'toolUse');
  await collect('length',[start,...text],'length');
  await collect('deferred',[start],'deferred');
  await collect('empty',[start],'stop');
  await collect('setup-error',[],'error');
  await collect('transport-error',[start,begin('text',0),part('text',0,'Unfinished')],'error');
  const path=new URL('../hashish/internal/durable/testdata/pi-provider-blocks.json',import.meta.url);
  const payload=JSON.stringify({revision,...binding}).slice(0,-1)+',\n"cases":[\n'+
    cases.map(c=>'  '+JSON.stringify(c)).join(',\n')+'\n]}\n';
  if(mode==='--write') writeFileSync(path,payload);
  else assert.equal(readFileSync(path,'utf8'),payload,'Provider block transitions changed');
  console.log('Provider blocks',cases.length,'traces',cases.flatMap(c=>c.steps).length,'frames',mode);
}
