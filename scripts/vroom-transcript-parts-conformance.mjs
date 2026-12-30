// Record ordered registrations, survivors, diagnostics and routed pieces
// from the pinned implementations. No plugin code crosses into V.
import assert from 'node:assert/strict';
import {evaluate,source,save} from './lib-pinned-roam.mjs';
import {integration} from './lib-pinned-react.mjs';

const React = integration('react');
const {createElement} = React;
const {renderToStaticMarkup} = integration('react-dom/server');
const hosted = evaluate(source('src/things/hosted-route.ts'),{...React,createElement},
  '({useHostedRoute,parsePiece,sameSegments})');
const contract = source('plugins/transcript/contract.web.ts').split('\n').slice(881,931).join('\n');
assert.ok(contract.startsWith('export function sidePart<V>'));
const sidePart = evaluate(contract,{createElement,useHostedRoute:hosted.useHostedRoute},'sidePart');
const session = evaluate(source('plugins/transcript/session-parts.ts'),{},'composedSessionParts');
const collectedByKey = evaluate(source('src/things/collect.ts'),{},'collectedByKey');
const composer = evaluate(source('plugins/transcript/composer-parts.ts'),{collectedByKey},'composerParts');
const frame = evaluate(source('plugins/coding/session-parts.ts'),{},'frameParts');
const tests = [], cases = [], routes = [], segments = [];
const names = parts => parts.map(item => item.part);
function record(kind,table,report) {
  const conflicts = [];
  const submit = issue => { conflicts.push(issue); report(issue) };
  const composed = (kind === 'session_parts' ? session : composer)(table,submit);
  const kept = Array.isArray(composed) ? composed : [...composed.values()].map(item => item.value);
  const rows = table.flatMap(({plugin,value}) => value.map(entry => {
    const {slot,part,placement,opens,tabs,keepMounted,trigger} = entry;
    const {character,position,spaces} = trigger ?? {};
    return {plugin,key:part,control:{slot,placement,opens,tabs,keep_mounted:keepMounted,
      character,position,spaces:spaces === true ? -1 : Number(spaces ?? 0)}};
  }));
  const {header,side,menu} = frame(kept);
  cases.push({kind,rows,kept:names(kept),header:names(header),side:names(side),menu:names(menu),conflicts});
  return composed;
}

const id = value => value;
const scope = {assert,createElement,renderToStaticMarkup,sidePart,
  plugin:plugin => ({sidePart:name => ({part:plugin+'.'+name})}),
  messages:{message:id},DescriptionIcon:() => null,ids:{conversation:id,session:id},
  describe:(_,run) => run(),it:(name,run) => tests.push({name,run}),
  composedSessionParts:(...args) => record('session_parts',...args),
  composerParts:(...args) => record('composer_parts',...args),
  frameParts:entries => {
    record('session_parts',entries.map(entry => ({plugin:entry.part.split('.')[0],value:[entry]})),assert.fail);
    return frame(entries);
  },
  parsePiece:(shape,piece) => {
    const result = hosted.parsePiece(shape,piece);
    routes.push({shaped:!!shape,piece,value:result.value ?? '',inner:result.inner,
      replace:result.malformed !== undefined,replacement:result.malformed ?? []});
    return result;
  },
  sameSegments:(a,b) => {
    const equal = hosted.sameSegments(a,b);
    segments.push({a,b,equal});
    return equal;
  },
};

for (const [path,count] of [['plugins/transcript/test/session-parts',4],
  ['plugins/transcript/test/composer-parts',2],['plugins/coding/test/session-parts',3],
  ['test/things/hosted-route',4]]) {
  const start = tests.length;
  evaluate(source(path+'.test.ts'),scope);
  assert.equal(tests.length-start,count);
  for (const {run} of tests.slice(start)) await run();
}

// An incompatible trigger still owns its name in the first pass. A
// subsequent compatible declaration of that same name cannot restore it.
const hint = (part,spaces) => ({slot:'suggestions',part,trigger:{character:'#',spaces}});
record('composer_parts',[
  {plugin:'a',value:[hint('a.tag',true)]},
  {plugin:'b',value:[hint('b.tag',1),hint('c.tag',true)]},
  {plugin:'c',value:[hint('b.tag',true)]},
],() => {});
assert.equal(cases.at(-1).conflicts.length,2);
save('internal/roomregistry/testdata/pi-parts.json',{checks:tests.map(t => t.name),cases,routes,segments});
console.log('PASS',tests.length,'pinned callbacks (one type-only body, no TS type checking),',
  cases.length,'composition cases,',routes.length,'routes,',segments.length,'segment comparisons');
