// Compare the real Pi host, route hooks and probe codecs against the V
// page renderer. The separate upstream test runner uses the full shell.
import assert from 'node:assert/strict';
import {renderCases,source} from './lib-pinned-react.mjs';
import {routeSource} from './lib-pinned-page.mjs';
import {save,source as readSource} from './lib-pinned-roam.mjs';

// Register the test names separately from the component comparison. Pi's
// own runner supplies the browser results for these three suites.
function manifest(name,expected){
  const path='plugins/things/test/'+name;
  const text=readSource(path);
  const cases=[];
  let group='';
  for(const [i,line] of text.split('\n').entries()){
    const suite=line.match(/^describe\("([^"]+)"/);
    if(suite)group=suite[1];
    const match=line.match(/^\s*it\((["`])(.+?)\1,/);
    if(!match)continue;
    const title=match[2];
    const variants=title.includes('${look}')?
      ['phone, light','phone, dark','desktop, light','desktop, dark']:[''];
    if(variants.length>1){
      assert.ok(text.includes('["phone", PHONE]')&&text.includes('["desktop", DESKTOP]'));
      assert.ok(text.includes('for (const colorScheme of ["light", "dark"]'));
    }
    for(const look of variants)cases.push({group,line:i+1,title:title.replace('${look}',look)});
  }
  assert.equal(cases.length,expected,path);
  return {path,cases};
}
const suites=[
  manifest('page-view.stand-ins.test.tsx',9),
  manifest('page-hosting.test.ts',12),
  manifest('page-view.test.ts',29),
];

const fragment=[
  'const {homePath,targetPath}=(()=>{', routeSource, 'return {homePath,targetPath}})();',
  source('src/things/hosted-route.ts','const CurrentContext ='),
  source('src/things/page-view.ts','export function usePageStep(', 'export function useDrawnPage('),
  source('plugins/things/page-view.tsx','export function PageViewPart('),
  source('plugins/things/test/page-view.stand-ins.test.tsx','const probe = plugin(', 'function Bumping()'),
].join('\n');

const traces=await renderCases('pi-page-paint.tsx',fragment);
assert.equal(traces.length,8);
assert.ok(traces.every(t=>t.frames.length>0));
const frames=traces.flatMap(t=>t.frames);
assert.equal(frames.filter(f=>f.replacement).length,6);
save('internal/roomregistry/testdata/pi-page-paint.json',{traces,suites});
console.log('PASS',traces.length,'Pi PageView traces,',frames.length,'renders,',
  frames.filter(x=>x.redraw).length,'component renders and',frames.filter(x=>x.replacement).length,'corrections');
