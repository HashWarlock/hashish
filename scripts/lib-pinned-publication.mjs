// The reference side of the publication comparison. Pi parses source
// requests, computes offers, judges claims, checks preview identity,
// plans changes, updates app records and runs its source controller.
// Test adapters provide local copies, the device policy and an in-memory
// inventory in place of a running Pi server.
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {dirname,isAbsolute,join,resolve,sep} from 'node:path';
import {homedir} from 'node:os';
import {readFile} from 'node:fs/promises';
import {source,evaluate} from './lib-pinned-roam.mjs';
import {context,fixtures,FollowedValue,sourceCommands,piSources} from './lib-pinned-source-control.mjs';

const unit=name=>source('src/plugin-sources/'+name+'.ts');
const rawSource=unit('source');
const parse=evaluate(rawSource.slice(0,rawSource.indexOf('/** The names reserved'))+
  rawSource.slice(rawSource.indexOf('function refused(')),{createHash,dirname,isAbsolute,join,resolve,sep,homedir},
  '{parseSource,sourceKey,requestOf,symlinkName}');
const records=evaluate(unit('records'),{},'{artifactColumns,runningColumns,targetColumns,runningOf,sameArtifact}');
const manifest=source('src/plugin-manifest.ts');
function section(text,first,last){
  const a=text.indexOf(first),b=text.indexOf('\n}',text.indexOf(last,a));
  assert.ok(a>=0&&text.indexOf(last,a)>=a&&b>a);
  return text.slice(a,b+2);
}
const shared=source('src/api/v1/shared/plugin-manifest.ts');
const limits=evaluate(section(shared,'export const MANIFEST_BOUNDS','export const MANIFEST_BOUNDS'),
 {pluginNameMax:()=>128},'MANIFEST_BOUNDS');
const helpers=evaluate(['quoted','reservedName'].map(n=>section(manifest,'export function '+n,'export function '+n)).join('\n'),
 {MANIFEST_BOUNDS:limits},'{quoted,reservedName}');
const selection=source('src/plugin-selection.ts');
const judgeFolders=evaluate(section(selection,'export function judgeFolders','function verdictOf')+'\n'+
  section(selection,'const CHOSEN:','function lastPart'),helpers,'judgeFolders');
const {judgeCandidates,candidateOf}=evaluate(unit('candidates'),{judgeFolders},'{judgeCandidates,candidateOf}');
const offeredOf=evaluate(section(unit('staging'),'export function offeredOf','export function offeredOf'),{},'offeredOf');

