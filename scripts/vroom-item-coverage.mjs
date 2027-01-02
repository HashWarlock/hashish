// Count upstream callbacks from Git independently of the result files.
// This inventory never executes the TypeScript or accepts a title alone.
import assert from 'node:assert/strict';
import {readFileSync,writeFileSync} from 'node:fs';

const suites=[
  ['test/things/list-objects.test.ts','item_lists'],
  ['test/things/override-state.test.ts','creation_page'],
  ['plugins/things/test/add-offers.test.ts','creation_page'],
  ['plugins/things/test/from-label.stand-ins.test.tsx','item_lists'],
];
const read=path=>readFileSync(new URL('../hashish/testing/'+path,import.meta.url),'utf8');

function callbacks(text,labels){
  const lines=text.split('\n');
  if(labels){
    // A single parameterized declaration runs for each [params, marker, text].
    assert.equal(lines.filter(s=>s.trim().startsWith('it(')).length,1);
    const rows=[];
    for(const [n,s] of lines.entries()){
      const m=s.match(/^\s*\[\{(?: from: (\w+) )?\}, "(here|above)", "([^"]+)"\],$/);
      if(m)rows.push({line:n+1,title:m[3],marker:m[2],from:m[1]?.toLowerCase()??''});
    }
    assert.equal(rows.length,4);
    return rows;
  }
  return lines.flatMap((s,n)=>{
    if(!/^\s*(it|test)[(.]/.test(s))return [];
    const m=s.match(/^\s*it\(("(?:[^"\\]|\\.)*"),/);
    assert.ok(m,'Unrecognized callback at '+(n+1));
    return [{line:n+1,title:JSON.parse(m[1])}];
  });
}

export function itemCoverage({revision,git},load=read){
  const traced=new Map();
  let labels;
  for(const runner of new Set([...suites.map(([,name])=>name),'sharing'])){
    const trace=JSON.parse(load('testdata/'+runner+'.json'));
    assert.equal(trace.revision,revision);
    assert.ok(load(runner+'_test.v').includes('testdata/'+runner+'.json'));
    if(runner==='item_lists')labels=trace.labels;
    for(const c of trace.cases){
      const key=c.file+'#'+c.line;
      assert.ok(!traced.has(key),'Duplicate callback '+key);
      assert.ok(c.steps.length>0,'Empty trace '+key);
      traced.set(key,{runner,title:c.title});
    }
  }
  const results=suites.map(([file,runner])=>{
    const probe=file.endsWith('.tsx');
    const all=callbacks(git('cat-file','blob',revision+':apps/roam/'+file),probe);
    const open=[];
    if(probe)assert.deepEqual(labels,all.map(({from,marker,title})=>({from,marker,text:title})));
    else for(const c of all){
      const key=file+'#'+c.line;
      if(!traced.has(key)){open.push(c);continue;}
      const expected=file==='test/things/list-objects.test.ts'&&traced.get(key).runner==='sharing'?'sharing':runner;
      assert.deepEqual(traced.get(key),{runner:expected,title:c.title},key);
      traced.delete(key);
    }
    return {file,runner,total:all.length,open};
  });
  assert.equal(traced.size,0,'Unmatched callback '+[...traced.keys()].join(', '));
  return results;
}

export function checkItemCoverage(options){
  const data=itemCoverage(options);
  const url='https://github.com/earendil-works/pi/blob/'+options.revision+'/apps/roam/';
  const total=data.reduce((sum,x)=>sum+x.total,0);
  const open=data.reduce((sum,x)=>sum+x.open.length,0);
  const lines=['# Workspace list and menu coverage','',
    '**'+(total-open)+' of '+total+' cases** have direct V replays across these four files. The label component uses four parameterized cases. Its hooks and rendered elements run in stand-ins. See [executed checks](quality.md#workspace-item-lists-and-the-new-menu) for the scope of the comparison.','',
    '| Pinned file | Cases | In replay | Left | Evidence |','|---|---:|---:|---:|---|'];
  for(const {file,runner,total,open} of data){
    lines.push('| ['+file+']('+url+file+') | '+total+' | '+(total-open.length)+' | '+open.length+
      ' | [V test](../../hashish/testing/'+runner+'_test.v) · [Trace](../../hashish/testing/testdata/'+runner+'.json)'+
      (file==='test/things/list-objects.test.ts'?' · [Sharing](../../hashish/testing/sharing_test.v) · [Trace](../../hashish/testing/testdata/sharing.json)':'')+' |');
  }
  if(!open)lines.push('','All original cases in these four files have matching traces. This inventory covers 22 item and 46 sharing cases in the list suite. Four sharing cases use raw cache inputs. The other 42 use a signed V test host. The [acceptance ledger](acceptance.md) tracks the remaining integration, plugin and device work.');
  else lines.push('','## Remaining cases','',
    'These are original Pi test titles. A related V test counts only when the same callback has a trace. The [acceptance ledger](acceptance.md) tracks broader plugin and device work separately.','');
  for(const r of data)for(const c of r.open)lines.push('- [Line '+c.line+']('+url+r.file+'#L'+c.line+') '+c.title);
  const out=new URL('../docs/vroom/item-coverage.md',import.meta.url);
  const text=lines.join('\n')+'\n';
  if(options.mode==='--write')writeFileSync(out,text);
  else assert.equal(readFileSync(out,'utf8'),text,'Rebuild item-coverage.md with --write');
  console.log('Workspace lists and menus',total,'cases',total-open,'in replay',open,'open');
}
