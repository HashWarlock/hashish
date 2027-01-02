// Exercise Pi's page-follow callbacks with an in-memory history and
// workspace tree. Page decisions use the live pinned hooks supplied by
// the caller. Only the page probes in this suite are implemented here.
import assert from 'node:assert/strict';
import {evaluate,source} from './lib-pinned-roam.mjs';
import {routes} from './lib-pinned-page.mjs';

export async function pageMoves(decide) {
  const tests=[],traces=[];
  const tools=source('test/page-tools.ts');
  const take=name=>{
    const start=tools.indexOf('function '+name+'(');
    const end=tools.indexOf('\n}',start);
    assert.ok(start>0 && end>start);
    return tools.slice(start,end+2);
  };
  const {pathTo,at}=evaluate(take('pathTo')+'\nasync '+take('at'),{},'({pathTo,at})');
  const app='roam-test-app.app', nested='roam-test-app.nested', global='roam-test-app.global';
  const registry=[app,nested,global].map(id=>({id,listed:true}));
  async function paging(reader,run) {
    const tree={pi:'pi',A:'work',C:'child',O:'other',N:'nested',secret:'private',person:{kim:'kim'}};
    const parent=new Map([['child','work'],['work','pi'],['other','work'],['nested','work'],['private','pi']]);
    const trail=[],steps=[];
    let active=-1,next='',draw;
    function update(op,input='') {
      if(op==='open'||op==='push') {
        trail.splice(++active);
        trail.push(input);
      } else if(op==='back') {assert.ok(active>0);active--}
      const address=trail[active],route=routes.routeOf(address);
      const rows=[];
      for(let id=route.target.workspace;id;id=parent.get(id)) {
        assert.ok(rows.length<8);
        rows.unshift({workspace:id,app:id==='work'?app:id==='nested'?nested:''});
      }
      draw=decide(address,rows,registry,op==='open'||op==='reload');
      if(draw.kind==='replace') {
        trail[active]=draw.path;
        draw=decide(draw.path,rows,registry,false);
      }
      assert.equal(draw.kind,'shown');
      const current=draw.shown;
      steps.push({op,address,rows,after:trail[active],kind:current.kind,id:current.app?.id??'',
        piece:current.piece??[],count:trail.length});
    }
    // The callback reads the test app's id, current tab, and whether
    // its expected workspace root is present. No page DOM is imported.
    const probes={querySelector(selector) {
      const page=draw.shown;
      if(selector==='[data-things-not-available]')return page.kind==='unavailable'?{}:null;
      if(page.kind!=='app')return null;
      if(selector==='[data-things-app-cannot-show="'+app+'"]')return page.app.id===app&&!page.root?{}:null;
      if(selector==='[data-app]'||selector==='[data-app="'+page.app.id+'"]')return {dataset:{tab:page.piece[0]}};
      throw Error('Unknown page probe');
    }};
    const page={
      open:path=>update('open',path),
      browser:{
        evaluate(script){assert.equal(script,'document.querySelector("[data-open-id]").value = ""');next=''},
        type(selector,id){assert.equal(selector,'[data-open-id]');next=id},
        click(selector){
          assert.equal(selector,'[data-open-target]');
          const dest=routes.atPath({target:{kind:'workspace',workspace:next},face:{kind:'none'},from:draw.shown.app.id,piece:[]});
          update('push',dest);
        },
        wait(expression){
          const location=new URL(trail[active],'https://pi.test');
          assert.ok(evaluate('',
            {document:probes,location},expression),expression);
        },
        back:()=>update('back'),reload:()=>update('reload'), history:()=>({urls:trail.slice()}),
      },
    };
    const writes={
      workspace(name,owner){const id=name.toLowerCase();parent.set(id,owner);return id},
      role(){},
      store:fn=>fn({moveWorkspace:row=>{
        assert.equal(parent.get(row.workspace),row.parent);
        parent.set(row.workspace,row.to);
        update('move');
      }},{}),
    };
    await run(page,tree,writes);
    traces.push({reader,steps});
  }
  evaluate(source('plugins/things/test/page-follow.test.ts'),{assert,at,pathTo,paging,
    BROWSER_SKIP:false,ids:{workspace:s=>s},describe:(_,options,run)=>run(),
    it:(name,...args)=>tests.push({name,run:args.at(-1)})});
  assert.equal(tests.length,5);
  for(const test of tests)await test.run();
  assert.equal(traces.length,tests.length);
  return {registry,checks:tests.map(t=>t.name),traces};
}
