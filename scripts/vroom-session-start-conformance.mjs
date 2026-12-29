// Exercise the pinned session decision and its real machine rule. Only the
// Things registry, connector and context transport use synthetic answers.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo,mode]=process.argv.slice(2);
assert.ok(repo && process.argv.length===4 && ['--write','--check'].includes(mode));
const {revision}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.equal(revision,'24110871cb139a4a4cfb77fcec32cc6ceb147708');
const source=name=>execFileSync('git',['--no-replace-objects','-C',repo,'cat-file','blob',
  revision+':apps/roam/plugins/'+name],{encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}});
function part(s,a,b){
  const i=s.indexOf(a),j=b?s.indexOf(b,i+1):s.length;
  assert.ok(i>=0 && j>i,a);
  return s.slice(i,j);
}
const env=source('environments/contract.server.ts');
const code=[
  part(env,'export async function machineAnswer','/**\n * What `caller` may do'),
  part(env,'export function machineDenial','/**\n * A machine\'s host'),
  part(env,'export async function machineScratch','/**\n * What every machine kind'),
  part(source('sessions/start-location.ts'),'const NOWHERE:'),
].join('\n');
const js=stripTypeScriptTypes(code.replace(/^export /gm,''));
assert.doesNotMatch(js,/\bimport\s*[('"]|^\s*import\s/m);
const deny=()=>new Error('denied'),invalid=()=>new Error('missing');
const api={Things:{},OneThing:{},MachineKeeper:{},Machine:{name:'machine'},ThisDevice:{name:'device'},
  callerOf:x=>x,callerKeyOf:x=>x.kind,forbidden:deny,invalid,messages:{message:x=>x}};
const start=Function(...Object.keys(api),'"use strict";\n'+js+'\nreturn startLocation;')(...Object.values(api));

const choice=(kind,preset=false)=>({
  inherit:undefined,device:null,folder:{kind:'folder',location:{machine:'box',folder:preset?'/preset':'/work/./'}},
  scratch:{kind:'scratch',machine:'box'}
})[kind];
const all='use work',cases=[];
for(const caller of ['person','agent','server']){
  async function probe(asked,preset='device',box=all,device=all,port='ready',local='ready'){
    const calls=[],by={kind:caller},parent='team',session='session';
    const things={async answerOf({workspace,thing,callerKey}){
      assert.equal(workspace,parent);
      assert.equal(callerKey,caller);
      const ticks=thing==='box'?box:device;
      if(ticks==='gone')return null;
      return {implements:ticks==='other'?'other':'machine',ticks:ticks.split(' ')};
    }};
    function connector({workspace,machine,name,path}){
      assert.equal(workspace,parent);
      const state=machine==='box'?port:local;
      calls.push(machine+':'+(name?'scratch':'place'));
      if(state==='fail')throw new Error('failed');
      if(state==='missing'){
        if(name)return null;
        throw invalid();
      }
      if(name){
        assert.equal(name,session);
        return '/scratch/'+session;
      }
      assert.equal(path,'/work/./');
      return '/work';
    }
    const ctx={async get(kind){
      if(kind===api.Things)return things;
      if(kind===api.OneThing)return {thing:{value:device==='none'?'':'desk'}};
      assert.equal(kind,api.MachineKeeper);
      return {place:connector,scratch:connector};
    }};
    const entry={caller,asked,preset,box,device,port,local,calls,result:'',machine:'',folder:'',tick:''};
    try{
      const {location,requires}=await start({parent,session,by,asked:choice(asked),preset:choice(preset,true)},ctx);
      entry.result=location.kind;
      if(location.kind!=='nowhere'){
        entry.machine=location.location.machine;
        entry.folder=location.location.folder;
      }
      if(requires.length){
        entry.tick=requires[0].tick;
        assert.deepEqual(requires,[{kind:'answer',workspace:parent,thing:entry.machine,caller:by,tick:entry.tick}]);
      }
    }catch(e){
      if(!['denied','missing','failed'].includes(e.message))throw e;
      entry.result=e.message;
    }
    cases.push(entry);
  }
  for(const kind of ['folder','scratch']){
    for(const ticks of [all,'use','work','read','gone','other']){
      await probe(kind,'device',ticks);
      await probe('inherit',kind,ticks);
    }
    for(const state of ['missing','fail']){
      await probe(kind,'folder',all,all,state);
      await probe('inherit',kind,all,all,state);
    }
  }
  for(const ticks of [all,'use','work','read','gone','other','none'])await probe('device','folder',all,ticks);
  await probe('inherit');
  await probe('inherit','scratch',all,all,'missing','missing');
  await probe('inherit','scratch',all,all,'missing','fail');
  await probe('device','scratch',all,all,'ready','fail');
}
assert.equal(cases.length,129);
const file=new URL('../hashish/testing/testdata/pi-session-start.json',import.meta.url);
const expected=JSON.stringify({revision,cases})+'\n';
if(mode==='--write')writeFileSync(file,expected);
else assert.equal(readFileSync(file,'utf8'),expected);
console.log('Pi session starts',Object.fromEntries([...new Set(cases.map(c=>c.result))].map(k=>[k,cases.filter(c=>c.result===k).length])));
