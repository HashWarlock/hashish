// The original Pi callbacks exercise the real watcher and server from
// the pinned Git tree. The registry, clock and OS are stand-ins.
// No native watch, shell, profile, account, network or credential access.
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {posix} from 'node:path';
import {source,evaluate,save} from './lib-pinned-roam.mjs';

const pi=name=>source('plugins/shell-env/'+name+'.ts');
function before(text,marker){
  const at=text.indexOf(marker);
  assert.ok(at>0,marker);
  return text.slice(0,at);
}
const watch=evaluate(before(pi('env-watch'),'export function systemWatchDeps'),
  {...posix},'{EnvWatch,NO_STAMP,sameStamp,SETTLE_MS}');
const context={},ShellEnv={},ShellVariableFollowers={};
const defineFacet=fn=>fn;
const {serveShellEnv}=evaluate(pi('server'),{
  ...watch,ShellEnv,ShellVariableFollowers,defineFacet,
  reportError:()=>assert.fail('unexpected follower failure'),
  untilAborted:ctx=>ctx.end.promise
},'{serveShellEnv}');
const drain=async()=>{for(let i=0;i<4;i++)await new Promise(resolve=>setImmediate(resolve))};
const eventually=async(probe,ready)=>{
  for(let i=0;i<50;i++){const now=await probe();if(ready(now))return now;await drain()}
  assert.fail('unsettled stand-in');
};
function suite(){
  const cases=[],before=[],after=[];
  const hooks={
    assert,describe:(_,body)=>body(),it:(name,body)=>cases.push({name,body}),
    beforeEach:fn=>before.push(fn),afterEach:fn=>after.push(fn)
  };
  return {hooks,async run(collect){
    for(const [index,{name,body}] of cases.entries()){
      for(const start of before)await start();
      let deadline;
      try{
        await Promise.race([Promise.resolve().then(body),new Promise((_,reject)=>{
          deadline=setTimeout(()=>reject(Error('timeout '+name)),2500);
        })]);
        await drain();
        await collect(index);
      }finally{
        clearTimeout(deadline);
        for(const end of after)await end();
      }
    }
    return cases.length;
  }};
}

// Test-world adapter. The plugin's own serveShellEnv creates and retires
// subscriptions. The only read provider is Pi's standInDeps in the test.
const server=suite(),followers=[];
let record,actions;
const value=v=>({present:v!==undefined,text:v??''});
function writable(initial){
  const watchers=new Set();
  return {
    value:initial,
    set(value){this.value=value;for(const fn of watchers)void fn({kind:'value',value})},
    watch:async function(){
      let fn;
      return {value:this.value,start:cb=>{fn=cb;watchers.add(cb)},stop:()=>watchers.delete(fn)};
    }
  };
}
async function world(_,plugins){
  const [owner,group]=plugins;
  let make,live,sync,table;
  const host={
    serve(key,fn,options){
      if(key!==ShellEnv)return;
      assert.equal(options.untraced,true);
      make=fn;
    },
    contribute(key,entries){
      assert.equal(key,ShellVariableFollowers);
      table=new Map(entries.map(entry=>[entry.follower,{value:entry}]));
    },
    writable,
    async get(key){
      assert.equal(key,ShellEnv);
      make({},{
        registry:key=>key,onLive:fn=>{live={end:Promise.withResolvers()};live.done=fn(live)},
        on:(key,fn)=>{assert.equal(key,ShellVariableFollowers);sync=fn}
      });
      await sync({value:table});
      await drain();
    }
  };
  owner.facet(host);
  group.facet(host);
  const close=async()=>{if(live){live.end.resolve();await live.done;live=undefined}};
  return {
    host,close,
    async reload(name,_,replacement){
      if(name===owner.name){
        record('reload');
        await close();
        await host.get(ShellEnv);
      }else{
        assert.equal(name,group.name);
        record(replacement?'clear':'replace');
        table=new Map();
        (replacement??group.facet)(host);
        await sync({value:table});
        await drain();
      }
    }
  };
}
const serverCases=before(pi('test/server.test'),'describe("on this machine"');
const state=evaluate(serverCases.replace('helpers.push(handlers);','helpers.push(observe(handlers));')
  .replace('=> follow.get(follower)?.(names);',"=> {change('follow',follower,names);follow.get(follower)?.(names);};"),{
  ...server.hooks,context,ShellEnv,ShellVariableFollowers,defineFacet,world,serveShellEnv,
  NO_STAMP:watch.NO_STAMP,contribute:(host,_,body)=>body(host),eventually,
  change:(...args)=>record(...args),
  observe:handlers=>({
    line:()=>{record('line');handlers.line()},
    end:code=>{record('end');handlers.end(code)}
  })
},'{state:()=>({held,failing,made,closed,helpers:helpers.length,told,notFollowed})}');
// Register wrappers at the stand-in boundary only. The assertions and
// the plugin code above are unchanged.

