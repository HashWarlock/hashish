// Host plumbing for the original row-facts tests. Load Chord's actual
// data-descriptor check and Pi's line followers and view resolver at the
// same Git object as the callback corpus. No plugin code runs in V.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {source,part,compile,revision} from './vroom-people-conformance.mjs';

const file=name=>source('src/things/'+name+'.ts');
const stub=(text,start)=>part(text,start,'\n}\n')+'\n}';
const strict=execFileSync('git',['--no-replace-objects','-C',process.argv[2],'cat-file',
  'blob',revision+':packages/chord/src/json.ts'],{encoding:'utf8',env:{...process.env,GIT_NO_LAZY_FETCH:'1'}});
export const isJsonValue=compile(part(strict,'export function isJsonValue('),{},'isJsonValue');
const views=file('world-views'),single=file('world-view'),world=file('world');
const api=compile([
  part(file('tables'),'export function opensWithOf','/** A live row'),
  stub(file('keyed-sets'),'export function addTo<'),stub(file('keyed-sets'),'export function removeFrom<'),
  stub(file('world-rows'),'export function sameValue('),
  part(file('line-infos'),'export class LineInfos'),
  stub(file('workspace-object'),'function presentInfo('),stub(file('workspace-object'),'function inertInfo('),
  part(file('store'),'async function archivedOf(', '/** How many of a kind'),
  stub(world,'function decidesAccess('),
  stub(single,'export function conditionsOf('),stub(single,'function compareIds('),stub(single,'function compareDecorated('),
  stub(file('selection-spec'),'export function sortRefusal('),stub(views,'function typesOf('),
  'class Resolve {#w;constructor(w){this.#w=w;}read(spec){return this.#resolve(spec);}\n'+
    part(views,'#resolve(spec: ViewSpec)', '/** The viewer state of')+'}',
].join('\n'),{NO_VIEW:'',NO_PARENT:'',NOT_ARCHIVED:0,readAll:(q,args)=>q(args),invalid:(_,message)=>Object.assign(Error(message),{code:'invalid'})},
'{LineInfos,Resolve,decidesAccess,compareDecorated,presentInfo,inertInfo,archivedOf}');

// Accessors and bigint values cannot be carried by a JSON trace. Record
// descriptors without invoking a getter or stringifying the original.
export function rejectedProperties(summary){
  return Object.entries(Object.getOwnPropertyDescriptors(summary)).map(([name,desc])=>{
    if(!('value' in desc))return {name,getter:true};
    if(typeof desc.value==='bigint')return {name,value:String(desc.value)+'n'};
    assert.ok(isJsonValue(desc.value));
    return {name,value:JSON.stringify(desc.value)};
  });
}

export function viewAdapter({f,caches,summaries,report,reg}){
  const {record}=f;
  const info=new api.LineInfos(caches,summaries,{report});
  const resolve=new api.Resolve({
    summaries,marks:()=>new Map(),isOwner:id=>f.allPeople().find(p=>p.person===id)?.owner,
    kindsOf:rows=>({things:new Set(rows.kinds),lines:new Set()}),
  });
  const observed=new Set();
  const measurements={'world-asks':0,'world-computes':0,'world-group-asks':0};
  let baseline;
  const attach=(kind,at,person)=>{
    const entry={at,kind};
    observed.add(entry);
    measurements[kind==='scope'?'world-asks':'world-group-asks']++;
    record('observe',{kind,at,actor:person.person});
    return {detach(){observed.delete(entry);}};
  };
  const open=(name,spec)=>{
    const {field,dir}=spec.sort[0];
    assert.equal(spec.depth,'here');
    assert.equal(spec.rows.kinds.length,1);
    record('viewOpen',{name,actor:spec.viewer.person,under:spec.under,kind:spec.rows.kinds[0],field,descending:dir==='desc'});
    const view={get rows(){
      let resolved;
      try{resolved=resolve.read(spec);}
      catch(error){if(error.code!=='invalid')throw error;}
      const rows=resolved?f.rows('things').filter(row=>resolved.thingKinds.has(row.kind)&&row.workspace===spec.under)
        .map(row=>{
          const value=summaries.summaryOf(row,{report})?.[field];
          return {id:row.thing,n1:value===undefined?Infinity:(dir==='desc'?-value:value)};
        }).sort(api.compareDecorated):[];
      record('viewRows',{name},rows.map(x=>x.id));
      return rows;
    }};
    return view;
  };
  return {
    open,attach:(at,p)=>attach('scope',at,p),attachGroup:(at,p)=>attach('group',at,p),
    changed:kinds=>info.resummarized(kinds),
    update(table,key,changes){
      const before=f.tx.get(table,key);
      f.tx.update(table,key,changes);
      if(table!=='workspaces')return;
      const after=f.tx.get(table,key);
      info.apply([{before,after}]);
      if(api.decidesAccess(before,after)){
        for(const item of observed){
          measurements[item.kind==='scope'?'world-asks':'world-group-asks']++;
          measurements['world-computes']++;
        }
      }
    },
    count(name){
      if(name==='chord.query.runs')return 0;
      assert.ok(Object.hasOwn(measurements,name));
      if(name==='world-group-asks'){
        if(baseline){
          const quiet=Object.keys(measurements).every(key=>measurements[key]===baseline[key]);
          record('quiet',{},quiet);
        }else baseline={...measurements};
      }
      return measurements[name];
    },
    async archivedOf({workspaces}){
      const ofIds=({workspaces})=>workspaces.map(workspace=>f.tx.get('workspaces',{workspace})).filter(Boolean);
      const values=await api.archivedOf({workspaces:{ofIds}},workspaces,{});
      return record('archivedOf',{workspaces},values);
    },
    describe(actor,workspace,present){
      const line=info.attachInfo(workspace,{advance(){}});line.detach();
      const value=(present?api.presentInfo:api.inertInfo)(workspace,line.value);
      return record('info',{actor,workspace},value);
    },
    workspace(principal,at){
      let activity,metadata,first=true,change=false;
      const actor=principal.person;
      record('listen',{actor,at});
      const facts=info.attachActivity(at,{advance:event=>{activity=event.value;change=true;}});
      const line=info.attachInfo(at,{advance:event=>metadata=event.value});
      metadata=line.value;
      activity=facts.value;
      return {info:{get value(){return metadata;}},activity:{
        watch:async()=>({start(){}}),
        get value(){
          record('activity',{at},{facts:activity,changed:first||change,infoChanged:first||metadata!==line.value});
          change=false;
          first=false;
          return activity;
        },
      }};
    },
    async seed(facet,tasks){
      const pending=[];
      facet({seed(kind,hook){
        record('seedStart',{kind:kind.name});
        pending.push(hook.making());
        reg.set(kind.name,{value:kind});
      }});
      assert.equal(pending.length,1);
      tasks.push(async()=>{await Promise.all(pending);record('seedDone',{});});
    },
  };
}
