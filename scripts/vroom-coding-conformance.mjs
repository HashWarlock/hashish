// Execute the pinned project maker, workspace readiness and first-send
// closure. Supply local workspace, model and navigation dependencies only.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';
import {posix} from 'node:path';

const [repo,mode]=process.argv.slice(2);
assert.ok(repo && process.argv.length===4 && ['--write','--check'].includes(mode));
const {revision}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.equal(revision,'24110871cb139a4a4cfb77fcec32cc6ceb147708');
const source=name=>execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',
  revision+':apps/roam/plugins/coding/'+name],{encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}});
function block(text,from,to) {
  const first=text.indexOf(from),last=to ? text.indexOf(to,first+1) : text.length;
  assert.ok(first>=0 && last>first,from);
  return text.slice(first,last);
}
function load(text,entry,bindings) {
  const code=stripTypeScriptTypes(text.replace(/^export /gm,''));
  assert.doesNotMatch(code,/\bimport\s*[('"]|^\s*import\s/m);
  return Function(...Object.keys(bindings),'"use strict";\n'+code+'\nreturn '+entry+';')(...Object.values(bindings));
}
const composer=source('start-composer.tsx');
const state=load(block(composer,'const WAITING:','/** The start composer')+
  block(composer,'function startState(','/** A start refused')+block(composer,'function refusedBy(','/**'),'startState',{
    mayMake:makes=>makes,SessionWorkspace:'session',
  });
const statuses=[];
for(const workspace of ['ready','loading','unavailable','failed'])
for(const defaults of ['ready','loading','failed'])
for(const models of ['ready','loading','failed','unavailable'])
for(const make of [false,true])for(const present of [false,true])for(const makes of [undefined,false,true]){
  const held={kind:workspace,held:{can:{make:make?{}:undefined,present:present?{}:undefined}}};
  const result=state(held,makes,{kind:defaults},{kind:models},'no', {where:'ledger',model:'review'});
  statuses.push(result.kind==='refused'?result.why:result.kind);
}
const projects=[];
const serve=load(block(source('project.ts'),'export function serveProject('),'serveProject',{
  workspaceServer:(host,kind,spec)=>{host.make=spec.making;},Project:'project',
  nearestDefaults:async(_,ctx)=>ctx.nearest,callerOf:by=>by,
  checkMachine:(_,__,allowed)=>assert.ok(allowed),machineAnswer:async()=>true,
  machineTick:()=>'work',Things:'things',OneThing:'one',ThisDevice:{name:'device'},
  placedLocation:async(_,loc)=>({...loc,folder:posix.normalize(loc.folder)}),
  SessionDefaultsKind:'defaults',modelOfferedCheck:(_,model)=>({kind:'model',model}),
});
const host={};
serve(host);
for(const custom of [false,true])for(const shared of [false,true])
for(const hidden of [false,true])for(const picked of [false,true]){
  const nearest={model:'review',shared,opensWith:'pi.transcript.session'};
  const input={folder:'p3/.',...(custom?{machine:'builder'}:{}),...(hidden?{private:true}:{}),
    ...(picked?{model:'local'}:{})};
  const made=await host.make({parent:'ledger',input,by:{kind:'person'}},
    {nearest,get:async()=>({thing:{value:'this-device'}})});
  assert.deepEqual(made.requires.map(r=>r.kind),['answer','model']);
  const [thing]=made.things;
  assert.equal(made.things.length,1);
  assert.ok(thing.fixed && thing.name==='Session defaults' && thing.kind==='defaults');
  const d=thing.input.defaults;
  projects.push({custom,shared,hidden,picked,machine:d.location.location.machine,
    folder:d.location.location.folder,model:d.model,private_project:made.private,opens_with:d.opensWith});
}
const sends=[];
const code=block(composer,'const send = async','// The location shown:');
for(const closed of [false,true])for(const restricted of [false,true])
for(const moved of [false,true])for(const selected of [false,true]){
  const order=[];
  const signal={aborted:false};
  const make={makeWorkspace:async({input})=>{
    assert.ok(input.nameFromFirstMessage);
    assert.equal(input.shared,restricted?false:undefined);
    assert.equal(input.model,'review');
    order.push('made');
    signal.aborted=closed;
    return {workspace:'session'};
  }};
  const known={kind:'ready',where:moved?'other':'ledger',model:selected?'review':null,private:restricted,make};
  const send=load(code,'send',{where:'ledger',screen:{current:{signal}},whenKnown:async()=>known,
    withAbortSignal:()=>({}),t:id=>id,setAskedModel:()=>order.push('login'),sessionOf:id=>id,
    SessionWorkspace:{name:'session'},onStarted:()=>order.push('opened')});
  try {
    await send([],null,{},id=>{assert.equal(id,'session');order.push('handed');});
  } catch(error) {
    assert.ok(['cantStartHere','chooseModelFirst'].includes(error.message),error.message);
    order.push('kept');
  }
  sends.push({closed,restricted,moved,selected,order});
}
const output=new URL('../hashish/internal/roomcoding/testdata/pi-coding.json',import.meta.url);
const table=rows=>'[\n'+rows.map(row=>'    '+JSON.stringify(row)).join(',\n')+'\n  ]';
const body='{\n  "revision": "'+revision+'",\n  "statuses": '+JSON.stringify(statuses)+
  ',\n  "projects": '+table(projects)+',\n  "sends": '+table(sends)+'\n}\n';
if(mode==='--write')writeFileSync(output,body);
else assert.equal(readFileSync(output,'utf8'),body);
console.log(statuses.length,'workspace states,',projects.length,'project defaults and',sends.length,'first sends');
