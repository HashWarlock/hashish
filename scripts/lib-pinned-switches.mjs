// Execute the original switches.test.ts on real temporary directories.
// V reads the fixtures, decides changes and computes the names in the
// command registry. The local server provides no plugin execution path.
import assert from 'node:assert/strict';
import {mkdir,mkdtemp,readFile,writeFile} from 'node:fs/promises';
import {join} from 'node:path';
import {ControlPlugins,context,file,ServerCommands} from './lib-pinned-source-control.mjs';
import {evaluate} from './lib-pinned-roam.mjs';
import {account,cases,connect,until} from './lib-pinned-panel.mjs';

export async function switchCases(exe,root){
  const tests=cases(),results=[];
  let step;
  function trace(kind,item){if(step)step[kind].push(item)}
  async function serverAt(dir){
    const userRoot=join(dir,'plugins');
    await mkdir(userRoot,{recursive:true});
    const panel=await connect(exe,dir,{folders:true},trace);
    let closed=false;
    const errors=[];
    async function holder(who=account,options){
      const ref=await panel.get(ControlPlugins,who,context,options);
      const change=ref.switch;
      ref.switch=async args=>{
        const reply=await change(args);
        const inventory=await ref.bindings();
        errors.splice(0,errors.length,...inventory.errors);
        if(step)step.switches.push({plugins:args.plugins,on:args.on,kind:reply.kind,
          states:reply.states??[],commands:inventory.commands,errors:inventory.errors.length});
        return reply;
      };
      return ref;
    }
    const server={
      userRoot,errors,async client(who){return {async get(key,_,ctx,options){
        assert.equal(key,ControlPlugins);
        return holder(who,options);
      }}},
      host:{async registry(key){
        assert.equal(key,ServerCommands);
        const ref=await holder();
        let inventory;
        try{inventory=await ref.bindings()}finally{await ref.release()}
        const value=new Map(inventory.commands.map(name=>[name,{name}]));
        for(const name of ['plugin-list','plugin-switch']){
          value.set(name,{async run(_,args){
            const response=await panel.command(name,args);
            if(name==='plugin-switch')step.commands.push({ok:response.ok,lines:response.lines});
            return response;
          }});
        }
        return {value};
      }},
      async apply(){
        const ref=await holder();
        try{return await ref.apply({})}finally{await ref.release()}
      },
      async close(){if(!closed){closed=true;await panel.close()}},
      async restart(){
        await server.close();
        const next=await serverAt(dir);
        await next.apply();
        return next;
      }
    };
    return server;
  }
  async function testServer(){
    return serverAt(await mkdtemp(join(root,'local-')));
  }
  evaluate(file('test/switches.test'),{...tests.scope,assert,context,ControlPlugins,ServerCommands,
    onlyBuiltIns:()=>[],owner:async()=>account,testServer,until,within:x=>x,mkdir,readFile,writeFile,join});
  await tests.execute(9,meta=>{step={...meta,operations:[],effects:[],windows:[],statuses:[],denials:[],switches:[],commands:[]}},()=>{
    results.push(step);
    step=undefined;
  });
  assert.equal(results[0].switches[0].commands.includes('polls-ping'),false);
  assert.equal(results[0].switches[0].commands.includes('files-ping'),true);
  assert.equal(results[5].switches[0].errors,0);
  console.log('Passed 9 switch callbacks with local V discovery and registry projection');
  return results;
}
