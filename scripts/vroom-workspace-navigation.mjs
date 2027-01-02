// Reference-only shim. Pi builds paths from the caller's party keys and
// applies its own keep, projection and access-count decisions. No browser
// observer or sweep queue is simulated here. Read again after each write.
import assert from 'node:assert/strict';
import {compile,part} from './vroom-people-conformance.mjs';
import {api as pi,file,forbidden} from './vroom-workspace-rules.mjs';
const method=(s,name)=>part(s,'\t'+name,'\n\t}')+'\n\t}';
const view=file('world-view'), views=file('world-views');
const {PresencePaths,ChildView,Access}=compile([
  part(file('access-rules'),'export function partyKeysOf(','\n}')+'\n}',
  part(file('presence-paths'),'const NONE:'),
  'const INERT={kind:"inert"};',
  'class Access {#w;constructor(w){this.#w=w;this.c=w.c;}',
  method(views,'ownAccess(state: ViewerState, line: WorkspaceLine): RowAccess {'),'}',
  'class ChildView {#w;counts={evaluated:0};constructor(w,state,paths,under){this.#w=w;this.state=state;this.paths=paths;this.spec={under,depth:"here"};}',
  'selects(){return true;} #kept(){return true;} #inScopePlace(){throw Error("unexpected thing");} summaryOf(){return null;} #marksOn(){return {};}',
  method(view,'#inScopeLine('),method(view,'#keptRef('),method(view,'projectChild('),
  'read(line){const ref=this.#keptRef({table:"line",workspace:line.workspace});return ref?this.projectChild(ref):undefined;}}'
].join('\n'),{partyKey:pi.partyKey,sessionOf:x=>x,asThing:x=>x,NO_PARENT:''},'{PresencePaths,ChildView,Access}');

export function navigation(f,asks,asActor,leaf) {
  const {rows,record,tx}=f;
  const current=at=>tx.get('workspaces',{workspace:at});
  const live=at=>current(at)?.path.every(x=>current(x)&&!current(x).archived);
  const index=table=>({index:key=>({get:id=>new Set(rows(table).filter(x=>(key==='here'?x.at:x.partyKey)===id))})});
  const c={...asks.reads,workspaces:{get:({workspace})=>live(workspace)?current(workspace):undefined},
    roles:index('roles'),elevations:{index:()=>({get:()=>new Set()})}};
  const rules={...asks,presentAt:(at,who)=>live(at)&&asks.roleAt(who,at).role!=='none'};
  const paths=new PresencePaths(rules,c,{paths:()=>()=>{}},{telemetry:{}});
  const world={c,holdsWorkspaces:k=>!leaf(k),isOwner:person=>!!tx.get('persons',{person})?.owner,
    seesLine:(s,l)=>rules.presentAt(l.workspace,s.who),ownAccess:(s,l)=>access.ownAccess(s,l)};
  const access=new Access(world);
  return (at,principal)=>{
    const caller=pi.actorOfPrincipal(principal),workspace=at||'pi';
    const args={workspace:at,...asActor(principal)};
    const sample=fn=>{
      const path=paths.hold(caller);
      try {
        const who=asks.who(caller);
        const answer=live(workspace)?asks.answer(workspace,workspace,caller):undefined;
        const admission=pi.admitWorkspace({workspace},principal,{
          get:()=>({answers:{[workspace]:answer},onPath:path.has(workspace)}),derive:(values,fn)=>fn(values),
        });
        return fn(admission,!!answer,new ChildView(world,{key:who.own,who},path,workspace));
      } finally {path.release();assert.equal(paths.size,0);}
    };
    const held=()=>sample(a=>!!a);
    if(!held()){
      record('navigate',args,null,true);
      throw forbidden('not given');
    }
    const info={get value(){return sample((admitted,present)=>{
      assert.ok(admitted);
      const show=present?pi.presentInfo:pi.inertInfo;
      return record('navigate',args,show(workspace,pi.infoOf(current(workspace))));
    });}};
    const children={watch:async()=>({start:()=>{}}), get value(){
      return sample((admitted,_,view)=>{
        assert.ok(admitted);
        const list=rows('workspaces').map(x=>view.read(x)).filter(Boolean).map(({workspace,kind,name,leaf,presence})=>({
          workspace,kind,name,leaf,presence:presence.kind==='present'?{kind:'present',access:presence.access}:presence
        }));
        return {rows:record('children',args,list)};
      });
    }};
    const state={get value(){
      const allowed=held();
      record('navigateState',args,allowed,!allowed);
      return {kind:allowed?'ready':'failed'};
    }};
    const ticks=()=>sample(a=>record('navigationTicks',args,a.granted));
    const ref={info,children,state,get granted(){return new Set(ticks());}};
    return new Proxy(ref,{get(obj,k){
      if(k in obj)return obj[k];
      if(k==='then')return;
      const enabled=ticks().some(t=>t===k||pi.methods[t]?.gives.includes(k));
      return enabled?()=>{}:undefined;
    }});
  };
}
