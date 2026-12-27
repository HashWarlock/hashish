// Run only the pinned Roam applied-state and delivery logic and Chord's
// script comparison. All hosts and artifacts here are inert test records.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo,mode]=process.argv.slice(2);
if(!repo||process.argv.length!==4||!['--write','--check'].includes(mode))
  throw Error('Usage: node scripts/vroom-rollout-conformance.mjs <pi-repository> --check|--write');
const revision='24110871cb139a4a4cfb77fcec32cc6ceb147708';
const git=(...args)=>execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'},
});
const roam=revision+':apps/roam',chord=revision+':packages/chord';
assert.equal(git('rev-parse','--verify',roam).trim(),'09930b9dc08cb858b6890b412fc852a84f9ed35b');
assert.equal(git('rev-parse','--verify',chord).trim(),'e43602b22e70d243ff5880b5433169ff46f03e60');
const read=(tree,path)=>git('cat-file','blob',tree+'/'+path+'.ts');
const source=path=>read(roam,'src/'+path);
const tests=read(roam,'test/applied-plugins.test');
const helpers=tests.slice(tests.indexOf('function plugin('),tests.indexOf('describe("baselines"'));
assert.ok(helpers.includes('function deliveryIn('));
const ts=[
  // No observers attach, so the ambient context is never consulted.
  source('followed-value').replace(/^import \{[\s\S]*?\} from "@earendil-works\/pi-roam\/v1";/m,'const BACKGROUND_CONTEXT = null;'),
  source('delivery'),
  source('applied-plugins').replace('import { FollowedValue } from "./followed-value.ts";',''),
  read(chord,'src/node/workers/runs'),
  helpers,
  'export {plugin, script, nameOf, reloaded, FAILED_HOST, applied, built, facet, deliveryIn};',
].join('\n');
const js=stripTypeScriptTypes(ts,{mode:'strip'});
assert.doesNotMatch(js,/^\s*import\b/m);
const pi=await import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));
const kind='worker',name='release';
const of=version=>({...pi.plugin(name,kind),dir:'/build/'+version});
const built=(tag,good)=>pi.built([of(tag)],[pi.facet(name,kind,good?'script':'failed')]);
const host=(code,id)=>[
  pi.reloaded(id),{kind:'stopped',host:id},pi.reloaded(id,name),
  {...pi.FAILED_HOST,host:id},pi.reloaded(id,'other'),
][code];
const outcomes=[[],...[0,1,2,3,4].flatMap(a=>[0,1,2,3,4].map(b=>[a,b]))];
const projections=[];
for(const shipped of [false,true])for(const good of [false,true])for(const hosts of outcomes){
  const outcome=pi.applied(shipped?{workers:hosts.map((code,i)=>host(code,'h'+i))}:{});
  const result=pi.deliveryIn(outcome,built('v2',good));
  projections.push([+shipped,+good,hosts[0]??-1,hosts[1]??-1,+result.delivered(name,kind)]);
}
// Begin with empty baselines, observe delivery to the worker kind, keep
// the last applied directory on failure, retry and skip an unchanged build.
const record=new pi.AppliedPlugins();
for(const k of ['server',kind,'web'])record.baseline(k,[],pi.nameOf);
const timeline=[];
for(const [version,status] of [['v1','ok'],['v2','build'],['v2','plugin'],['v2','host'],
    ['v2','ok'],['v2','ok'],['v1','ok'],['v2','ok']]){
  const previous=record.value.kinds.worker[0]?.dir;
  const same=pi.runsAll(new Map(previous?[[name,{digest:previous,dir:previous}]]:[]),
    [{plugin:of(version),built:{kind:'script',digest:of(version).dir}}]);
  const reports=[host(0,'billing'),host(status==='host'?3:status==='plugin'?2:0,'security')];
  const out=pi.applied(same?{}:{workers:reports});
  const delivery=pi.deliveryIn(out,built(version,status!=='build'));
  record.delivered(delivery,['server',kind,'web'],pi.nameOf);
  assert.deepEqual(record.value.kinds.server,[]);
  assert.deepEqual(record.value.kinds.web,[]);
  const active=record.value.kinds.worker;
  assert.equal(active.length,1);
  const decision=same?'same':delivery.delivered(name,kind)?'applied':'failed';
  timeline.push({version,status,decision,active:active[0].dir.split('/').at(-1)});
}
assert.deepEqual(timeline.map(t=>t.decision),['applied','failed','failed','failed','applied','same','applied','applied']);
const dest=new URL('../hashish/internal/pluginworker/testdata/rollout.json',import.meta.url);
const data=JSON.stringify({revision,projections,timeline})+'\n';
if(mode==='--check')assert.equal(readFileSync(dest,'utf8'),data);
else writeFileSync(dest,data);
console.log('Roam plugin delivery',projections.length,'decisions,',timeline.length,'steps across three host kinds');
