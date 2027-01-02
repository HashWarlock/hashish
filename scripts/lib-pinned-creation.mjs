// Run the pinned makeAndInstall cases with their own stand-ins. Capture
// every response (including a lost acknowledgement) for native V replay.
// The root-policy callback drives the compiled V host on actual folders.
import assert from 'node:assert/strict';
import {mkdir,mkdtemp,readdir,readFile,realpath,rm,writeFile} from 'node:fs/promises';
import {join} from 'node:path';
import {source,evaluate} from './lib-pinned-roam.mjs';
import {answers,context,file,ServerCommands} from './lib-pinned-source-control.mjs';

export async function creationCases(scratch,vHost){
  const root=await realpath(await mkdtemp(join(scratch,'authoring-')));
  const tasks=[],cases=[];
  let group,step;
  const api=source('src/api/v1/shared/new-plugin.ts');
  const names=evaluate(source('src/api/v1/shared/agent-names.ts'),{},'agentTool');
  const dashedNameWarning=evaluate(api.slice(api.indexOf('export function dashedNameWarning')),
    {agentTool:names},'dashedNameWarning');
  const original=evaluate(file('new-plugin'),{sourceAnswer:answers.sourceAnswer,dashedNameWarning},'makeAndInstall');
  async function makeAndInstall(args,runtime,sources,restart,ctx){
    const item={name:args.name,restart,lost:'',attempts:0};
    const result=await original(args,{async newPlugin(...given){
      item.attempts++;
      const made=await runtime.newPlugin(...given);
      item.folder=made.folder;item.files=made.files;return made;
    }},{async add(request,ctx){
      assert.equal(item.request,undefined,'A second add is never safe');
      item.request=request;
      try{return item.reply=await sources.add(request,ctx)}
      catch(error){item.lost=error.message;item.reply=null;throw error}
    }},restart,ctx);
    item.expected=result;
    step.calls.push(item);
    return result;
  }
  async function testServer(config){
    const {dataDir,sharedRoot,admin}=config;
    const policy=JSON.parse(await readFile(join(admin.folder,'pi.json'),'utf8'));
    assert.equal(policy.plugins.ownFolder,false);
    // Deny folder admission by giving the host no approved source.
    // Protected roots apply even when the own folder is inactive.
    const avoid=[join(dataDir,'plugins'),join(dataDir,'plugin-sources'),sharedRoot,admin.folder];
    const host=await vHost(root);
    const create={async run(_,args){
      try{
        const result=await host.create(avoid,args);
        step.roots.push({outcome:result.install.kind,failed:result.failed,files:result.files});
        const manifest=JSON.parse(await readFile(join(result.folder,'plugin.json'),'utf8'));
        assert.equal(manifest.name,args.name);
        assert.match(await readFile(join(result.folder,'server.v'),'utf8'),/worker\.serve/);
        return result;
      }catch(e){
        assert.match(e.message,/is in or holds the plugin root/);
        step.roots.push({outcome:'protected'});
        throw e;
      }
    }};
    return {close:host.close,host:{async registry(key){
      assert.equal(key,ServerCommands);
      return {value:new Map([['plugin-new',create]])};
    }}};
  }
  evaluate(file('test/new-plugin.test'),{assert,context,ServerCommands,makeAndInstall,testServer,
    onlyBuiltIns:()=>[],mkdir,mkdtemp,readdir,realpath,rm,writeFile,tmpdir:()=>root,join,
    describe:(name,f)=>{group=name;f()},it:(title,run)=>tasks.push({group,title,run})});
  assert.equal(tasks.length,4);
  for(const {run,...info} of tasks){
    const cleanup=[];
    step={...info,calls:[],roots:[]};
    try{await run({after:f=>cleanup.push(f)})}
    finally{for(const f of cleanup.reverse())await f()}
    cases.push(step);
  }
  assert.deepEqual(cases.map(c=>c.calls.length),[1,3,1,0]);
  assert.deepEqual(cases[3].roots.map(r=>r.outcome),['protected','protected','protected','refused']);
  console.log('Passed 4 creation callbacks, 5 installation replies, 4 folder decisions');
  // The original assertions above run with Pi's own folder paths. Only
  // opaque labels belong in the portable transcript for the V replay.
  const made=cases[0].calls[0].folder;
  const requested=cases[0].calls[0].reply.label;
  assert.ok(made && requested && made!==requested);
  for(const call of cases.flatMap(c=>c.calls)){
    assert.equal(call.folder,made);
    assert.equal(call.request.source,'dir:'+made);
  }
  const record=JSON.stringify(cases,(_,value)=>typeof value==='string'
    ?value.replaceAll(made,'<made-folder>').replaceAll(requested,'<typed-folder>'):value);
  assert.ok(!record.includes(made) && !record.includes(requested));
  return JSON.parse(record);
}