record=(op,id='',names=[])=>{
  const {held,failing}=state.state();
  actions.push({op,id,names,held,failing});
};
actions=[];
const followerCount=await server.run(index=>{
  const {made,closed,helpers,told,notFollowed}=state.state();
  assert.ok(actions.length>0);
  followers.push({index,actions,made,closed,helpers,
    changes:told.map(([id,name,v])=>({id,name,...value(v)})),
    status:notFollowed.map(([id,names])=>({id,names}))});
  actions=[];
});
assert.equal(followerCount,9);
console.log('Server',followerCount,'callbacks',followers.reduce((n,r)=>n+r.actions.length,0),'actions');

// Capture the stimuli supplied by Pi's machine, including reads suspended
// across changes and late completions. The expected events come from
// EnvWatch itself. Never inspect the developer's filesystem or environment.
const machine=suite(),watches=[],stamps=[];
let tape;
const reset=()=>{tape={steps:[],events:[],reads:0,timers:0,stopped:[],helpers:0}};
reset();
const envCases=pi('test/env-watch.test');
const envTests=before(envCases,'describe("a folder\'s watch on this machine"')
 .replace('import.meta.dirname','"/fixture/test"')
 +envCases.slice(envCases.indexOf('it("compares stamps field'),envCases.indexOf('/** Stands in for `fs.watch`'));
function snapshot(m){
  return {stamps:Object.fromEntries(m.stamps),links:Object.fromEntries(m.links),
    missing:[...m.missing],failing:[...m.failing.keys()],individual:m.fileWatches};
}
function mark(op,fields={}){
  tape.steps.push({op,...fields});
}
function observeMachine(m,deps){
  return {
    ...deps,
    async read(names){
      mark('start',{names:[...names],stamps:Object.fromEntries(m.stamps)});
      try{
        const answer=await deps.read(names);
        mark('result',{...snapshot(m),kind:answer.kind,files:answer.files??[],folders:answer.folders??[],
          values:Object.fromEntries(answer.values??[])});
        return answer;
      }catch(e){mark('result',{kind:'unread'});throw e}
    },
    watchFolder(folder,onEvent){
      return deps.watchFolder(folder,evt=>{
        mark('folder',{path:folder,kind:evt.kind,name:evt.name??''});
        onEvent(evt);
      });
    },
    watchFile(file,change){
      return deps.watchFile(file,()=>{mark('file',{path:file});change()});
    },
    watchRegistry(handlers){
      const index=m.helpers.length;
      return deps.watchRegistry({
        line(){mark('line',{index});handlers.line()},
        end(code){mark('end',{index});handlers.end(code)}
      });
    },
    timers:{
      ...deps.timers,
      setTimeout(fn,ms){
        assert.equal(ms,500);
        return deps.timers.setTimeout(()=>{mark('settle',snapshot(m));fn()},ms);
      }
    }
  };
}
class Observed extends watch.EnvWatch{
  constructor(deps,handlers){
    const m=getMachine();
    super(observeMachine(m,deps),{
      changed(name,v){tape.events.push({kind:'value',name,...value(v)});handlers.changed(name,v)},
      unread(){tape.events.push({kind:'unread'});handlers.unread()},
      resumed(){tape.events.push({kind:'resumed'});handlers.resumed()},
      stopped(reason){tape.events.push({kind:'stopped'});handlers.stopped(reason)}
    });
  }
  follow(names){mark('follow',{names:[...names]});super.follow(names)}
  close(){mark('close');super.close()}
}
const getMachine=evaluate(envTests,{
  ...machine.hooks,...watch,EnvWatch:Observed,...posix,
  sameStamp:(a,b)=>{
    const same=watch.sameStamp(a,b);
    stamps.push({a:a??{},b:b??{},same});
    return same;
  },
  readdir:()=>['env-watch','server','registry-watch','login-shell-env','run-program','plugin','contract.server'].map(n=>n+'.ts'),
  readFile:path=>pi(posix.basename(path,'.ts'))
},'()=>m');
const envCount=await machine.run(index=>{
  const m=getMachine();
  assert.ok(!m.log.join('').includes('sk-'));
  if(tape.steps.length){
    const seen=tape.steps.filter(s=>s.op==='start').length;
    assert.equal(seen,m.reads);
    Object.assign(tape,{index,reads:m.reads,timers:m.timers.length,helpers:m.helpers.length,
      stopped:m.stopped.map(r=>r.kind)});
    watches.push(tape);
  }
  reset();
});
assert.equal(envCount,26);
assert.equal(watches.length,24);
assert.equal(stamps.length,5);
console.log('EnvWatch',envCount,'callbacks',watches.length,'traces',watches.reduce((n,r)=>n+r.steps.length,0),'actions');

// Observe the exact handler invocations in Pi's registry watch tests.
// The injected runner never spawns a helper or executes the script.
const registry=suite(),signals=[];
const api=evaluate(before(pi('registry-watch'),'export const runHelper:'),{},
  '{startRegistryWatch,READY_TIMEOUT_MS,REGISTRY_WATCH_SCRIPT,REGISTRY_WATCH_COMMAND}');
