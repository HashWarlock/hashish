// Capture Pi's plugin state, apply preview and status from the native test
// suite. Filenames are labels. No files are loaded or installed.
import assert from 'node:assert/strict';
import {source,evaluate,save} from './lib-pinned-roam.mjs';

function declaration(path,name){
  const ts=source(path), pos=ts.indexOf('export function '+name+'(');
  assert.ok(pos>=0);
  return ts.slice(pos,ts.indexOf('\n}',pos)+2);
}
const lib=evaluate(declaration('src/api/v1/shared/plugin-state.ts','switchedOff')+'\n'+
  declaration('src/things/plugin-info.ts','manifestFields')+'\n'+source('plugins/control/plugin-states.ts'),{},
  '{entryState,entryRows,judgedRows,failingPlugins,applyChangesOf,toApplyOf,pluginsStatus}');
const samples=[],tests=[],sets=[];
const empty={dirty:[],install:[],restart:[],base:[]};
const noDebt={plugins:{},repositories:[]};
const capture=(rows=[],{marks=empty,failures=[],applied={kinds:{}},owed=noDebt,projection=[]}={},
    policy={change:{kind:'same'}},updates=0)=>{
  const status=lib.pluginsStatus(failures,marks,policy,lib.toApplyOf(rows,marks,owed),updates);
  const judged=lib.judgedRows(rows,{marks,failures,applied,owed,projection});
  const off=s=>s!=null && s.kind!=='required' && !s.on;
  samples.push({
    input:{
      folders:rows.map(r=>({plugin:r.plugin,root:r.root,folder:r.dir,name:r.manifest?.name??'',
        verdict:r.verdict.kind,disabled:off(r.switch),requires:r.manifest?.requires??[]})),
      running:Object.values(applied.kinds).flat().map(r=>({plugin:r.plugin,root:r.root,folder:r.dir})),
      failed:failures.flatMap(r=>r.failed.map(f=>f.plugin)),
      dirty:marks.dirty,install:marks.install,restart:marks.restart,base:marks.base.length>0,
      projected:Object.fromEntries(projection.map(p=>[p.plugin,off(p.switch)])),
      switches:Object.entries(owed.plugins).map(([name,take])=>({name,take})),
      repositories:owed.repositories.map(({repository,source})=>({repository,source})),policy:policy.change.kind,updates
    },
    result:{
      rows:judged.map(({row,state,needs})=>({plugin:row.plugin,kind:state.kind,next:state.next??'',
        since:state.changedSince??false,needs})),
      changes:lib.applyChangesOf(rows,marks,owed).map(c=>({kind:c.kind,plugin:c.plugin??'',name:c.name??'',
        repository:c.repository??'',source:c.source??'',why:c.why??[]})),
      kind:status.kind,count:status.count??0
    }
  });
};
const suite=source('plugins/control/test/plugin-states.test.ts');
const id=x=>x;
evaluate(suite,{
  ...lib,assert,ids:{pluginPath:id,session:id},describe:(_,fn)=>fn(),it:(name,fn)=>{
    const before=samples.length+sets.length;
    fn();
    assert.ok(samples.length+sets.length>before,'No V observation for '+name);
    tests.push(name);
  },
  failingPlugins(hosts){
    const result=lib.failingPlugins(hosts);
    sets.push({input:hosts.flatMap(r=>r.failed.map(f=>f.plugin)),expected:[...result].sort()});
    return result;
  },
  entryState(row,inputs){capture([row],inputs);return lib.entryState(row,inputs);},
  entryRows(rows,inputs){capture(rows,inputs);return lib.entryRows(rows,inputs);},
  pluginsStatus(f,m,p,n,u){capture([],{marks:m,failures:f},p,u);return lib.pluginsStatus(f,m,p,n,u);},
  toApplyOf(rows,marks,owed){capture(rows,{marks,owed});return lib.toApplyOf(rows,marks,owed);},
  applyChangesOf(rows,marks,owed){capture(rows,{marks,owed});return lib.applyChangesOf(rows,marks,owed);}
});
const row=(plugin,requires=[])=>({plugin,root:'/test',dir:'/test/'+plugin,manifest:{name:'acme.'+plugin,requires},
  verdict:{kind:'chosen'},switch:{kind:'free',on:true}});
for(const off of [true,false])for(const pending of [true,false])for(const status of ['same','invalid','changed']){
  const rows=[row('abc/check',['acme.other','acme.missing']),row('other'),row('abc2/check')];
  const marks={dirty:['abc/check','new','abc/check'],restart:['new'],install:['new','other'],base:[]};
  capture(rows,{marks,owed:{plugins:{'acme.other':pending?'off':'on'},repositories:[{repository:'abc',source:'test'}]},
    projection:[{plugin:'acme.other',switch:{kind:'free',on:!off}}],
    failures:pending?[{failed:[{plugin:'abc/check'},{plugin:'abc/check'}]}]:[]},{change:{kind:status}},3);
}
save('internal/roomplugins/testdata/pi-control.json',{tests,samples,sets});
console.log(tests.length,'Pi state tests,',samples.length,'snapshots,',sets.length,'live failure sets,',
  samples.reduce((n,x)=>n+x.result.changes.length,0),'preview changes');
