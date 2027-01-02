// Extract the assertions without bundling Pi's server or sign-in fixtures.
// Both functions run against the compiled V app in the signed-in browser suite.
import assert from 'node:assert/strict';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';
import {source,revision} from './lib-pinned-roam.mjs';

function between(text,first,last){
  const start=text.indexOf(first),end=text.indexOf(last,start+first.length);
  assert.ok(start>=0 && end>start);
  return text.slice(start,end);
}
const path='plugins/translations/test/';
const desktop=source(path+'web.stand-ins.test.tsx');
const mobile=source(path+'web.test.ts');
const output=stripTypeScriptTypes(`// Generated from Pi ${revision} by vroom-translation-pages-conformance.mjs.
// Original German page assertions, MIT, Copyright (c) 2026 Earendil Inc.
// See ../../docs/vroom/PI-LICENSE. Test only. The host supplies a signed-in page.
export async function desktop(errors) {
  const check=(ok,label)=>{if (!ok) throw Error(label || 'Unexpected German label');};
  const assert={equal:(a,b,label)=>check(a===b,label),ok:check,
    deepEqual:(a,b)=>check(JSON.stringify(a)===JSON.stringify(b),'Page errors')};
  const page={errors,user:{click:el=>el.click()}};
  const waitFor=async read=>read();
  ${between(desktop,'function textOf','describe(').trim()}
${between(desktop,'\t\tconst language =','\n\t});')}
}

export async function phone({assert,openPage,owner,PHONE,context,meOver}) {
  ${between(mobile,'function present','describe(').trim()}
${between(mobile,'\t\tconst page =','\n\t});')}
}
`).replace(/[ \t]+\n/g,'\n');
assert.match(output,/SpracheBrowsersprache/);
assert.match(output,/Programmieren/);
assert.doesNotMatch(output,/sessionStorage|s1.secret|import\(/);
const dest=new URL('../test/integration/pi-translation-pages.mjs',import.meta.url);
if(process.argv[3]==='--write')writeFileSync(dest,output);
else assert.equal(readFileSync(dest,'utf8'),output);
console.log('German preferences, browser sign-in and persisted phone choice, two pinned test bodies');
