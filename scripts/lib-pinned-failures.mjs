// Trusted Git blobs only. Share the same pinned Chord errors, observer,
// formatter and web reports between the native and browser comparisons.
import {execFileSync} from 'node:child_process';
import assert from 'node:assert/strict';
import {source,evaluate,revision} from './lib-pinned-roam.mjs';

export function chord(path) {
  assert.ok(['src/data/errors.ts','src/node/workers/runs.ts'].includes(path));
  return execFileSync('git',['--no-replace-objects','-C',process.argv[2],'cat-file','blob',
    revision+':packages/chord/'+path],{encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}});
}
export const {ChordError,isChordError}=evaluate(chord('src/data/errors.ts'),{},'{ChordError,isChordError}');
export const context={},ids={pluginPath:x=>x,session:x=>x,person:x=>x,epochMs:x=>x};
export const recording=evaluate(source('test/observer.ts'),{},'recording');
export const {failureLines,failedPlugins}=evaluate(source('src/failure-lines.ts'),{isChordError},'{failureLines,failedPlugins}');
const FollowedValue=evaluate(source('src/followed-value.ts'),{BACKGROUND_CONTEXT:context},'FollowedValue');
export const PluginFailures=evaluate(source('src/plugin-failures.ts'),{FollowedValue,failedPlugins},'PluginFailures');
export const PagePlugins={name:'pi.page-plugins'};
export const pagePluginsFacet=evaluate(source('src/page-plugins-server.ts'),{
  defineFacet:f=>f,PagePlugins,admitOwner:actor=>actor.owner===true
},'pagePluginsFacet');
export function suite(){
  const tests=[];
  let group,setup,cleanup;
  const scope={assert,context,ids,recording,ChordError,isChordError,
    beforeEach:fn=>{setup=fn},afterEach:fn=>{cleanup=fn},
    describe:(name,fn,run)=>{group=name;if(run){assert.equal(fn.skip,false);run()}else fn()},
    it:(title,run)=>tests.push({group,title,run})};
  return {scope,async execute(start=()=>{},end=()=>{}){
    const cases=[];
    for(const {run,...test} of tests){
      start(test);
      try{await setup?.();await run();cases.push(test)}
      finally{await cleanup?.();end(test)}
    }
    return cases;
  }};
}
