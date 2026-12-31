// Use the pinned component and routing functions directly. The layout
// receives synthetic host props and simple stand-ins for its design system.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync} from 'node:fs';
import {renderCases,source} from './lib-pinned-react.mjs';
import {save} from './lib-pinned-roam.mjs';

function signedPage() {
  if(process.argv[3]==='--write')return null;
  if(process.env.HASHISH_PANE_RESULT)
    return JSON.parse(readFileSync(process.env.HASHISH_PANE_RESULT,'utf8'));
  const compiler=process.platform==='win32'?'.tools/v/v.exe':'.tools/v/v';
  const cc=process.env.HASHISH_CC||(process.platform==='darwin'?'clang':'gcc');
  const result=execFileSync(compiler,['-cc',cc,'hashish/testing/page_panes_test.v'],{
    cwd:new URL('../',import.meta.url),encoding:'utf8',env:{...process.env,HASHISH_PANE_HOST:'1'}
  });
  const lines=result.split(/\r?\n/).filter(line=>line.startsWith('HOST '));
  assert.equal(lines.length,1);
  return JSON.parse(lines[0].slice(5));
}

const pi=(name,start,end)=>source('plugins/layout/'+name,start,end);
const signed=signedPage();
const asset=name=>readFileSync(new URL('../hashish/internal/canvas/'+name,import.meta.url),'utf8');
const fragment=[
  asset('tabs.js'), asset('plugin-panes.js'),
  'const layoutCSS='+JSON.stringify(asset('dashboard.css'))+';',
  pi('tree.ts','export const MIN_SHARE'),
  pi('pane-splits.tsx','function shownActive','/** The attribute marking'),
  pi('pane-splits.tsx','function dropEdit','/** A node of the tree'),
  pi('pane-chips.tsx','export function PaneChips'),
  pi('pane-band.tsx','export function PaneBand'),
  pi('tab-menu.tsx','export function closeItems','/** Of \x60tabs\x60')+
    pi('tab-menu.tsx','function closable','\n}').trimEnd()+'\n}',
  source('src/api/v1/web/scope-walk.ts','const byWindow'),
  'const signed='+JSON.stringify(signed).replaceAll('<','\\u003c')+';',
].join('\n');
const {plans,moves,swipes,closing,scopes,observations}=await renderCases('pi-pane-host.tsx',fragment);
assert.equal(plans.length,10);
assert.equal(scopes.length,12);
assert.ok(moves.length>=16&&swipes.length>=10&&closing.length>=12);
assert.ok(moves.some(m=>m.kind==='ignore')&&moves.some(m=>m.kind==='split'));
assert.ok(swipes.some(s=>s.destination==='')&&swipes.some(s=>s.destination==='delivery'));
assert.ok(closing.some(c=>c.disabled)&&closing.some(c=>c.closed.length>=2));
save('internal/roomplugins/testdata/pi-pane-host.json',{plans,moves,swipes,closing,scopes});
console.log('PASS Pi layout',plans.length,'layouts,',moves.length,'drops,',swipes.length,'swipes,',
  closing.length,'close actions,',scopes.length,'command walks,',observations);
