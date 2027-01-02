// List every test declared by this pinned plugin. Keep callback execution,
// captured inputs and the independent V assertions separate in the report.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync, writeFileSync} from 'node:fs';
import {revision,source,save,evaluate} from './lib-pinned-roam.mjs';

const dir='apps/roam/plugins/context/test/';
const escape=s=>s.replaceAll('|','&#124;').replaceAll('[','&#91;').replaceAll(']','&#93;')
  .replaceAll('`','&#96;').replaceAll('<','&lt;').replaceAll('>','&gt;');
const slots=(name,start,end)=>end===start+1 ? name+'['+start+']' : name+'['+start+'…'+(end-1)+']';
const fixture=name=>'hashish/internal/roomcontext/testdata/pi-context-'+name+'.json';

export function checkContextReplays(traces){
  const entries=execFileSync('git',['--no-replace-objects','-C',process.argv[2],'ls-tree','-r','--name-only',revision,dir],
    {encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}})
    .split('\n').filter(f=>/\.test\.tsx?$/.test(f)).map(f=>f.slice(dir.length));
  assert.equal(entries.length,8);
  const load=name=>{
    const d=JSON.parse(readFileSync(new URL('../'+fixture(name),import.meta.url)));
    assert.equal(d.revision,revision);
    return d;
  };
  const tools=load('tools'),panel=load('panel');
  assert.equal(tools.tests.length,20);
  assert.equal(traces.length,tools.tests.length);
  assert.equal(panel.cases.length,7);
  const ranges=new Map();
  for(const [i,row] of traces.entries()){
    for(const [key,[start,begin,end]] of Object.entries(row)){
      assert.equal(start,ranges.get(key)??0,'Unassigned input before '+key+' for test '+i);
      assert.ok(begin>=start && end>=begin && end<=tools[key].length);
      ranges.set(key,end);
    }
  }
  for(const field of ['excerpts','cases','controls','changes'])assert.equal(ranges.get(field),tools[field].length,field);
  const lines=[
    '# Context plugin test map','',
    'The pinned context plugin declares 27 tests in eight files. The tools comparison executes 20 callbacks. The settings comparison executes seven callbacks in Chromium. This index checks the revision, file set, title, order and recorded input range for each callback. Positions start at zero. Ranges include both ends.','',
    'The [tool tests](../../hashish/internal/roomcontext/context_test.v) replay the recorded history responses, handoff decisions, excerpts and settings changes. They check six card states and eight guidance states separately. A shared check covers only that aspect of a callback. Suite setup is listed on the first row of a file. Cases for the history-read suite use its original selectors against a seeded conversation. The [panel tests](../../hashish/internal/roomcontext/panel_test.v) replay the observations from each browser case. See [recovery tests](../../hashish/internal/roomcontext/recovery_test.v) and [scope](quality.md#conversation-context-tools). These local tests use controlled identities, workspaces and browser services.',''
  ];
  const used=new Set();
  for(const file of entries.sort()){
    const web=['switches.stand-ins.test.tsx','search-limit.test.ts'].includes(file);
    const group=web?'panel':'tools';
    const code=source('plugins/context/test/'+file);
    const found=[...code.matchAll(/^[ \t]*it\(\s*("(?:[^"\\]|\\.)*")\s*,/gm)];
    assert.ok(found.length>0,file);
    assert.equal(found.length,[...code.matchAll(/^[ \t]*(?:it|test)(?:\.(?:skip|only|todo))?\s*\(/gm)].length,file);
    const matches=web ? panel.cases.map((row,i)=>({i,name:row.title,phone:row.phone})).filter(t=>t.phone===(file==='search-limit.test.ts'))
      : tools.tests.map((row,i)=>({...row,i})).filter(t=>t.file===file);
    assert.equal(found.length,matches.length,file);
    lines.push('## '+file,'','[Comparison](../../scripts/vroom-context-'+group+'-conformance.mjs) · [Recorded inputs](../../'+fixture(group)+')','',
      '| Pi line | Test | Callback | V replay inputs |','| ---: | --- | --- | --- |');
    for(const [index,match] of found.entries()){
      const {name,i}=matches[index];
      assert.equal(name,JSON.parse(match[1]),file+' case '+(index+1));
      const number=code.slice(0,match.index).split('\n').length;
      const slot=(web?'cases':'tests')+'['+i+']';
      const id=group+'/'+slot;
      assert.ok(!used.has(id),id);
      used.add(id);
      const inputs=[];
      if(web){
        assert.ok(panel.cases[i].steps.length>0);
        inputs.push(panel.cases[i].steps.length+' panel observations');
      }else{
        for(const [key,[start,begin,end]] of Object.entries(traces[i])){
          if(begin>start)inputs.push('Suite setup `'+slots(key,start,begin)+'`');
          if(end>begin)inputs.push('`'+slots(key,begin,end)+'`');
        }
        if(file==='handoff-card.test.ts')inputs.push('Shared handoff card states');
        if(file==='web.test.tsx')inputs.push('Shared tool card states');
        if(file==='history-tools.test.ts' && index===2)inputs.push('Shared guidance states');
      }
      assert.ok(inputs.length>0,'No replay input for '+id);
      lines.push('| ['+number+'](https://github.com/earendil-works/pi/blob/'+revision+'/'+dir+file+'#L'+number+') | '+escape(name)+' | `'+slot+'` | '+inputs.join(', ')+' |');
    }
    lines.push('');
  }
  assert.equal(used.size,27);
  const report=new URL('../docs/vroom/context-replays.md',import.meta.url);
  if(process.argv[3]==='--write')writeFileSync(report,lines.join('\n'));
  else assert.equal(readFileSync(report,'utf8'),lines.join('\n'),'Regenerate the context replay map');
  console.log('Matched',used.size,'declarations to distinct entries across',entries.length,'pinned context files');
}


// Run the actual pinned searchOrNone with a controlled timer and a local
// Chord object. Only the deadline and result category are compared.
export async function checkSearchDeadline(){
  const body=source('plugins/context/history-tools.ts');
  const start=body.indexOf('const SEARCH_WAIT_MS =');
  const end=body.indexOf('function unavailable()',start);
  assert.ok(start>0 && end>start);
  const cases=[];
  for(const [name,at] of [['ready',25],['edge',4999],['timeout',5000],['cancel',5000],['denied',0]]){
    let timer,cleared=false,deadline;
    const caller=new AbortController();
    const index=Symbol('index');
    const searchOrNone=evaluate(body.slice(start,end),{
      SearchHistory:index,
      withCancel(parent){
        const child=new AbortController();
        return {context:{...parent,abortSignal:child.signal},cancel:reason=>child.abort(reason)};
      },
      setTimeout(fn,ms){assert.equal(timer,undefined);deadline=ms;timer=fn;return fn},
      clearTimeout(token){assert.equal(token,timer);cleared=true},
      chord:(fn,ctx)=>fn(ctx)
    },'searchOrNone');
    const ctx={
      abortSignal:caller.signal,
      async get(key){
        assert.equal(key,index);
        return {async search(_,bounded){
          if(name==='denied')throw Error('denied');
          if(at>=deadline)timer();
          if(name==='cancel')caller.abort();
          if(bounded.abortSignal.aborted)throw bounded.abortSignal.reason;
          return {name};
        }};
      }
    };
    let outcome;
    try{
      const result=await searchOrNone({},ctx);
      outcome=result===undefined?'unavailable':result.name===name?'reply':'unexpected';
    }catch(err){
      assert.ok(err.message==='denied' || err.message==='context: the search index is not available');
      outcome='refused';
    }
    assert.equal(cleared,true);
    assert.equal(deadline,5000);
    assert.equal(outcome,({ready:'reply',edge:'reply',timeout:'unavailable',cancel:'refused',denied:'refused'})[name]);
    cases.push({name,at,deadline,outcome});
  }
  save('internal/roomcontext/testdata/pi-context-wait.json',{cases});
  console.log('Compared',cases.length,'pinned search deadline outcomes and timer cleanup');
}
