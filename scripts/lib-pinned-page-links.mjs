// Unmodified Pi pure link tests and live hooks on controlled, synchronous
// registry and lookup inputs. Only the documented probe operations exist.
import assert from 'node:assert/strict';
import {source,evaluate} from './lib-pinned-roam.mjs';
import {routes,target} from './lib-pinned-page.mjs';

const ids={workspace:x=>x,person:x=>x,view:x=>x,kind:x=>x};
const keys=evaluate(source('src/things/target-key.ts'),{},'({sameTarget})');
const {arrivalAt}=evaluate(source('src/things/destination.ts'),{},'({arrivalAt})');
const {arrivalOf}=evaluate(source('src/things/app-order.ts'),{},'({arrivalOf})');
const destination=to=>({kind:to?.kind??'auto',id:to?.view??to?.app??'',piece:to?.piece??[]});
function testsOf(path,scope) {
  const cases=[];
  evaluate(source(path),{assert,ids,BROWSER_SKIP:false,describe:(_, ...args)=>args.at(-1)(),
    it:(name,run)=>cases.push({name,run}),...scope});
  return cases;
}
export async function linkCases() {
  const addresses=[],arrivals=[],screens=[],hrefs=[];
  let prefix=null;
  const web=evaluate(source('src/api/v1/web/links.ts'),{...routes,...keys,
    defineRegistry:()=>({}),useRegistry:()=>prefix,useCallback:fn=>fn},
    '({ownAddress,useLinkHref,namesScreen})');
  const tests=testsOf('test/link.test.ts',{ownAddress(url,origin,base,here){
    const value=web.ownAddress(url,origin,base,here);
    addresses.push({url,origin,base:base??'',here,answer:value??''});
    return value;
  }});
  tests.push(...testsOf('test/things/destination.test.ts',{atPath:routes.atPath,arrivalAt(t,to,app) {
    const at=arrivalAt(t,to,app);
    arrivals.push({target:target(t),to:destination(to),drawing:app??'',path:routes.atPath(at)});
    return at;
  }}));
  for(const t of tests)await t.run();
  for(prefix of [null,'https://shell.test','https://shell.test/pi/acme/p1']){
    const href=web.useLinkHref();
    for(const path of ['/','/?app=pi.home','/w/pi?modal=pi.home/settings',...arrivals.map(x=>x.path)])
      hrefs.push({base:prefix??'',path,answer:href(path)});
  }
  for(const here of ['/w/pi/s1?app=acme.herd.app','/w/pi/s1/-/a?view=acme.wide','/w/pi/s1/p/leo?app=acme.herd.app']){
    for(const address of [here,'/at/w/s1?app=acme.herd.app','/at/w/s2?app=acme.herd.app',
        '/at/w/s1?view=acme.herd.app','/at/w/s1/-/a?view=acme.wide','/at/w/s1/-/b?view=acme.wide',
        '/at/w/s1?from=acme.herd.app','/at/w/s1/p/leo?app=acme.herd.app',here+'&modal=acme.me'])
      screens.push({here,address,answer:web.namesScreen(address,here)});
  }
  return {checks:tests.map(t=>t.name),addresses,arrivals,hrefs,screens};
}

const app='roam-test-app.app', nested='roam-test-app.nested', global='roam-test-app.global';
const entries=[{id:app},{id:nested,settingsPiece:['settings']},{id:global}];
const apps={first:entries[0],byId:new Map(entries.map(value=>[value.id,{value}]))};
const views=['roam-test-app.child','roam-test-app.wide'].map(id=>({id,nests:true}));
const tools=source('test/page-tools.ts');
const take=name=>{
  const i=tools.indexOf('function '+name+'('),j=tools.indexOf('\n}',i);
  assert.ok(i>0 && j>i);
  return tools.slice(i,j+2);
};
const {pathTo,at}=evaluate(take('pathTo')+'\nasync '+take('at'),{},'({pathTo,at})');
const viewSource=source('src/things/view-host.ts');
function bind(chord,draw,move){
  const host=evaluate(viewSource,{...routes,arrivalAt,arrivalOf,DrawingApp:{},createContext:()=>({}),
    useMemo:f=>f(),useHost:()=>chord,useContext:()=>undefined,useLinkHref:()=>path=>path,
    useSyncExternalStore:(_,get)=>get(),navigate:path=>move('push',path),redirect:path=>move('replace',path)},
    '({useLinks,pageHostOf})');
  const page=host.pageHostOf(chord);
  page.show({app:draw.app?.id,apps,path:draw.path??[]});
  return host.useLinks();
}

