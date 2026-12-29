// Run the pinned settings follower's publication, denial and choice folding
// closures and the real test harness's concrete/interface hold selection.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo,mode]=process.argv.slice(2);
assert.ok(repo && process.argv.length===4 && ['--write','--check'].includes(mode));
const {revision}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.equal(revision,'24110871cb139a4a4cfb77fcec32cc6ceb147708');
const source=name=>execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',
  revision+':apps/roam/'+name],{encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}});
const settings=source('plugins/sessions/settings.ts'),harness=source('src/api/v1/testing/test-harness.ts');
function part(text,a,b){
  const i=text.indexOf(a),j=text.indexOf(b,i+1);
  assert.ok(i>=0 && j>i,a);return text.slice(i,j);
}
const js=stripTypeScriptTypes([
  part(settings,'let followed:', '// '+String.fromCharCode(96)+'OwnAgent'),
  part(settings,'let leave:','\n\t\t\ttry {'),
  part(settings,'function choicesOf(', '/** One conversation'),
  part(harness,'function heldOf(', '/** Chooses'),
].join('\n'));
assert.doesNotMatch(js,/\bimport\s*[('"]|^\s*import\s/m);
const bind=Function('runtime','published','LEFT','"use strict";\n'+js+'\nreturn {publishLive,changed,heldOf};');
const data={revision,cases:[]};
for(const direct of [false,true]) for(const reversed of [false,true]) for(const own of [false,true]){
  let last,ended=0;
  const pi=bind({value:{end(){ended++;}}},{set:s=>{last=s;}},Error('ended'));
  const choices=[{conversation:'branch',model:'old',location:'prior'},
    {conversation:'branch',model:'faux-1',location:'local'}];
  if(own) choices.push({conversation:'main',tools:['check']});
  const holds=[{slot:'iface',kind:'review',thing:'tools',id:'first',depth:1,workspace:'billing',granted:['read']},
    {slot:'other',kind:'review',thing:'tools',id:'second',depth:2,workspace:'billing',granted:[]}];
  if(direct) holds.push({slot:'review',kind:'review',thing:'tools',id:'direct',depth:0,workspace:'billing',granted:['read','use']});
  if(reversed) holds.reverse();
  const base={main:'main',location:'desk',model:'faux-1'},archived=['branch','empty'];
  pi.publishLive({settings:{value:base},choices:{value:{rows:choices}},archived:{value:{rows:archived}}});
  function snapshot(){
    return {...last,conversations:Object.fromEntries([...last.conversations].map(([key,v])=>[key,{conversation:key,...v}]))};
  }
  const winner=pi.heldOf({things:new Map(holds.map(h=>[h.slot,[h]]))},'tools');
  const before=snapshot();
  pi.changed({kind:'failed',cause:{kind:'denied'}});
  assert.equal(ended,1);
  data.cases.push({frame:{...base,choices,archived,holds},winner,before,after:snapshot()});
}
const file=new URL('../hashish/testing/testdata/pi-agent-follow.json',import.meta.url);
const output=JSON.stringify(data,null,2)+'\n';
if(mode==='--write') writeFileSync(file,output);
else assert.equal(readFileSync(file,'utf8'),output,'Followed settings replay differs');
console.log(data.cases.length,'held lookups and',data.cases.length*2,'settings snapshots');
