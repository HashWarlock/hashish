// Replay the four deterministic suites. Pi's actual parser and test
// assertions run with in-memory files and stand-in program results only.
import assert from 'node:assert/strict';
import {posix} from 'node:path';
import {source,evaluate,save} from './lib-pinned-roam.mjs';

const files=new Map(), root='/fixture/read';
let active;
function runCommand(command,variables){
  // Interpret only the narrow record layout produced by the pinned source.
  // No command is passed to a shell. Ignore every variable outside the request.
  assert.ok(active);
  const written=command.split('; ');
  assert.equal(written.pop(),"printf '' > '"+active.dir+"/done'");
  for(const [i,line] of written.entries()){
    const path=active.dir+'/'+i;
    const name=active.names[i];
    assert.equal(line,"command printenv "+name+" > '"+path+"' || rm -f '"+path+"'");
    if(Object.hasOwn(variables,name))files.set(path,variables[name]+'\n');
  }
  files.set(active.dir+'/done','');
}
function get(path){
  assert.ok(path.startsWith(root+'/'));
  if(!files.has(path))throw Error('Absent file');
  return files.get(path);
}
const api=evaluate(source('plugins/shell-env/login-shell-env.ts'),{
  ...posix, tmpdir:()=>'/fixture', mkdtemp:()=>root, mkdir:()=>{}, readdir:()=>[],
  rm:path=>{assert.equal(path,root);files.clear()}, stat:get, readFile:get,
  runProgram:()=>assert.fail('No external programs')
},'{readLoginShell,loginShellEnv,zshSourced,parseRegistry,registryValues}');

const reads=[],windows=[],starts=[],traces=[],lookups=[],parses=[];
const blank=()=>({completed:false,marker:false,trace:'',records:{}});
const missing=()=>({completed:false,code:-1,missing:false,text:''});
async function readLoginShell(asked,setup){
  const names=[...asked], env=setup.env, win=setup.platform==='win32';
  const row=win?{names,env,user:missing(),system:missing(),values:{},failed:false}:
    {names,env,shell:setup.shell,home:setup.home,first:blank(),retry:blank(),attempt:0,
     kind:'',values:{},files:[],folders:[],failed:false};
  let calls=0;
  const run=async (file,args,opts)=>{
    ++calls;
    assert.ok(calls<=2);
    if(win){
      assert.equal(file,'reg');
      const result=args[1].startsWith('HKCU')?row.user:row.system;
      const output=await setup.run(file,args,opts);
      result.completed=true;
      result.code=output.code;
      result.text=output.stdout.toString();
      result.missing=output.code!==0&&/unable to find/i.test(output.stderr.toString());
      return output;
    }
    assert.equal(file,setup.shell);
    const interactive=args.includes('-i');
    assert.equal(interactive,calls===1);
    const dir=root+'/'+(interactive?'interactive':'login');
    const attempt=interactive?row.first:row.retry;
    active={dir,names};
    const output=await setup.run(file,args,opts);
    attempt.completed=true;
    attempt.trace=output.stderr.toString();
    attempt.marker=files.has(dir+'/done');
    for(const [i,name] of names.entries()){
      if(files.has(dir+'/'+i))attempt.records[name]=files.get(dir+'/'+i);
    }
    return output;
  };
  try{
    const result=await api.readLoginShell(asked,{...setup,run});
    row.values=Object.fromEntries(result.values??[]);
    if(!win)Object.assign(row,{attempt:calls,kind:result.kind,files:result.files??[],folders:result.folders??[]});
    return result;
  }catch(error){
    row.failed=true;
    throw error;
  }finally{
    active=undefined;
    assert.equal(files.size,0);
    (win?windows:reads).push(row);
  }
}

const tests=[],suites=[];
const registryInputs=new WeakMap();
const test=source('plugins/shell-env/test/login-shell-env.test.ts');
const until=test.indexOf('describe("on this machine"');
assert.ok(until>0);
evaluate(test.slice(0,until),{
  assert, runCommand, readLoginShell,
  describe:(title,body)=>{suites.push(title);body()},
  it:(_,body)=>tests.push(body),
  loginShellEnv:env=>{
    const picked=api.loginShellEnv(env);
    starts.push({env,picked});
    return picked;
  },
  zshSourced:raw=>{
    const files=api.zshSourced(raw);
    traces.push({raw,files});
    return files;
  },
  parseRegistry:raw=>{
    const map=api.parseRegistry(raw);
    registryInputs.set(map,raw);
    parses.push({raw,values:Object.fromEntries([...map].map(([k,v])=>[k,v.value])),
      expanded:[...map].filter(([,v])=>v.type==='REG_EXPAND_SZ').map(([k])=>k)});
    return map;
  },
  registryValues:(asked,user,system,env)=>{
    const result=api.registryValues(asked,user,system,env);
    lookups.push({names:[...asked],env,user:registryInputs.get(user),
      system:registryInputs.get(system),values:Object.fromEntries(result)});
    return result;
  }
});
assert.equal(suites.length,4);
assert.equal(tests.length,14);
for(const test of tests)await test();
assert.deepEqual([reads.length,windows.length,starts.length,traces.length,parses.length,lookups.length],
  [8,4,2,2,3,1]);

// Retain casing, presence and precedence. Use only nonsecret display
// settings and example values in the checked-in fixture.
const fixture=JSON.stringify({cases:tests.length,reads,windows,starts,traces,parses,lookups})
  .replaceAll('OPENAI_API_KEY','ROOM_THEME').replaceAll('ANTHROPIC_API_KEY','ROOM_LAYOUT')
  .replaceAll('anthropic_api_key','room_layout').replaceAll('sk-','sample-');
save('internal/roomenv/testdata/pi-login-read.json',JSON.parse(fixture));
console.log(tests.length,'pinned cases,',reads.length,'startup reads,',windows.length,
  'registry reads,',starts.length+traces.length+parses.length+lookups.length,'direct projections');
