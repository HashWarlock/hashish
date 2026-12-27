// Test-only Linux harness. Exercise the pinned WorkerProcess and workerMain,
// the same Notes facet, and the actual host and route against the child.
import assert from 'node:assert/strict';
import {createHash,randomUUID} from 'node:crypto';
import {readFileSync,existsSync} from 'node:fs';
import {resolve} from 'node:path';
import {setTimeout as sleep} from 'node:timers/promises';
import {BACKGROUND_CONTEXT as ctx} from './packages/chord/src/context/index.ts';
import {remote,str} from './packages/chord/src/contracts/index.ts';
import {createHost} from './packages/chord/src/host/index.ts';
import {WorkerProcess} from './packages/chord/src/node/workers/process.ts';
import {processLockState} from './packages/chord/src/node/workers/lock.ts';
import {controlOf,envelope} from './packages/chord/src/node/workers/control.ts';
import {Session,Server,Control} from './packages/chord/test/node/fixtures/workers/control.ts';

const fixtures=resolve('packages/chord/test/node/fixtures/workers');
const file=fixtures+'/plugins/notes/worker.ts';
const label=readFileSync(fixtures+'/plugins/notes/label.ts','utf8');
assert.match(label,/export const label = "v1";/);
// Only these imports and one export are rewritten for Chord's CommonJS wrapper.
const original=readFileSync(file,'utf8');
const body=original.replace('import { constant, defineFacet, hostKind, remote, str } from "@earendil-works/chord";',
 'const { constant, defineFacet, hostKind, remote, str }=require("@earendil-works/chord");')
 .replace('import { label } from "./label.ts";',label.replace('export const','const'))
 .replace('export default defineFacet','module.exports.default=defineFacet');
assert.doesNotMatch(body,/^\s*(?:import|export)\s/m);
const Notes=remote('test.notes',{version:1,params:{id:str()},hostAddress:({id})=>Session({id}),state:{label:str()}});
function fixture(name,text){
 const root=fixtures+'/plugins',dir=root+'/'+name;
 const source='(function(require,module,exports){\n'+text+'\n})';
 const digest=createHash('sha256').update(source).digest('hex');
 return {plugin:{name,dir,root,repo:root,layout:'directory',required:true,facets:{worker:dir+'/worker.ts'}},
  built:{kind:'script',plugin:name,facet:'worker',source,digest,inputs:[],copied:[],tops:[],links:[],assets:[]}};
}
const notes=fixture('notes',body);
const broken=fixture('broken','throw new Error("evaluation failed")');
const runs=scripts=>scripts.map(s=>({name:s.plugin.name,digest:s.built.digest,dir:'plugins/'+s.plugin.name}));
async function run(name,start={},scripts=[notes]){
 const log=resolve(name+'.log'),lock='hashish-fixture:'+randomUUID();
 const events=[];
 const result={name,requested:runs(scripts),events,outcome:'stopped'};
 let ended,server;
 let diagnostics='';
 const child=new WorkerProcess({
   entry:fixtures+'/worker.ts',execArgv:['--conditions=source','--experimental-strip-types','--no-warnings'],
   onOutput(_,chunk){diagnostics+=chunk.toString('utf8')},
 },{
   control(value){
    let event=value;
    if(value.runs){
      event={...value,runs:[...value.runs].map(([key,meta])=>{
        assert.equal(meta.dir,fixtures+'/plugins/'+key);
        return {name:key,digest:meta.digest,dir:'plugins/'+key};
      })};
    }
    events.push(envelope(event));
   },
   linkLost(){},linkClosed(){},exited(v){ended=v},
 });
 function find(kind){return events.map(controlOf).find(e=>e.kind===kind)}
 async function observe(kind){
   const clock=Date.now();
   while(!find(kind)){
     if(ended||Date.now()-clock>5000)throw new Error(name+' expected '+kind+' '+JSON.stringify(events)+' '+diagnostics.slice(0,250));
     await sleep(3);
   }
   return find(kind);
 }
 const timer=setTimeout(()=>child.kill(),12000);
 try{
   assert.equal(await processLockState(lock,ctx),'free');
   child.send({kind:'start',address:Session({id:'S1'}),start:{...start,log},scripts,lock});
   if(name==='fatal'){
     assert.equal((await observe('fatal')).error.message,'no [redacted] here');
     result.outcome='failed';
   }else{
     await observe('started');
     assert.equal(await processLockState(lock,ctx),'held');
     if(!start.hang){
       const ready=await observe('ready');
       assert.equal(ready.idle,true);
       const expected=start.noLoad||scripts.length===0?[]:['notes'];
       assert.deepEqual(ready.report.plugins.added,expected);
       assert.deepEqual(ready.runs.map(r=>r.name),expected);
       assert.deepEqual(ready.report.failed.map(r=>r.plugin),start.catchLoad?['broken']:[]);
     }
     if(name==='invoke'){
       server=createHost({address:Server(),principal:{kind:'server'},onError:()=>{}});
       server.route(Session,{authorize:()=>true,resolve:async a=>{
         assert.equal(a.params.id,'S1');
         return {link:child.link,principal:{kind:'worker',id:'S1'},trusted:true};
       }},ctx);
       await server.load([],ctx);
       const read=await server.get(Notes,{id:'S1'},ctx);
       assert.equal(read.label.value,'S1 v1');
       result.label=read.label.value;
       const call=await server.get(Control,{id:'S1'},ctx);
       result.additionalMessages=await call.localCalls(1000,ctx);
       assert.equal(result.additionalMessages,0);
       result.localCalls=1000;
       call.release();
       read.release();
       await observe('idle');
       const t=Date.now();
       while(!controlOf(events.at(-1)).idle){assert.ok(Date.now()-t<5000);await sleep(5)}
     }
     if(['reload','reject'].includes(name)){
       child.send({kind:'reload',scripts:[]});
       const ack=await observe(name==='reload'?'reloaded':'reload_failed');
       assert.deepEqual(ack.runs,name==='reload'?[]:runs([notes]));
       if(name==='reject')assert.deepEqual(ack.error,{message:'reload rejected'});
       const t=Date.now();
       while(!controlOf(events.at(-1)).idle){assert.ok(Date.now()-t<5000);await sleep(5)}
     }
     if(name==='disconnect'||name==='signal'){
       result.outcome='recover';
       if(name==='signal')process.kill(child.pid,'SIGTERM');
       else child.link.close();
     }else child.send({kind:'shutdown'});
   }
   const exit=await child.exited;
   assert.equal(exit.signal,null);
   assert.equal(exit.code,name==='fatal'?1:0);
   assert.equal(await processLockState(lock,ctx),'free');
   assert.ok(!existsSync('/proc/'+child.pid));
   if(start.hang)assert.equal(find('ready'),undefined);
   result.closed=existsSync(log)?readFileSync(log,'utf8').trim().split('\n'):[];
   assert.deepEqual(result.closed,name==='fatal'?[]:['store','host']);
   result.code=exit.code;
   return result;
 }finally{
   clearTimeout(timer);
   if(!ended)child.kill();
   await child.exited;
   if(server)await server.close(ctx);
 }
}
const result=[];
for(const args of [
 ['empty',{},[]],['invoke'],['startup',{hang:true}],['signal'],['disconnect'],
 ['reload'],['reject',{rejectReload:true}],['unloaded',{noLoad:true},[broken]],
 ['partial',{catchLoad:true},[notes,broken]],['fatal',{fatal:'no secret-key-42 here'}],
])result.push(await run(...args));
console.log(JSON.stringify(result));
