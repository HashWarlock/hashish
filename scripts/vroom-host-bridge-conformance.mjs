// Compare every published host, page and window case, including the
// platform-specific recovery paths. MIT, docs/vroom/PI-LICENSE.
import assert from 'node:assert/strict';
import {source,load,fixture} from './vroom-bridge-reference.mjs';
const file=name=>source('host-bridge/spec/'+name);
const input=JSON.parse(file('fixture/conformance.json'));
assert.equal(input.version,1);
const tests=await load(file('conformance.ts').replace(/^import type .*;$/gm,''));
const {ReferenceWindow}=await load(file('reference-window.ts'));
const schema=file('schemas.ts');
const {isRouteKey}=await load(file('wire.ts')+'\nconst KEY_MAX=2048;\n'+
  schema.slice(schema.indexOf('export function isRouteKey'),schema.indexOf('export const Appearance')));
for(const [field,key] of Object.entries({hostMessages:'HOST_MESSAGES',pageMessages:'PAGE_MESSAGES',
  traces:'TRACES',routeKeys:'ROUTE_KEYS',windowTraces:'WINDOW_TRACES'}))assert.deepEqual(input[field],tests[key]);
for(const {key,own} of input.routeKeys)assert.equal(isRouteKey(key),own);
for(const trace of input.windowTraces){
  const window=new ReferenceWindow(trace.route);
  for(const {event,effects,view} of trace.steps){
    assert.deepEqual(window.take(event),effects,trace.name);
    assert.deepEqual(window.view(),view,trace.name);
  }
}
const cases=page=>input[page?'pageMessages':'hostMessages'].map(({message,name,expect})=>({
  name,page,wire:JSON.stringify(message),expect
}));
const traces=input.traces.map(({name,steps})=>({name,steps:steps.map(({event,covered,signedOut,sends})=>
  ({event:event.kind,wire:JSON.stringify(event.message??null),covered,signed_out:signedOut,sends}))}));
const windows=input.windowTraces.map(({name,route,steps})=>({name,route:route??'',steps}));
fixture('roombridge/testdata/bridge.json',{messages:[...cases(false),...cases(true)],routes:input.routeKeys,traces,windows});
console.log('Pi host bridge',input.hostMessages.length,'host messages,',input.pageMessages.length,'page messages,',
  input.routeKeys.length,'route keys,',traces.length,'handshakes,',windows.length,'window traces');
