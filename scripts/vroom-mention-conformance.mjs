// Node 24. Execute Pi's actual file ranking, search and single-directory
// completion, then replay the plugin tests with a local volume and worker.
import {checkLookup} from './lib-pinned-lookup.mjs';
import {checkMentionWorker} from './lib-pinned-mention-worker.mjs';
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo,mode]=process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length!==4)
  throw Error('Usage: node scripts/vroom-mention-conformance.mjs <pi-repository> --check|--write');
const {revision,projects}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[0-9a-f]{40}$/);
const git=(...args)=>execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'},
});
assert.equal(git('cat-file','-t',revision).trim(),'commit');
for (const path of ['apps/roam','packages/chord'])
  assert.equal(git('rev-parse','--verify',revision+':'+path).trim(),projects[path].tree);

// Use trusted Git blobs. Type-only imports disappear and the runtime names
// come from the pinned modules below. Only successful reader results occur.
const source=path=>git('cat-file','blob',revision+':'+path);
const roam=path=>source('apps/roam/'+path+'.ts');
function load(ts,names,deps={}) {
  const local=ts.replace(/^import (?:type )?\{[^}]+\} from "[^"]+";/gm,'');
  const code=stripTypeScriptTypes(local,{mode:'strip'}).replace(/^export /gm,'');
  assert.doesNotMatch(code,/^\s*(?:import|export)\b|\bimport\s*\(/m);
  return new Function(...Object.keys(deps),'"use strict";\n'+code+'\nreturn {'+names+'};')(...Object.values(deps));
}
const fold=load(roam('src/things/fold'),'foldName,wordsOf');
const {rankLabel}=load(roam('plugins/mentions/rank'),'rankLabel',fold);
const {dotted}=load(roam('plugins/files/dotted'),'dotted');
const context=load(source('packages/chord/src/context/index.ts'),'BACKGROUND_CONTEXT,awaitWithContext,withCancel,withAbortSignal,withTelemetry');
const mustFunction=roam('plugins/files/places').match(/^export function must<[^]*?^\}/m);
assert.ok(mustFunction);
const {must}=load(mustFunction[0],'must');
const imports={...context,dotted,must,rankLabel};
const {searchFiles,SEARCH_MAX}=load(roam('plugins/files/search'),'searchFiles,SEARCH_MAX',imports);
const {completeIn,COMPLETE_MAX}=load(roam('plugins/files/complete'),'completeIn,COMPLETE_MAX',imports);
assert.equal(SEARCH_MAX,20);
assert.equal(COMPLETE_MAX,20);

// Valid Vroom names are lowercase and have one stage. A slash selects
// that exact stage case-insensitively. Pi ranks only the basename there.
// The in-memory machine supplies the files in the caller's original order.
async function suggestions(query,paths) {
  assert.ok(query.length<=64 && /^[A-Za-z0-9._-]*(?:\/[A-Za-z0-9._-]*)?$/.test(query));
  if (!query.includes('/')) {
    const machine={env:{async listFiles() {
      return {ok:true,value:{entries:paths.map(path=>({path,kind:'file'})),truncated:false}};
    }}};
    const {files,partial}=await searchFiles(machine,'/',query,context.BACKGROUND_CONTEXT);
    assert.equal(partial,false);
    assert.ok(files.every(({path,kind,score})=>kind==='file' && score===rankLabel(query,path)));
    return files.map(file=>file.path);
  }
  const [stage,prefix]=query.split('/'), folder=stage.toLowerCase();
  assert.ok(Object.hasOwn(catalog,folder));
  const listing=paths.filter(p=>p.startsWith(folder+'/')).map(path=>({path,name:path.split('/')[1],kind:'file'}));
  let closed=0;
  const machine={env:{async openDirReader(at) {
    assert.equal(at,folder);
    return {ok:true,value:{
      async next(limit) {
        assert.ok(limit>=listing.length);
        return {ok:true,value:{entries:listing,done:true}};
      },
      async close() { closed++; },
    }};
  }}};
  const {entries,partial}=await completeIn(machine,folder,prefix,context.BACKGROUND_CONTEXT);
  assert.equal(closed,1);
  assert.equal(partial,false);
  assert.ok(entries.every(entry=>entry.kind==='file'));
  return entries.map(entry=>folder+'/'+entry.name);
}

const catalog={
  plan:['brief.md','outcome.md','release-checklist.md','api_v2.json','route.md','week-1.txt','week-10.txt','week-2.txt'],
  design:['api-contract-v2.json','api-contract-v1.json','data_flow.md','delivery-map.md','brief.md','a.md','access.txt','review.md'],
  build:['api.json','api-10.json','api-2.json','api_2.json','artifact.json','gateway.md','manifest.json','r'.repeat(55)+'.md'],
  verify:['review.md','release_checklist.md','contract.json','a-b.md','a_b.md','quality.txt','cases.txt','2026-11.json'],
  release:['notes.md','release.md','checklist.md','check-list.md','release-checklist.md','review.md','rollback.md','runbook.txt'],
  operate:['alert-v2.txt','audit.txt','delivery-runbook.md','health.json','incident.md','outcome.md','runbook.md','work_queue.json'],
  respond:['incident.md','incident-2026.md','incident_2026.md','handoff.md','log.txt','receipt.json','response.md','runbook.md'],
  retire:['data-retention.md','cleanup.json','final-review.md','handoff.md','receipt.json','sunset.txt','archive.txt','00.md'],
};
const paths=Object.entries(catalog).flatMap(([stage,names])=>names.map(name=>stage+'/'+name)).reverse();
const unique=values=>[...new Set(values)];
const basename=path=>path.split('/')[1];
const valid=path=>path.length<=64 && Object.hasOwn(catalog,path.split('/')[0]) &&
  /^[a-z]+\/[a-z0-9][a-z0-9_-]*\.(md|txt|json)$/.test(path);
