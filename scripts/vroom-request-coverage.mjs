// Build a callback inventory from pinned Git objects, independently of
// the replay drivers. A citation alone never counts as a case.
import assert from 'node:assert/strict';
import {readFileSync,writeFileSync} from 'node:fs';

export function checkRequestCoverage({revision,git,ls,mode}){
  const dir='apps/roam/test/things/';
  const files=ls(dir.slice(0,-1)).filter(x=>/^request-[a-z-]+\.test\.ts$/.test(x));
  const source=path=>git('cat-file','blob',revision+':apps/roam/'+path);
  const suites=new Map();
  const table=[];
  const outstanding=[];
  const upstream='https://github.com/earendil-works/pi/blob/'+revision+'/'+dir;
  const targets=['request_rules','requests','request_inbox','session_requests','request_elevation'];
  for(const fixture of targets){
    const path='../hashish/testing/testdata/'+fixture+'.json';
    const trace=JSON.parse(readFileSync(new URL(path,import.meta.url)));
    assert.equal(trace.revision,revision);
    for(const entry of trace.cases){
      const suite=entry.suite??(fixture==='session_requests'?'request-session':fixture.replace('_','-'));
      if(!suites.has(suite))suites.set(suite,new Map());
      const rows=suites.get(suite);
      const title=entry.title??entry;
      assert.ok(!rows.has(title),'duplicate replay '+title);
      rows.set(title,{fixture,line:entry.line});
    }
  }

  let total=0,covered=0;
  for(const name of files){
    const suite=name.split('.')[0];
    const text=source('test/things/'+name);
    const pending=new Map(suites.get(suite));
    const tests=[...text.matchAll(/^[ \t]*(?:it|test)\(\s*(["`])(.+?)\1,/gm)];
    assert.equal(tests.length,[...text.matchAll(/^[ \t]*(?:it|test)(?:\.|\()/gm)].length,name);
    assert.ok(tests.length>0,name);
    const count=total,matched=covered;
    const drivers=new Set();
    const seen=new Set();
    for(const test of tests){
      const line=text.slice(0,test.index+test[0].indexOf(test[1])).split('\n').length;
      const selector=test[2].match(/\$\{(\w+)\}/);
      let variants=[test[2]];
      if(selector){
        // These two declarations register one callback per loop value.
        const key=selector[1];
        assert.ok(['failure','grant'].includes(key));
        const loop=text.slice(0,test.index).split('for (const '+key+' of ').at(-1);
        const values=JSON.parse(loop.split(' as const)')[0]);
        variants=values.map(v=>test[2].replace(selector[0],v));
      }
      for(const title of variants){
        assert.ok(!seen.has(title),'duplicate callback '+title);
        seen.add(title);
        total++;
        const replay=pending.get(title);
        if(!replay){
          outstanding.push({suite,title,line,url:upstream+name+'#L'+line});
          continue;
        }
        if(replay.line!==undefined)assert.equal(replay.line,line,title);
        drivers.add(replay.fixture);
        pending.delete(title);
        covered++;
      }
    }
    assert.equal(pending.size,0,'unmatched fixture entries '+[...pending.keys()].join(', '));
    for(const fixture of drivers){
      const replay=readFileSync(new URL('../hashish/testing/'+fixture+'_test.v',import.meta.url),'utf8');
      assert.ok(replay.includes('testdata/'+fixture+'.json'),fixture+' must read its trace');
    }
    suites.delete(suite);
    const linked=[...drivers].map(f=>'[V test](../../hashish/testing/'+f+'_test.v) · [trace](../../hashish/testing/testdata/'+f+'.json)').join(', ');
    table.push('| ['+suite+']('+upstream+name+') | '+(total-count)+' | '+(covered-matched)+' | '+(linked||'Open')+' |');
  }
  assert.equal(suites.size,0,'fixture without a matching suite');
  assert.equal(covered+outstanding.length,total);
  assert.deepEqual([...new Set(outstanding.map(x=>x.suite))],['request-thing']);
  const lines=[
    '# Things request coverage','',
    '**'+covered+' of '+total+' callbacks** have a pinned fixture and a V replay. '+outstanding.length+' callbacks remain open. These counts track the Things request tests only. See [quality checks](quality.md#elevation-requests) for run results and the limits of the test host.','',
    'The [inventory](../../scripts/vroom-request-coverage.mjs) checks file names, callback titles, loop variants, trace revisions and source locations where recorded. Run the comparisons and V tests separately to verify behavior.','',
    '| Pi test file | Callbacks | In replay | Evidence |','| --- | ---: | ---: | --- |',...table,
  ];
  for(const suite of new Set(outstanding.map(x=>x.suite))){
    const cases=outstanding.filter(x=>x.suite===suite);
    lines.push('','## '+(suite==='request-thing'?'Make requests':'Elevation requests')+' ('+cases.length+')','');
    for(const item of cases)lines.push('- [Line '+item.line+']('+item.url+') '+item.title);
  }
  lines.push('','## Reproduce','','```sh','node scripts/vroom-inventory.mjs ../pi --check');
  for(const f of targets)lines.push('node --disable-warning=ExperimentalWarning scripts/vroom-'+f.replaceAll('_','-')+'-conformance.mjs ../pi --check');
  for(const f of targets)lines.push('v -cc gcc -cflags -pipe hashish/testing/'+f+'_test.v');
  lines.push('```','');
  const output=new URL('../docs/vroom/request-coverage.md',import.meta.url);
  if(mode==='--write')writeFileSync(output,lines.join('\n'));
  else assert.equal(readFileSync(output,'utf8'),lines.join('\n'));
  console.log('Things requests',files.length,'files',total,'callbacks',covered,'in replay',outstanding.length,'open');
}
