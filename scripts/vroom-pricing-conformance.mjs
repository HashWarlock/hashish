// Node 24. Evaluate the pinned Pi pricing function on local token counts.
// No model request, provider credentials or network access.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';

const [repo,mode] = process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length !== 4)
  throw Error('Usage: node scripts/vroom-pricing-conformance.mjs <pi-repository> --check|--write');
const {revision} = JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json', import.meta.url)));
assert.match(revision,/^[0-9a-f]{40}$/);
const git = (...args) => execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'},
});
assert.equal(git('cat-file','-t',revision).trim(),'commit');
const blob = path => git('cat-file','blob',revision+':packages/ai/'+path);
const src = blob('src/models.ts');
const start = src.indexOf('export function calculateCost(');
const end = src.indexOf('const EXTENDED_THINKING_LEVELS',start);
assert.ok(start > 0 && end > start);
const js = stripTypeScriptTypes(src.slice(start,end),{mode:'strip'});
assert.doesNotMatch(js,/\bimport\s*[(.'"]|^\s*import\s/m);
const {calculateCost} = await import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));

// Read the published expected rates directly from Pi's catalog tests.
const fixtures = blob('test/model-cost-tiers.test.ts');
function rates(name) {
  const offset = fixtures.indexOf('describe("'+name+'"');
  assert.ok(offset >= 0);
  const literal = fixtures.slice(offset).match(/\.toEqual\((\{[^()]*?\})\);/)[1];
  return JSON.parse(literal.replace(/(\w+):/g,'"$1":').replace(/,(\s*[}\]])/g,'$1'));
}
const router = rates('OpenRouter pricing overrides');
const gateway = rates('Vercel AI Gateway pricing tiers');
assert.deepEqual(gateway.tiers.map(t=>t.inputTokensAbove),[32000,128000]);
assert.equal(router.tiers[0].inputTokensAbove,100000);
const tables = [
  router, gateway, {...gateway,tiers:[...gateway.tiers].reverse()},
  {...router,imageOutput:7.5}, {...router,imageOutput:0},
  {...gateway,tiers:[...gateway.tiers,{...router.tiers[0],inputTokensAbove:32000}]},
];
const components = c => ({input:c.input,output:c.output,cache_read:c.cacheRead,cache_write:c.cacheWrite});
const prices = tables.map(cost => ({
  base:components(cost),image_output:cost.imageOutput,
  tiers:cost.tiers.map(t=>({input_tokens_above:t.inputTokensAbove,rates:components(t)})),
}));
const cases = [];
function add(table,input,output,cacheRead,cacheWrite,cacheWrite1h,imageOutput) {
  const usage = {input,output,cacheRead,cacheWrite,cacheWrite1h,imageOutput,cost:{totalFromProvider:true}};
  const cost = calculateCost({cost:tables[table]},usage);
  assert.equal(cost.totalFromProvider,false);
  assert.ok(Number.isFinite(cost.total));
  cases.push({table,usage:{...components(usage),cache_write_1h:cacheWrite1h,image_output:imageOutput},
    expected:{...components(cost),total:cost.total,total_from_provider:cost.totalFromProvider}});
}
for (let t=0;t<tables.length;t++) {
  add(t,0,0,0,0);
  add(t,1,1000000,0,0);
  add(t,0,0,0,128001,128001);
  add(t,0,0,128001,0);
  for (const limit of new Set(tables[t].tiers.map(tier=>tier.inputTokensAbove))) {
    for (const count of [limit-1,limit,limit+1]) {
      add(t,count,107,0,0);
      add(t,count-200,107,89,111,0,0);
      add(t,count-200,107,89,111,17,42);
      add(t,count-200,107,89,111,111,205);
    }
  }
}
const path = new URL('../hashish/internal/durable/testdata/pi-pricing.json',import.meta.url);
const lines = list => list.map(x=>JSON.stringify(x)).join(',\n    ');
const content = '{\n  "revision":"'+revision+'",\n  "prices":[\n    '+lines(prices)+
  '\n  ],\n  "cases":[\n    '+lines(cases)+'\n  ]\n}\n';
if (mode==='--write') writeFileSync(path,content);
else assert.equal(readFileSync(path,'utf8'),content,'Durable pricing differs from pinned Pi');
console.log('Durable pricing:',prices.length,'rate tables,',cases.length,'estimates',mode);
