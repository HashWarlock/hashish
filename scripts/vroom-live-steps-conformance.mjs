// Run Pi's transcript selection on the exact assistant snapshots from
// the pinned provider-block comparison. No provider or React runtime.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';
const [repo,mode]=process.argv.slice(2);
assert.ok(repo && process.argv.length===4 && ['--write','--check'].includes(mode));
const {revision}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.equal(revision,'24110871cb139a4a4cfb77fcec32cc6ceb147708');
const source=file=>execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',revision+':'+file+'.ts'],{encoding:'utf8'});
const plugin=name=>source('apps/roam/plugins/'+name);
function declaration(text,name) {
  const start=text.search(new RegExp('^(?:export )?(?:async )?function '+name+'\\(','m'));
  const end=text.indexOf('\n}',start);
  assert.ok(start>=0 && end>start,name);
  return text.slice(start,end+2);
}

const rows=plugin('transcript/rows'),steps=plugin('transcript/streaming-steps');
const code=stripTypeScriptTypes([
  'const NO_STREAMING=[];',
  ...['streamingParts','thoughtId'].map(n=>declaration(rows,n)),
  ...['streamingStepsOf','streamingCallPart','streamingId','sameStep'].map(n=>declaration(steps,n))
].join('\n').replace(/^export /gm,''));
const pi=Function('"use strict";\n'+code+'\nreturn {streamingStepsOf,streamingCallPart,streamingId,sameStep};')();
const root=new URL('../hashish/internal/durable/testdata/',import.meta.url);
const sourceCases=JSON.parse(readFileSync(new URL('pi-provider-blocks.json',root)));
assert.equal(sourceCases.revision,revision);
function sample(content,at,committed=false) {
  const answer=content && {timestamp:at,content};
  const committedAt=new Set([committed?at:at-1]);
  const side=after=>pi.streamingStepsOf(answer,after,committedAt).map(step=>({...step,id:pi.streamingId(step)}));
  const text=answer&&!committed ? content.filter(p=>p.type==='text').map(p=>p.text).join('') : '';
  const view={before:side(false),text,after:side(true)};
  const calls=[];
  for(const step of [...view.before,...view.after]) {
    if(step.kind!=='call') continue;
    assert.equal(pi.streamingCallPart(answer,at-1,step.toolCall),undefined);
    calls.push(pi.streamingCallPart(answer,at,step.toolCall));
  }
  return {view,calls};
}
let total=0,selected=0,kept=0;
const traces=sourceCases.cases.map(({label,steps},i)=>{
  const at=1700000000000+i;
  let prior;
  const frames=steps.map(({frame,content})=>{
    const answer=frame.type==='error'?undefined:content;
    const value=sample(answer,at);
    const steps=[...value.view.before,...value.view.after];
    const stable=!!prior && prior.length===steps.length && steps.every((s,k)=>pi.sameStep(prior[k],s));
    if(stable)kept++;
    prior=steps;
    total++;
    selected+=value.calls.length;
    return {...value,stable};
  });
  return {label,at,frames,committed:sample(steps.at(-1).content,at,true).view};
});
const output='[\n'+traces.map(row=>'  '+JSON.stringify(row)).join(',\n')+'\n]\n';
const target=new URL('pi-live-steps.json',root);
if(mode==='--write')writeFileSync(target,output);
else assert.equal(readFileSync(target,'utf8'),output);
console.log('Pinned transcript',traces.length,'traces',total,'frames',selected,'selected calls',kept,'unchanged step lists');
