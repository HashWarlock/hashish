// Exercise the pinned Roam CLI on an in-memory data directory and clock.
// Only the named functions are loaded. No real spawn, kill, timer, console,
// credentials, sockets or absolute paths are available to the fixture.
// MIT, docs/vroom/PI-LICENSE.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';

const [repo,mode]=process.argv.slice(2);
assert.ok(repo && ['--write','--check'].includes(mode) && process.argv.length===4);
const {revision,projects}=JSON.parse(readFileSync(new URL('../docs/vroom/upstream.json',import.meta.url)));
assert.match(revision,/^[0-9a-f]{40}$/);
const git=(...args)=>execFileSync('git',['--no-replace-objects','-C',repo,...args],{
  encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'},
});
const tree=revision+':apps/roam';
assert.equal(git('rev-parse','--verify',tree).trim(),projects['apps/roam'].tree);
const bin=git('cat-file','blob',tree+'/src/bin.ts');
function extract(pattern) {
  const match=bin.match(pattern);
  assert.ok(match,pattern.source);
  return match[0];
}
const names=['start','startedOn','listenDiffers','untilRunning','stop','askStop','kill','gone','untilDeadline',
  'status','stateOf','serverOn','supervisorOn'];
const restart=extract(/await startable\(dirs\);\s+await stop\(dirs\.data, waitMs\);\s+await start\(dirs, listen, flags\);/);
const code=[
  extract(/^const STATE_LABELS = \{[^]*?^} as const satisfies .*;$/m),
  ...names.map(n=>extract(new RegExp('^(?:async )?function '+n+'\\([^]*?^}$','m'))),
  'async function restart(dirs,listen,flags,waitMs){'+restart+'}',
  'export {start,restart,status,stateOf,stop};',
].join('\n');
const source=stripTypeScriptTypes(code,{mode:'strip'});
assert.doesNotMatch(source,/\bimport\s*[(.'"]|^\s*import\s/m);
const adapters=`
  const START_MS=30000,STOP_MS=10000,ASK_MS=1000,COMMAND=[],SUPERVISOR=[],PINNED_DIRS='test';
  const process={env:{},stdout:{},exitCode:0};
  const NONE={kind:'none'};
  const existingDataDir=x=>x, openPiDirs=x=>x, serverSocket=x=>x;
  const lastStartFailure=()=>undefined, serverLog=()=>'', opening=()=>'', everyInterface=()=>'';
  const startable=()=>{}, failingLine=()=>{}, unprovenHolder=()=>'unproven';
  const askSupervisor=()=>NONE;
  let current,drain,time;
  const Date=class extends globalThis.Date {static now(){return time}};
  const sleep=ms=>{time+=ms};
  const running=pid=>({kind:'running',pid,startedAt:1700000000000+pid,port:12000+pid,
    host:'127.0.0.1',workers:[],version:'fixture',publicHosts:[],failedStarts:[],failing:[]});
  export const events=[], lines=[];
  const console={log:s=>lines.push(s)};
  export function reset(kind) {
    current=kind==='running'?running(120):{kind};
    drain=time=process.exitCode=events.length=lines.length=0;
  }
  export const view=()=>({current,exit:process.exitCode});
  function spawn(_,args,options) {
    if (!options.detached || options.stdio!=='ignore' || current.kind!=='none') throw Error('invalid spawn');
    events.push('spawn');
    current=running(210);
    return {unref(){},once(){}};
  }
  function askServer(data,request) {
    if (request.kind==='command' && request.name==='stop') {
      if(current.kind!=='running') return current;
      events.push('stop');
      drain=2;
      return {kind:'answered',answer:{kind:'answer'}};
    }
    if (request.kind!=='status') throw Error('unexpected command');
    if (drain && --drain===0) {events.push('released');current=NONE}
    if (current.kind==='running') return {kind:'answered',answer:current};
    return current;
  }
  function signal(){throw Error('unexpected process signal')}
`;
const ref=await import('data:text/javascript;base64,'+Buffer.from(adapters+'\n'+source).toString('base64'));
const dirs={data:'test-data',state:'test-state'},cases=[];
for(const initial of ['none','running','silent','unproven']){
  for(const action of ['status','start','stop','restart']){
    ref.reset(initial);
    const state=await ref.stateOf(dirs.data,ref.view().current);
    let refused=false;
    try {
      if(action==='stop')await ref.stop(dirs.data,1000);
      else if(action==='status')await ref.status(dirs);
      else await ref[action](dirs,{}, {},1000);
    } catch(e) {
      assert.ok(e.message==='unproven'||e.message.includes('does not answer'),e.message);
      refused=true;
    }
    const {exit,current}=ref.view();
    const row={initial,action,state,refused,events:[...ref.events],exit,after:current.kind};
    if(action==='status' && initial==='running'){
      const text=ref.lines[0];
      const field=name=>text.split('\n').find(line=>line.startsWith('  '+name+' ')).trim().slice(name.length).trim();
      row.port=Number(field('port'));
      row.pid=Number(field('pid'));
      row.host=field('listens on');
      row.started=Date.parse(field('started'));
      assert.equal(row.pid,120);
      assert.equal(row.port,12120);
      assert.equal(row.started,1700000000120);
    }
    cases.push(row);
  }
}
assert.equal(cases.filter(x=>x.refused).length,6);
assert.deepEqual(cases.find(x=>x.action==='restart'&&x.initial==='running').events,['stop','released','spawn']);
const target=new URL('../hashish/internal/roomservice/testdata/service.json',import.meta.url);
const json=JSON.stringify({revision,cases},null,2)+'\n';
if(mode==='--write')writeFileSync(target,json);
else assert.equal(readFileSync(target,'utf8'),json,'Stale service reference');
console.log('Pi service lifecycle',cases.length,'cases,',cases.filter(x=>x.refused).length,'refusals');