export async function referenceHost(root,packages){
  const copies=new Map(),live=new Map(),saved=new Map(),enabled=new Map();
  const {samePreview,plannedChange,changeSource,mergeApp}=evaluate(unit('publication'),{
    ...records,epochNow:()=>1000,copyPackage:(_,copy)=>copies.get(copy).folder,
    copyHolds:async(_,copy,key,artifact)=>{
      const present=copies.get(copy);
      return present?.source===key && records.sameArtifact(artifact,present.artifact);
    }
  },'{samePreview,plannedChange,changeSource,mergeApp}');
  let app=[],counter=0;
  const base=new fixtures.SourcesBase(),discovery=new FollowedValue({plugins:[]});
  const state=name=>enabled.has(name)?(enabled.get(name)?'on':'off'):'missing';
  const offeredNow=value=>offeredOf(value.plugins,state);
  const all=()=>[...live.values()];
  const request=(text,base)=>{
    const spec=parse.parseSource(text,base);
    if(spec.kind==='refused')return spec;
    const key=parse.sourceKey(spec);
    return {kind:'request',source:key,request:parse.requestOf(spec),label:key};
  };
  function list(){
    return all().map(v=>fixtures.listedSource(v.source,{running:v.artifact,repository:v.link,
      request:v.request,revision:saved.get(v.source).revision}));
  }
  function refresh(){
    const present=new Set(all().map(v=>v.plugins[0].manifest.name));
    for(const k of enabled.keys())if(!present.has(k))enabled.delete(k);
    const plugins=all().map(v=>{
      const manifest=v.plugins[0].manifest;
      if(!enabled.has(manifest.name))enabled.set(manifest.name,true);
      return {plugin:v.link+'/package',manifest,verdict:{kind:'chosen'},
        switch:{kind:'free',on:enabled.get(manifest.name),from:'default'}};
    });
    discovery.set({plugins});base.list(list());
  }
  function rejected(changes){
    const reads=all().map(v=>candidateOf(v.plugins[0],v.source,root));
    return judgeCandidates(changes.map(v=>({link:v.link,origin:v.source,plugins:v.plugins})),reads,root,()=>[]);
  }
  async function materialize(text){
    const spec=request(text),key=spec.source;
    const info=packages.get(spec.request);
    assert.ok(info,'Missing approved fixture '+spec.request);
    const dir=join(root,info.folder);
    const data=JSON.parse(await readFile(join(dir,'plugin.json'),'utf8'));
    const v=fixtures.stagedSource('npm:local',data.version,data.name,data.requires??[]);
    const p=v.plugins[0];
    v.request=spec.request;v.label=v.source=key;
    v.link=parse.symlinkName(key);
    p.chordName=p.plugin.name=v.link;
    p.dir=p.plugin.dir=dir;
    p.manifest={...p.manifest,...data};
    v.artifact=info.artifact??{kind:'dir',path:dir};
    v.copy=info.artifact?'copy-'+info.artifact.commit:undefined;
    v.against.revision=saved.get(key)?.revision??0;
    v.offered=offeredNow(v);
    if(v.copy)copies.set(v.copy,{source:key,artifact:v.artifact,folder:dir});
    return v;
  }
  async function submit(batch){
    const plans=[];
    for(const change of batch){
      const key=changeSource(change);
      const entry={change,source:key,label:key,link:parse.symlinkName(key)};
      const view=list().map(v=>({...v,generation:undefined}));
      const plan=await plannedChange(entry,{sources:view},{app,records:[...saved.values()]},
        undefined,false,{copies:root,admits:()=>true,offeredNow,
          asPreviewed:async v=>samePreview(v,await materialize(v.request))},context);
      plans.push({entry,plan});
    }
    const failures=rejected(plans.filter(p=>p.plan.kind==='planned'&&p.plan.staged).map(p=>p.plan.staged));
    const passing=[],changes=[];
    for(const {entry:{source:key},plan} of plans){
      const why=plan.kind==='refused'?plan.why:failures.get(plan.link);
      const outcome=why?{kind:'refused',why}:plan.outcome;
      changes.push({source:key,label:key,outcome});
      if(why)continue;
      passing.push(plan);
      if(plan.record.kind==='delete'){live.delete(key);saved.delete(key)}
      else{
        live.set(key,plan.staged);
        saved.set(key,{...plan.record.row,revision:++counter});
      }
    }
    app=mergeApp(app,passing);
    refresh();
    return {changes,rollout:{kind:'none'},restartNeeded:false};
  }
  Object.assign(base.sources,{request,submit,
    async stage(text,target){
      const v=await materialize(text);
      if(target)assert.ok(records.sameArtifact(target,v.artifact));
      if(!live.has(v.source)){
        const why=rejected([v]).get(v.link);
        if(why)return {kind:'refused',why};
      }
      return v;
    },
    async check(key){
      const running=live.get(key),to=(await materialize(running.request)).artifact;
      return records.sameArtifact(to,running.artifact)?{kind:'current'}:{kind:'available',to,blocked:null};
    }});
  async function change(change){
    for(const name of change.request.plugins){assert.ok(enabled.has(name));enabled.set(name,change.request.on)}
    refresh();return base.change(change);
  }
  const runtime={plugins:{sources:base.sources,change,discovery:discovery.attach}};
  const server=await piSources(runtime);
  const commands=sourceCommands(runtime,server.service);
  return {
    async run(name,args){
      const command=commands.get(name);
      const result=command?await command.run(context,args):name==='switch'?
        await change({kind:'switch',request:args}):await server.service[name](args,context);
      await new Promise(r=>setImmediate(r));
      await server.pulse();
      return result;
    },
    async inventory(){return Object.fromEntries(enabled)},
    close:()=>server.close()
  };
}
