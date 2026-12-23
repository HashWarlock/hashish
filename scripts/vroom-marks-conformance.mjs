// Node 24. Compare Roam's session-list status and final-answer detection
// for committed user and assistant text. No app, provider or npm packages.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';

const [repo, mode] = process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length !== 4)
  throw Error('Usage: node scripts/vroom-marks-conformance.mjs <pi-repository> --check|--write');
const { revision } = JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[0-9a-f]{40}$/);
function blob(path) {
  return execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',
    revision+':apps/roam/plugins/sessions/'+path+'.ts'],{encoding:'utf8'});
}
function excerpt(source, marker) {
  const start=source.indexOf(marker);
  const last=source.indexOf('\n}',start);
  assert.ok(start>=0 && last>start,'Missing pinned source for '+marker);
  return source.slice(start,last+2);
}

// Only the mark name is needed from the host registry. Check both parts
// against the pinned declarations and keep the actual status rules intact.
const namespace=blob('plugin').match(/export const sessionsPlugin = plugin\("([^"]+)"\);/);
const mark=blob('contract').match(/export const ReadAt = sessionsPlugin\.mark\("([^"]+)", .* NO_TIME, \{ rises: true \}\);/);
assert.ok(namespace && mark,'Missing rising ReadAt declaration');
const name=namespace[1]+'.'+mark[1];
assert.equal(name,'pi.sessions.read-at');
const status=blob('status');
const source=[
  'const ReadAt={name:'+JSON.stringify(name)+'};',
  excerpt(blob('facts'),'export function factsOf('),
  excerpt(status,'export function markOf('),
  excerpt(status,'export function reasonOf('),
  excerpt(blob('reporter'),'function finalAnswer('),
  'export { finalAnswer };',
].join('\n');
const js=stripTypeScriptTypes(source,{mode:'strip'});
const pi=await import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));

// The main conversation can be idle or failed while a child is busy.
// An absent mark must stay absent. ReadAt's fallback is never stored.
const cases=[];
for (const run of ['idle','failed']) {
  for (const busy of [0,1]) {
    for (const answeredAt of [undefined,1200]) {
      for (const readAt of [undefined,900,1200,1500]) {
        const facts=pi.factsOf({
          run:run==='failed' ? {kind:run,reason:'model_error',detail:'private'} : {kind:run},
          busy,answeredAt,main:1,createdAt:1,lastMessageAt:answeredAt,
        });
        const marks=readAt===undefined ? {} : {[name]:readAt};
        const row={...facts,marks};
        if (answeredAt===undefined) delete row.summary.answeredAt;
        assert.ok(!('detail' in row.summary));
        const reason=pi.reasonOf(row);
        assert.equal(reason,run==='failed' ? 'model_error' : undefined);
        cases.push({run,busy,attention:row.attention,readAt,answeredAt,reason,status:pi.markOf(row)});
      }
    }
  }
}
assert.deepEqual(new Set(cases.map(row=>row.status)),new Set(['idle','unread','working','failed']));
assert.equal(pi.markOf({attention:'none',summary:null,marks:{[name]:900}}),'idle');
assert.equal(pi.markOf({attention:'none',summary:{answeredAt:1200},marks:{'other.read-at':900}}),'idle');
for (const summary of [null,{}, {reason:3},{reason:{detail:'private'}}])
  assert.equal(pi.reasonOf({attention:'failed',summary,marks:{}}),undefined);

// One text block per message. Tool calls, thinking and multipart responses
// are outside the Vroom text model. Exercise both ASCII and Unicode trim.
const answers=[];
for (const role of ['user','assistant']) {
  for (const text of ['',' \t\r\n','Ready','  進行 🚦  ','\u00a0\u2003\ufeff']) {
    const content=[{type:'text',text}];
    answers.push({role,text,final:pi.finalAnswer([{role,content}])});
  }
}
const path=new URL('../hashish/internal/durable/testdata/pi-marks.json',import.meta.url);
const content=JSON.stringify({revision,cases,answers},null,2)+'\n';
if (mode==='--write') writeFileSync(path,content);
else assert.equal(readFileSync(path,'utf8'),content,'Roam session marks changed');
console.log('Roam session marks:',cases.length,'status cases and',answers.length,'text answers',mode);
