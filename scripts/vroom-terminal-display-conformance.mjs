// Real Pi DOM rows, text hit testing, selection and pane subscriptions.
// Keep the pinned source and V renderer independent. The V
// transcript lets Chromium compare their actual row elements as well.
import {terminalTrace} from './lib-terminal-trace.mjs';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {renderCases,source} from './lib-pinned-react.mjs';
import {save} from './lib-pinned-roam.mjs';

const terminal=(file,start,end)=>source('plugins/terminals/'+file+'.ts',start,end);
const frames=terminalTrace('FRAMES');
const localFile=name=>readFileSync(new URL('../hashish/internal/canvas/'+name,import.meta.url),'utf8');
const policy=localFile('server.v').match(/^const content_policy = "([^"]+)"$/m)[1];
const directive=policy.split(';').map(x=>x.trim()).find(x=>x.startsWith('script-src '));
const csp=terminal('server','const WASM_CSP','/** The terminal tools');
assert.match(csp,/"script-src": \["'wasm-unsafe-eval'"\]/);
assert.equal(directive,"script-src 'self' 'wasm-unsafe-eval'");
assert.ok(policy.includes("style-src 'self';"));
const fragment=[
  localFile('terminal.js'),
  'const policy='+JSON.stringify(policy)+';',
  terminal('ghostty','export const BOLD =','export interface Cell'),
  terminal('row-drawing','export type RowClasses'),
  terminal('screen','export type CellSize'),
  terminal('selection-hold','const SELECTION_HOLD_MS'),
  terminal('unseen','export type Looked'),
  terminal('pane-screens','const NO_TERMINALS'),
  'const replies='+JSON.stringify(frames).replaceAll('<','\\u003c')+';',
].join('\n');
const {draws,visits,copies,timers}=await renderCases('pi-terminal-display.tsx',fragment);
assert.ok(draws.length>=16 && visits.length>=12 && timers.length>=6 && copies.length>=4);
assert.ok(draws.some(d=>d.expected.changes.some(c=>!c.replace)));
assert.ok(draws.some(d=>d.expected.scrolling && d.expected.scale<1));
assert.deepEqual(visits[0].expected.titles,{a:'vim',b:'node'});
assert.equal(visits[1].expected.titles_changed,false);
assert.deepEqual(visits[2].expected.titles,{a:'vim'});
assert.ok(visits.some(v=>v.expected.unseen.length===2));
if(frames)assert.equal(frames.length,draws.length);
save('internal/roomterminal/testdata/pi-terminal-display.json',{draws,visits,copies,timers});
console.log('PASS Pi Screen',draws.length,'frames,',visits.length,'pane updates,',
  copies.length,'copies,',timers.length,'selection events,',
  draws.reduce((n,d)=>n+d.expected.changes.filter(c=>c.replace).length,0),'row replacements,',
  draws.reduce((n,d)=>n+d.expected.hits.join('').length,0),'hit tests,',
  frames?'V DOM matched':'pinned reference');
