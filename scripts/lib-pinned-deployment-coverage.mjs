// Tie each pinned declaration to a unique replay input. The V bridges run
// in their own comparison scripts. Matching a title is not a test result.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {revision,source} from './lib-pinned-roam.mjs';

const datasets=[
  ['agent-apply-replaced','agent-control','cases','agent-control',13,1],
  ['agent-e2e','agent-control','sessions','agent-control',0,2],
  ['agent-tools','agent-control','cases','agent-control',0,13],
  ['answer','control-answers','cases','control-answers',0,12],
  ['cards','control-cards','cases','control-cards',0,2],
  ['new-plugin','plugin-creation','cases','source-publication',0,4],
  ['page-error-lines','plugin-failures','controlCases','plugin-failures',0,2],
  ['plugin-states','control','tests','plugin-control',0,22],
  ['plugins-e2e','deployment','cases','deployment',0,21],
  ['plugins-object','owner-panel','owners','owner-panel',0,10],
  ['sources-e2e','source-publication','cases','source-publication',0,5],
  ['sources-object','source-control','cases','source-control',0,30],
  ['switches','owner-panel','switches','owner-panel',0,9],
  ['tool-names','plugin-failures','catalog','plugin-failures',0,1]
];
function filename(name){return name+'.test.'+(name==='cards'?'tsx':'ts')}
const cell=text=>text.replaceAll('|','&#124;').replaceAll('[','&#91;').replaceAll(']','&#93;')
  .replaceAll('`','&#96;').replaceAll('<','&lt;').replaceAll('>','&gt;');
export function checkControlReplays(){
  const path='apps/roam/plugins/control/test/';
  const files=execFileSync('git',['--no-replace-objects','-C',process.argv[2],'ls-tree','-r','--name-only',revision,path],
    {encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}})
    .split('\n').filter(f=>/\.test\.tsx?$/.test(f)).map(f=>f.slice(path.length));
  assert.deepEqual(files.sort(),datasets.map(([name])=>filename(name)).sort());
  const lines=[
    '# Control plugin test map','',
    'Each of the 134 direct test declarations in the 14 pinned control files has one matching replay entry. The check matches file, title, order, revision and entry count. Array positions start at zero. A match identifies the test input. Run the linked comparisons and V suites to check behavior.','',
    'See the [replay guide](plugin-testing.md#replay-plugin-rollouts), [test scope](quality.md#plugin-rollout-recovery) and [bundle index](bundled-replay.md). Test adapters supply local sessions, fixture code and process supervision. These results cover selected behavior of the production interfaces.',''
  ];
  const seen=new Set(),sizes=new Map();
  for(const [name,fixture,field,runner,start,count] of datasets){
    const file=filename(name),ref='plugins/control/test/'+file;
    const src=source(ref);
    const pathToFixture='hashish/internal/roomplugins/testdata/pi-'+fixture+'.json';
    const data=JSON.parse(readFileSync(new URL('../'+pathToFixture,import.meta.url)));
    assert.equal(data.revision,revision);
    const steps=data[field];
    sizes.set(fixture+'/'+field,steps.length);
    const found=[...src.matchAll(/^[ \t]*it\(\s*("(?:[^"\\]|\\.)*")\s*,/gm)];
    assert.equal(found.length,count,file);
    lines.push('## '+file,'','[Comparison](../../scripts/vroom-'+runner+'-conformance.mjs) · [Recorded inputs](../../'+pathToFixture+')','',
      '| Pi line | Test | Replay entry |','| ---: | --- | --- |');
    for(const [i,match] of found.entries()){
      const title=JSON.parse(match[1]);
      const row=steps[start+i];
      assert.equal(typeof row==='string'?row:row.title,title,file+' case '+(i+1));
      const number=src.slice(0,match.index).split('\n').length;
      const slot=field+'['+(start+i)+']';
      const key=fixture+'/'+slot;
      assert.ok(!seen.has(key),key);
      seen.add(key);
      lines.push('| ['+number+'](https://github.com/earendil-works/pi/blob/'+revision+'/apps/roam/'+ref+'#L'+number+') | '+cell(title)+' | `'+slot+'` |');
    }
    lines.push('');
  }
  assert.equal([...sizes.values()].reduce((a,b)=>a+b,0),134);
  assert.equal(seen.size,134);
  const report=new URL('../docs/vroom/control-replays.md',import.meta.url);
  if(process.argv[3]==='--write')writeFileSync(report,lines.join('\n'));
  else assert.equal(readFileSync(report,'utf8'),lines.join('\n'),'Regenerate the control replay map');
  console.log('Matched',seen.size,'declarations to distinct entries across',files.length,'pinned control files');
}
