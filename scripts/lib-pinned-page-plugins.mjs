// Evaluate the pinned page scripts in an isolated Chromium document.
// The original Chord host loads and reloads the reference facets. No
// package installer, arbitrary file contents or network access.
import {posix} from 'node:path';
import assert from 'node:assert/strict';
import {integration} from './lib-pinned-react.mjs';
import {kindSource} from './lib-pinned-kind.mjs';
const {build}=integration('esbuild');

const src=`
import {createHost} from 'chord/host/host.ts';
import {defineFacet} from 'chord/host/facet.ts';
import {LoadedFacets} from 'chord/surfaces/loaded.ts';
import {BACKGROUND_CONTEXT as context} from 'chord/context/index.ts';
import {pagePluginReports} from 'roam/web/page-plugins.ts';

function evaluate(program) {
  const module={exports:{}};
  new Function('module','defineFacet','"use strict";\\n'+program)(module,defineFacet);
  const facet=module.exports.default;
  if(typeof facet?.setup!=='function')throw Error('No web facet');
  return facet;
}
const reports=[],reporter=pagePluginReports();
let host,loaded;
const ready={root:async run=>run({get:async()=>({failed:async input=>{reports.push(input.failed)}})})};
function problem(failed){
  if(!failed.length)return;
  const error={kind:'plugins',failed};
  console.error('chord page:',error);
  reporter.failed(error.failed);
}
window.piApply=async rows=>{
  const attempts=[];
  const entries=rows.map(({plugin:name,digest,program})=>({
    name,digest,dir:undefined,prepare:()=>{
      attempts.push(name);
      try{return {kind:'facet',facet:evaluate(program),digest}}
      catch(error){return {kind:'failed',error}}
    }
  }));
  if(!loaded){
    host=createHost({});
    const start=await LoadedFacets.load(host,[],entries,context);
    loaded=start.loaded;problem(start.report.failed);
    reporter.started(ready);
    if(start.report.failed.length)problem((await loaded.reload(host,entries,context)).failed);
  }else problem((await loaded.reload(host,entries,context)).failed);
  await new Promise(resolve=>setTimeout(resolve,0));
  const running=Array.from(loaded.scripts().keys());
  const area=document.querySelector('main');
  area.replaceChildren();
  for(const plugin of running){
    const node=document.createElement('section');
    node.dataset.plugin=plugin;node.textContent=plugin;area.append(node);
  }
  return {reports:reports.splice(0),attempts,running};
};
window.piClose=()=>host?.close(context);

// The V adapter receives a primitive or an opaque type tag. It does
// its own retry, error formatting and component lifecycle in V.
window.tryFacet=({plugin,program})=>{
  try{
    const instance=evaluate(program);
    try{instance.setup({},{})}
    catch(e){throw Error('plugin "' +plugin+'": '+String(e.message))}
    return {ok:true};
  }catch(error){
    console.error('chord page:',{kind:'plugins',failed:[{plugin,error}]});
    try{return {ok:false,message:String(error instanceof Error?error.message:error)}}
    catch{return {ok:false,unprintable:typeof error}}
  }
};
`;

export async function pageBundle() {
  const aliases={
    '@earendil-works/pi-telemetry':'packages/telemetry/src/index.ts',
    '@earendil-works/pi-schema':'packages/schema/src/index.ts',
    '@earendil-works/pi-roam/v1':'v1',
    '@earendil-works/chord':'packages/chord/src/index.ts'
  };
  const out=await build({stdin:{contents:src,loader:'ts'},write:false,bundle:true,platform:'browser',target:'esnext',
    plugins:[{name:'pinned-surface',setup(b){
      const ref=path=>({path,namespace:'pin'});
      b.onResolve({filter:/^chord\//},a=>ref('packages/chord/src/'+a.path.slice(6)));
      b.onResolve({filter:/^roam\//},a=>ref('apps/roam/src/'+a.path.slice(5)));
      b.onResolve({filter:/.*/,namespace:'pin'},a=>{
        if(aliases[a.path])return ref(aliases[a.path]);
        if(a.path==='articulated')return {path:integration.resolve(a.path)};
        assert.ok(a.path.startsWith('.'),a.path);
        const file=posix.join(posix.dirname(a.importer),a.path);
        assert.match(file,/^(?:packages\/(?:chord|schema|telemetry)|apps\/roam)\/src\/.+\.ts$/);
        return ref(file);
      });
      b.onLoad({filter:/.*/,namespace:'pin'},a=>{
        if(a.path==='v1')return {contents:`export {isChordError} from 'chord/data/errors.ts';
          export {BACKGROUND_CONTEXT} from 'chord/context/index.ts';`};
        if(a.path==='apps/roam/src/page-plugins.ts')return {contents:'export const PagePlugins={name:"pi.page-plugins"}'};
        return {loader:'ts',contents:kindSource(a.path)};
      });
    }}]});
  return out.outputFiles[0].text;
}
