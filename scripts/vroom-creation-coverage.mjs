// Count original creation callbacks independently of the conformance
// scripts. Never count general writer or policy tests as a callback replay.
import assert from 'node:assert/strict';
import {readFileSync,writeFileSync} from 'node:fs';

const fixtures = [
  {base:'internal/roomroles', trace:'creation_offers', test:'creation', suite:'test/things/makes.test.ts'},
  {base:'testing', trace:'agent_creation', test:'agent_creation'},
  {base:'testing', trace:'server_make', test:'server_make'},
  {base:'testing', trace:'composite', test:'composite', suite:'test/things/make.test.ts'},
  {base:'testing', trace:'pending_makes', test:'pending_makes'},
  {base:'testing', trace:'making_rules', test:'making_rules', suite:'test/things/making-rules.test.ts'},
];
const read = path => readFileSync(new URL('../hashish/'+path,import.meta.url),'utf8');

function callbacks(text, file) {
  const found = [...text.matchAll(/^[ \t]*(?:it|test)\(\s*(["`])(.+?)\1,/gm)];
  assert.ok(found.length,file);
  assert.equal(found.length,[...text.matchAll(/^[ \t]*(?:it|test)(?:\.|\()/gm)].length,file);
  return found.flatMap(match=>{
    const line = text.slice(0,match.index+match[0].indexOf(match[1])).split('\n').length;
    const title = match[2];
    if (!title.includes('${')) return [{title,line}];
    // Only this declaration runs twice. Read both variants without
    // evaluating any upstream code.
    const choice = '${fixed ? "fixed" : "a starter"}';
    assert.ok(title.includes(choice) && text.slice(0,match.index).trimEnd().endsWith('for (const fixed of [true, false]) {'),title);
    return ['fixed','a starter'].map(value=>({title:title.replace(choice,value),line}));
  });
}

export function creationCoverage({revision,git,ls}, load = read) {
  const dir = 'test/things/';
  const files = ls('apps/roam/test/things').filter(file=>/mak(?:e|ing).*\.test\.ts$/.test(file)).map(file=>dir+file);
  files.push('plugins/harness/test/agent-make.test.ts');
  const pending = new Map();
  for (const {base,trace,test,suite} of fixtures) {
    const data = base+'/testdata/'+trace+'.json';
    const replay = base+'/'+test+'_test.v';
    const fixture = JSON.parse(load(data));
    assert.equal(fixture.revision,revision);
    const testSource=load(replay);
    assert.ok(testSource.includes('testdata/'+trace+'.json'),replay);
    assert.ok(fixture.cases.length,trace);
    for (const [index,c] of fixture.cases.entries()) {
      if (trace==='composite') {
        const callback='fn test_composite_callback_'+c.line+'() ! {';
        assert.ok(testSource.includes(callback+'\n\tc := composite_trace()!.cases['+index+']\n\tassert c.line == '+c.line+'\n\treplay_composite(c)!\n}'),callback);
      }
      if (trace==='making_rules') {
        const suffix=c.line===263?(c.title.endsWith('(fixed)')?'_fixed':'_starter'):'';
        const callback='fn test_making_'+c.line+suffix+'() ! {';
        assert.ok(testSource.includes(callback+'\n\treplay_making(making_corpus()!.cases['+index+'])!\n}'),callback);
      }
      const name = c.file ?? suite;
      if (suite) assert.equal(name,suite);
      const key = name+'#'+c.title;
      assert.ok(!pending.has(key),'duplicate '+key);
      assert.ok(Array.isArray(c.steps) && c.steps.length>0,key);
      pending.set(key,{line:c.line,replay,data});
    }
  }
  const results = files.map(file=>{
    const source = git('cat-file','blob',revision+':apps/roam/'+file);
    const cases = callbacks(source,file);
    const names = new Set();
    const evidence = new Set();
    const open = [];
    for (const c of cases) {
      assert.ok(!names.has(c.title),c.title);
      names.add(c.title);
      const key = file+'#'+c.title;
      const match = pending.get(key);
      if (!match) { open.push(c); continue; }
      assert.equal(match.line,c.line,key);
      evidence.add('[V test](../../hashish/'+match.replay+') · [trace](../../hashish/'+match.data+')');
      pending.delete(key);
    }
    return {file,total:cases.length,open,evidence:[...evidence].join(', ')};
  });
  assert.equal(pending.size,0,'unmatched replay '+[...pending.keys()].join(', '));
  return results;
}

export function checkCreationCoverage(options) {
  const results = creationCoverage(options);
  const url = 'https://github.com/earendil-works/pi/blob/'+options.revision+'/apps/roam/';
  const total = results.reduce((n,r)=>n+r.total,0);
  const open = results.reduce((n,r)=>n+r.open.length,0);
  const core = results.slice(0,-1);
  const n = core.reduce((v,r)=>v+r.total,0);
  const lines = [
    '# Item and workspace creation coverage','',
    '**'+(n-core.reduce((v,r)=>v+r.open.length,0))+' of '+n+' core callbacks** have direct replays. The Harness plugin has a separate row. Each entry requires the pinned title, source line, a trace with steps and a V test that reads it. Related checks in other suites can exercise the same code.','',
    'See [results and scope](quality.md#signed-creation-and-atomic-workspace-parts) for executed tests. The [inventory](../../scripts/vroom-creation-coverage.mjs) checks coverage independently of execution. It counts both variants of the leaf rule.','',
    '| Source file | Callbacks | In replay | Remaining | Evidence |',
    '| --- | ---: | ---: | ---: | --- |',
  ];
  for (const r of results) lines.push('| ['+r.file+']('+url+r.file+') | '+r.total+' | '+(r.total-r.open.length)+' | '+r.open.length+' | '+(r.evidence||'Open')+' |');
  if (open) lines.push('','## Remaining callbacks','');
  else lines.push('','Every callback in these files has a replay. Other plugin APIs and production hosts are tracked separately in [acceptance](acceptance.md).','');
  for (const r of results) {
    if (!r.open.length) continue;
    lines.push('### '+r.file.split('/').at(-1),'');
    for (const c of r.open) lines.push('- [Line '+c.line+']('+url+r.file+'#L'+c.line+') '+c.title);
    lines.push('');
  }
  const out = new URL('../docs/vroom/creation-coverage.md',import.meta.url);
  if (options.mode==='--write') writeFileSync(out,lines.join('\n'));
  else assert.equal(readFileSync(out,'utf8'),lines.join('\n'),'Rebuild creation-coverage.md with --write');
  console.log('Creation including Harness',results.length,'files',total,'callbacks',total-open,'in replay',open,'open');
}