let chunks=[];
function start(run,env,parent,handlers,timers){
  const log={steps:[],lines:0,ends:[]};
  chunks.push(log);
  const handle=api.startRegistryWatch((file,args,environment,receive)=>run(file,args,environment,{
    output(chunk){
      receive.output(chunk);
      log.steps.push({kind:'output',chunk:chunk.toString(),lines:log.lines,ends:log.ends.length});
    },
    end(code){receive.end(code);log.steps.push({kind:'end',lines:log.lines,ends:log.ends.length})}
  }),env,parent,{
    line(){log.lines++;handlers.line()},
    end(code){log.ends.push(code);handlers.end(code)}
  },{
    ...timers,
    setTimeout(fn,ms){
      assert.equal(ms,60000);
      return timers.setTimeout(()=>{fn();log.steps.push({kind:'timeout',lines:log.lines,ends:log.ends.length})},ms);
    }
  });
  return {stop(){handle.stop();log.steps.push({kind:'stop',lines:log.lines,ends:log.ends.length})}};
}
evaluate(before(pi('test/registry-watch.test'),'describe("on this machine"'),{
  ...registry.hooks,...api,startRegistryWatch:start
});
const registryCount=await registry.run(()=>{
  for(const log of chunks)if(log.steps.length)signals.push(log);
  chunks=[];
});
assert.equal(registryCount,7);
assert.equal(signals.length,6);
console.log('Registry',registryCount,'callbacks',signals.length,'helper histories');
// Keep the fixtures nonsecret. Preserve name equality, case, presence
// and ordering while swapping Pi's examples for display preferences.
const clean=data=>JSON.parse(JSON.stringify(data)
  .replaceAll('OPENAI_API_KEY','ROOM_THEME').replaceAll('ANTHROPIC_API_KEY','ROOM_LAYOUT')
  .replaceAll('GEMINI_API_KEY','ROOM_FONT').replaceAll('XAI_API_KEY','ROOM_SIZE')
  .replaceAll('sk-','example-').replaceAll('g-1','font-a').replaceAll('g-2','font-b'));
save('internal/roomenv/testdata/pi-settings-watch.json',clean({followers}));
save('internal/roomenv/testdata/pi-settings-events.json',clean({watches,stamps,signals}));

// Compare the original stamp reader itself with a closed, in-memory OS.
// A replacement test reports a regular path but opens a simulated FIFO.
const files=new Map(),root='/fixture',directories=new Set(),measurements=[];
const command=(name,[path])=>{assert.equal(name,'mkfifo');files.set(path,null)};
const writeFile=async(path,data)=>files.set(path,Buffer.from(data));
const mkdir=async path=>{directories.add(path);directories.add(posix.dirname(path))};
function facts(path){
  const folder=directories.has(path),file=Buffer.isBuffer(files.get(path));
  return {isDirectory:()=>folder,isFile:()=>file,size:files.get(path)?.length??0,mtimeMs:1};
}
const fs={stat:async path=>facts(path)},crypto={createHash};
const stampCode=envCases.slice(envCases.indexOf('it(\n\t\t"stamps a pipe'),envCases.indexOf('it("tells its folder made again'))
 +envCases.slice(envCases.indexOf('it("hashes a file'),envCases.indexOf('it("compares stamps field'));
const system=evaluate(pi('env-watch').slice(pi('env-watch').indexOf('const STAMP_CHUNK_BYTES')),{
  constants:{O_RDONLY:0,O_NONBLOCK:4},NO_STAMP:watch.NO_STAMP,
  stat:path=>fs.stat(path),createHash:name=>crypto.createHash(name),
  readdir:async path=>[...files.keys(),...directories].filter(p=>posix.dirname(p)===path).map(p=>posix.basename(p)),
  open:async(path,flags)=>{
    assert.equal(flags,4);
    let offset=0;
    return {stat:async()=>facts(path),close:async()=>{},
      async read(chunk,start,len){
        const data=files.get(path);
        assert.ok(Buffer.isBuffer(data));
        assert.ok(len<=65536);
        const bytesRead=data.copy(chunk,start,offset,offset+len);
        offset+=bytesRead;
        return {bytesRead};
      }
    };
  }
},'stampOf');
let sample=0;
const systemWatchDeps=()=>({stamp:async path=>{
  const result=await system(path);
  const {mtimeMs,...row}=result;
  measurements.push({sample,...row});
  return result;
}});
const probes=[];
evaluate(stampCode,{
  root,assert,crypto,fs,join:posix.join,execFileSync:command,writeFile,mkdir,
  systemWatchDeps,NO_STAMP:watch.NO_STAMP,sameStamp:watch.sameStamp,syncBuiltinESMExports:()=>{},
  process:{platform:'linux'},it:(_,opt,fn)=>probes.push(fn??opt)
});
for(const probe of probes){
  const restore=[];
  const mock={method(object,key,fn){
    const old=object[key];restore.push(()=>object[key]=old);object[key]=fn;
  },restoreAll(){while(restore.length)restore.pop()()}};
  files.clear();directories.clear();
  try{await probe({mock})}finally{mock.restoreAll()}
  sample++;
}
assert.equal(probes.length,4);
assert.equal(measurements.length,6);
save('internal/roomenv/testdata/pi-settings-stamps.json',{measurements});
console.log('4 stamp callbacks, 6 snapshots');
