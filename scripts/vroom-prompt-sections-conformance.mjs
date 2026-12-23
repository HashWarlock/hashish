// Node 24. Execute the pinned Durable prompt module and Pi AI transcript helpers.
// Synthetic sections never call a provider or execute declared tools.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';

const [repo,mode] = process.argv.slice(2);
if (!repo || !['--check','--write'].includes(mode) || process.argv.length !== 4)
  throw Error('Usage: node scripts/vroom-prompt-sections-conformance.mjs <pi-repository> --check|--write');
const {revision,projects}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[0-9a-f]{40}$/);
const git=(...args)=>execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'},
});
assert.equal(git('cat-file','-t',revision).trim(),'commit');
function blob(project,file) {
  const root=revision+':'+project;
  assert.equal(git('rev-parse','--verify',root).trim(),projects[project].tree);
  return git('cat-file','blob',root+'/src/'+file);
}

const prompt = blob('packages/durable','harness/prompt.ts');
const kind = blob('packages/durable','entries.ts').match(/export const SystemEntry = defineEntry\("([^"]+)"\)/)?.[1];
assert.equal(kind,'pi.system');
const transcriptPath = 'packages/ai/src/utils/transcript.ts';
const transcript = git('cat-file','blob',revision+':'+transcriptPath);
const ai = git('rev-parse','--verify',revision+':'+transcriptPath).trim();
assert.match(ai,/^[0-9a-f]{40}$/);
const body = transcript.slice(transcript.indexOf('function isSystemMessage(')) + '\n' +
  prompt.slice(prompt.indexOf('export function replaySections('));
const js=stripTypeScriptTypes(body,{mode:'strip'}).replace(/^export /gm,'');
assert.doesNotMatch(js,/\bimport\s*[(.'"]|^\s*import\s/m);
const pi = new Function('SystemEntry', js+'\nreturn {replaySections,renderSections,planSystemEntry,getCurrentTools};')({is:e=>e.kind===kind});
const tool = (name,version=1) => ({
  name,description:'Read '+name,parameters:{type:'object',properties:{id:{type:'integer',minimum:version}}},
  privateSession:'never-declare', ...(version===2 ? {constrainedSampling:false} : {})
});
const sys = (sections,toolsAdded=[],toolsRemoved=[]) => ({role:'system',content:'',sections,toolsAdded,
  toolsRemoved:toolsRemoved.map(name=>({name})),timestamp:0});
const views = [
  [],
  [sys({first:'A',second:'B'},[tool('lookup'),tool('case')])],
  [sys({first:'A',second:'old'},[tool('lookup'),tool('case')]),
    sys({first:null,second:'B'},[tool('case',2)],['lookup','case']),
    {role:'user',content:'never promote',sections:{injected:'ignored'},toolsAdded:[tool('hidden')]},
    sys({first:'A'},[tool('lookup')])],
  [sys({'FAQ.md':'plain',empty:'',first:'first',second:'B'}),
    sys({'FAQ.md':null,first:'A',second:null}),sys({second:'B'})],
  [sys({z:'<z>\ninitial\n</z>'},[tool('case',2)])],
  [sys({emoji:'夜🌙',second:'',first:'A'},[{...tool('lookup'),parameters:{properties:{id:{type:'integer',minimum:1}},type:'object'}}])],
];
const targets = [
  [],[{key:'second',value:'B',tag:false},{key:'first',value:'A',tag:false}],
  [{key:'first',value:'A',tag:false},{key:'second',value:'B',tag:false}],
  [{key:'first',fail:true},{key:'second',value:'replacement'},{key:'new',fail:true},{key:'missing',omit:true}],
  [{key:'first',value:'x<> &\n雪'},{key:'FAQ.md',value:'',tag:false},{key:'with_2-dash',value:''}],
  [{key:'z',fail:true},{key:'first',omit:true},{key:'emoji',value:'夜🌙',tag:false}],
];
const toolSets=[[],[tool('lookup'),tool('case')],[tool('case'),tool('lookup')],[tool('lookup',2),tool('search')],[tool('case',2)]];
const cases=[];
let changes=0,baselines=0;
for(const [i,messages] of views.entries()) for(const [j,sections] of targets.entries()) {
  const shown=pi.replaySections(messages);
  const rendered=sections.map(s=>({...s,render:async()=>{if(s.fail)throw Error('synthetic');return s.omit?undefined:s.value;}}));
  const reports=[];
  const desired=await pi.renderSections(rendered,{},shown,(_,s)=>reports.push(s.key),{});
  const plans=[];
  for(const [k,tools] of toolSets.entries()) for(const variant of [0,1,2]) {
    const timestamp=1000+i*100+j*10+k;
    const entries=messages.map((m,index)=>({id:(index+1)*2,kind:m.role==='system'?kind:'user'}));
    const head = variant===0?undefined:{id:variant===1?2*messages.length+1:3,kind:'summary',head:1};
    if(head)entries.unshift(head);
    const view={messages,entries,head};
    const draft=pi.planSystemEntry(view,desired,tools,timestamp)??null;
    if(draft)changes++;
    const baseline=!!head&&!entries.some(e=>e.kind===kind && e.id>head.id);
    if(baseline)baselines++;
    const finalMessages=[...(baseline?[]:messages),...(draft?.model??[])];
    const finalSections=[...pi.replaySections(finalMessages)];
    const finalTools=pi.getCurrentTools(finalMessages).map(t=>t.name);
    assert.deepEqual(Object.fromEntries(finalSections),Object.fromEntries(desired));
    assert.deepEqual([...finalTools].sort(),tools.map(t=>t.name).sort());
    assert.ok(!JSON.stringify(draft).includes('privateSession'));
    plans.push({k,head:head?.id??0,entries,timestamp,draft,finalSections,finalTools});
  }
  cases.push({messages,sections,shown:[...shown],desired:[...desired],reports,plans});
}
let reported=false;
await assert.rejects(pi.renderSections([{key:'x',render(){throw Error('stop');}}],{},new Map(),
  ()=>{reported=true;},{abortSignal:{aborted:true}}),/stop/);
assert.equal(reported,false);
const result = {revision,ai,toolSets,cases};
const file = new URL('../hashish/internal/durable/testdata/pi-prompt-sections.json',import.meta.url);
const bytes=JSON.stringify(result)+'\n';
if (mode==='--write') writeFileSync(file,bytes);
else assert.ok(readFileSync(file,'utf8')===bytes,'Pinned section plans differ');
console.log('Durable prompt sections:',cases.length,'replays,',cases.flatMap(t=>t.plans).length,
  'plans,',changes,'drafts,',baselines,'baselines, 1 abort',mode);