export async function viewMoves(decide) {
  const moves=[];
  async function paging(reader,run) {
    assert.equal(reader,'anna');
    const tree={pi:'pi',A:'work',C:'child',O:'other',N:'nested',M:'below',secret:'private',person:{anna:'anna'}};
    const parents={work:'pi',child:'work',other:'work',nested:'work',below:'nested',private:'pi'};
    const openers={work:app,nested};
    const trail=[],events=[],chord={};
    let draw,rows,sheet=false,workspace='',person='';
    function land(address) {
      const route=routes.routeOf(address);
      rows=[];
      for(let id=route.target.workspace;id;id=parents[id]) {
        assert.ok(rows.length<8);
        rows.unshift({workspace:id,app:openers[id]??''});
      }
      if(route.target.workspace===tree.secret)rows=[];
      const out=decide(address,rows,apps,views);
      if(out.kind==='replace') {
        events.push('replaceState');
        trail[trail.length-1]=out.path;
        return land(out.path);
      }
      assert.equal(out.kind,'shown');
      draw=out.shown;
    }
    const probes={querySelector(s) {
      if(s==='[data-probe-sheet]')return sheet?{}:null;
      if(s==='[data-things-not-available]')return draw.kind==='unavailable'?{}:null;
      if(s==='[data-things-app-cannot-show]')return draw.kind==='app'&&!draw.root?{}:null;
      if(s==='[data-child-own]')return draw.kind==='target'&&draw.content.kind==='view'?{}:null;
      assert.ok(s==='[data-app]'||s==='[data-app="'+draw.app?.id+'"]',s);
      return draw.kind==='app'?{dataset:{tab:draw.piece[0],focus:draw.focus?.kind==='person'?
        'p.'+draw.focus.workspace+'.'+draw.focus.person:''}}:null;
    }};
    const page={events,open(address) {
      workspace=person='';sheet=false;trail.push(address);land(address);
    },browser:{
      wait(condition){assert.ok(evaluate('',{document:probes,location:new URL(trail.at(-1),'https://pi.test')},condition),condition)},
      history:()=>({urls:trail.slice(),index:trail.length-1}),
      back(){assert.ok(trail.length>1);trail.pop();land(trail.at(-1))},
      evaluate(s){assert.equal(s,'document.querySelector("[data-open-id]").value = ""');workspace=''},
      type(selector,id){
        if(selector==='[data-open-person]')person=id;
        else {assert.ok(selector.endsWith('[data-open-id]'));workspace=id}
      },
      click(selector){
        if(selector==='[data-probe-sheet-open]'){sheet=true;trail.push(trail.at(-1));return}
        const action=selector.split(' ').at(-1).slice(6,-1);
        assert.ok(['open-target','replace-target','open-settings','open-view','go-to'].includes(action),action);
        const t=person?{kind:'person',workspace,person}:{kind:'workspace',workspace};
        const to=action==='open-settings'?{kind:'settings'}:action==='go-to'?{kind:'default'}:
          action==='open-view'?{kind:'view',view:'roam-test-app.wide'}:undefined;
        const replace=action==='replace-target';
        const links=bind(chord,draw,(step,path)=>{
          const item={before:trail.at(-1),rows,target:target(t),to:destination(to),sheet,replace,
            href:links.href(t,to),step:sheet?'replace':step,path};
          events.push(item.step+'State');
          if(item.step==='replace')trail[trail.length-1]=path;
          else trail.push(path);
          sheet=false;land(path);
          moves.push({...item,read:rows,after:trail.at(-1),shown:draw.kind==='target'?draw.content.kind:draw.kind});
        });
        links[replace?'replace':'open'](t,to);
      },
    }};
    await run(page,tree,{role(){},person:name=>name.toLowerCase(),workspace(name,parent,opener){
      const id=name.toLowerCase().replaceAll(' ','-');parents[id]=parent;openers[id]=opener;return id;
    }});
  }
  const tests=testsOf('plugins/things/test/view-host.test.ts',{paging,pathTo,at,
    historyMoves:page=>page.events.slice(),recordHistory:page=>{page.events.length=0}});
  assert.equal(tests.length,10);
  for(const test of tests)await test.run();
  return {checks:tests.map(t=>t.name),moves};
}