assert.equal(paths.length,64);
assert.equal(Math.max(...paths.map(p=>p.length)),64);

// Retain concrete witnesses for all 20 subsequence scores, including the
// lowest nonempty score and rounding up at a half. Pi supplies the scores directly.
const fuzzy=new Map();
for (let span=3;span<=55;span++) for (let size=2;size<span;size++) {
  const query='a'.repeat(size-1)+'z';
  const name='a'.repeat(size-1)+'b'.repeat(span-size)+'z.md';
  const score=rankLabel(query,name);
  if (!fuzzy.has(score)) fuzzy.set(score,[query,name]);
}
assert.equal(fuzzy.size,20);
const labels=unique([...paths,...paths.map(basename),...[...fuzzy.values()].map(pair=>pair[1])]);
const terms=['','a','b','plan','Release','des','respond','retire','re','md','JSON','.md','.txt','.json','.',
  '-','_','-1','1','2','2026','0','00','01','11','-2','_2','v2','V-2','out','come','route','rev','check','list',
  'checklist','rele-che','CHECK_REL','release_checklist.md','re-le','lease','rck','rckl','rnr','rnbk','dfl','dlv',
  'API','api-c','api-v2','api_con','api.json','api-1','api_2','api.','i-','al','incident','inci','rct','r-t',
  'txt','rpt','r'.repeat(55),'r'.repeat(55)+'.md','x'.repeat(64),'zzzz'];
const queries=unique([...terms,' ','  RELEASE  ','  plan/outcome.md  ','list rel','check  rel','API contract',
  'check check','  QA  ','rel_---check','_._','...','?','+','a*b','*2','@api','/','/a','./api','plan/',
  'verify/a-b.md','build/api.json','b/a','PLAN/OUTCOME.MD',...paths,...paths.map(basename),
  ...[...fuzzy.values()].map(pair=>pair[0])]);
const ranks=queries.map(query=>[query,labels.map(label=>rankLabel(query,label))]);
const completions=[];
let searches=0, steps=0;
async function compare(files,terms) {
  assert.ok(files.length<=64 && files.every(valid) && unique(files).length===files.length);
  const cases=[];
  for (const query of unique(terms)) {
    const ordered=await suggestions(query,files);
    const picks=ordered.map(path=>files.indexOf(path));
    assert.ok(picks.length<=20 && unique(picks).length===picks.length && picks.every(n=>n>=0));
    cases.push([query,picks]);
    if (query.includes('/')) steps++; else searches++;
  }
  completions.push({paths:files,cases});
}

const prefixes=path=>Array.from({length:path.length},(_,i)=>path.slice(0,i+1));
const trail=Object.entries(catalog).flatMap(([stage,names])=>[
  ...prefixes(stage+'/'+names[0]),...prefixes(names[0]),stage.toUpperCase()+'/'+names[0].toUpperCase(),
  stage+'/',stage+'/m',stage+'/r',stage+'/zzzz',
]);
await compare(paths,[...terms,...trail,...paths,...paths.map(basename)]);
await compare([],['','review','plan/','DESIGN/a']);
await compare(['plan/outcome.md'],['','ou','outcome.md','plan/','PLAN/OUT','build/outcome.md','z']);
// Ties across the 20-result cut, a highest-scoring late item and numeric
// names whose lexical order differs from their numeric order.
const dense=Array.from({length:64},(_,i)=>'verify/check-'+(64-i)+'.json');
const boundary=['','ver','check','ck','2','check-2','verify/','VERIFY/CHECK','verify/check-1',
  'verify/check-2.json','verify/check-64.json','verify/ck','verify/1','verify/64','retire/'];
for (const n of [19,20,21,64]) await compare(dense.slice(-n),boundary);
await compare(dense.toReversed(),boundary);

const rows=items=>items.map(item=>'    '+JSON.stringify(item)).join(',\n');
const fixture='{"revision":'+JSON.stringify(revision)+',\n  "labels":'+JSON.stringify(labels)+',\n'+
  '  "ranks":[\n'+rows(ranks)+'\n  ],\n  "completions":[\n'+
  completions.map(({paths,cases})=>'  {"paths":'+JSON.stringify(paths)+',\n  "cases":[\n'+rows(cases)+'\n  ]}').join(',\n')+'\n  ]\n}\n';
const target=new URL('../hashish/internal/roomfs/testdata/pi-mentions.json',import.meta.url);
if (mode==='--write') writeFileSync(target,fixture);
else assert.equal(readFileSync(target,'utf8'),fixture,'Roam mention scores or file suggestions changed');
console.log('Roam file mentions',labels.length*ranks.length,'rank scores,',searches,'searches,',steps,'completions',mode);

await checkLookup({git,source,roam,fold,context,must,dotted});
await checkMentionWorker({git,roam,context});
