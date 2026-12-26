// Pi 1.11.0 splits provider retry headers and Durable agent backoff.
// Evaluate both pinned functions. The final max is Vroom's local policy.
// Never sleep or contact a provider to generate this fixture.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo,mode] = process.argv.slice(2);
if (process.argv.length!==4 || !['--write','--check'].includes(mode))
  throw Error('Usage: node scripts/vroom-provider-delay-conformance.mjs <pi-repository> --write|--check');
const {revision} = JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[0-9a-f]{40}$/);
const read=name=>execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',
  revision+':packages/ai/src/utils/'+name+'.ts'],{encoding:'utf8'});
const source=read('provider-retry');
const start=source.indexOf('const DEFAULT_MAX_RETRY_DELAY_MS');
const end=source.indexOf('function createAbortError(');
assert.ok(start>=0 && end>start);
const now=Date.parse('Mon, 02 Mar 2026 10:00:00 GMT');
const clock='class Date extends globalThis.Date { static now(){ return '+now+'; } }';
const js=stripTypeScriptTypes([clock,source.slice(start,end),'export {getRetryDelayMs};',read('retry')].join('\n'));
const pi=await import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));
const future=ms=>new Date(now+ms).toUTCString();
const fields=[
  ['',''],['0','30'],['100','8'],['2000',''],['2750','1'],['3000',''],['60000','9'],
  ['60001','1'],['900000000000000000000',''],['bad','3'],['bad','bad'],
  ['','0'],['','2'],['','2.501'],['','4.875'],['','60.0'],['','60.001'],['','610'],
  ['',future(-1000)],['',future(0)],['',future(5000)],['',future(60000)],['',future(61000)],
  ['12000',future(61000)],['2500.25',''],['','.125'],['','2.00001'],['','59.9999'],
];
function provider(ms,after) {
  const headers=new Headers();
  if (ms) headers.set('retry-after-ms',ms);
  if (after) headers.set('retry-after',after);
  try {
    // Pi's randomized fallback has no server hint. Detect that branch
    // without treating its internal transport jitter as an agent delay.
    let fallback=false;
    const random=Math.random;
    try {
      Math.random=()=>{fallback=true;return 0.5};
      const value=pi.getRetryDelayMs({headers,message:'fixture'},0,undefined);
      return fallback?0:Math.max(0,Math.ceil(value));
    } finally { Math.random=random }
  } catch (err) {
    assert.match(err.message,/^Server requested .* retry delay /);
    return 60001;
  }
}
const cases=fields.map(([ms,after])=>({ms,after,hint:provider(ms,after)}));
const schedule=[];
for (const [base,cap,attempt] of [[2000,60000,1],[2000,3000,2],[125,3000,1],[50000,120000,3]]) {
  const local=pi.retryDelayMs({baseDelayMs:base,maxAgentDelayMs:cap},attempt);
  const waits=cases.map(({hint})=>hint>60000 || hint>cap ? 0 : Math.max(local,hint));
  schedule.push({base,cap,attempt,local,waits});
}
const fixture=JSON.stringify({revision,now,cases,schedule},null,2)+'\n';
const target=new URL('../sdk/extension/testdata/pi-provider-delay.json',import.meta.url);
if (mode==='--write') writeFileSync(target,fixture);
else assert.equal(readFileSync(target,'utf8'),fixture,'Provider delay inputs or decisions changed');
console.log('Provider delay',cases.length,'inputs,',schedule.length*cases.length,'wait decisions',mode);
