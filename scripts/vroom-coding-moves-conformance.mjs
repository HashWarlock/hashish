// Mount the pinned Pi area hook and its original TSX test components in
// React. The offline host supplies the route, page and test APIs. Record
// actions at the hook boundary for comparison with native V.
import assert from 'node:assert/strict';
import {createRequire} from 'node:module';
import {fileURLToPath} from 'node:url';
import {source,save} from './lib-pinned-roam.mjs';

const require=createRequire(new URL('../test/integration/package.json',import.meta.url));
const {chromium}=require('playwright');
const {buildSync,transformSync}=require('esbuild');
const bundle=buildSync({
  stdin:{contents:"window.React=require('react');window.flushSync=require('react-dom').flushSync;window.createRoot=require('react-dom/client').createRoot",
    resolveDir:fileURLToPath(new URL('../test/integration/',import.meta.url))},
  write:false,bundle:true,platform:'browser',define:{'process.env.NODE_ENV':'"production"'},
}).outputFiles[0].text;
function compile(name) {
  const text=source('plugins/'+name).replace(/^import [^;]+;/gm,'').replace(/^export /gm,'');
  const js=transformSync(text,{loader:name.endsWith('.tsx')?'tsx':'ts',target:'es2022'}).code;
  assert.doesNotMatch(js,/\bimport\s*[('"{}]|\brequire\s*\(/);
  return js;
}
const code={tree:compile('layout/tree.ts'),grid:compile('coding/area-grid.ts'),
  hook:compile('coding/area-moves.ts'),suite:compile('coding/test/area-moves.test.tsx')};
const engine=await chromium.launch({executablePath:process.env.CHROMIUM_PATH});
try {
  const page=await engine.newPage({serviceWorkers:'block'});
  const errors=[];
  page.on('pageerror',e=>errors.push(e));
  await page.route('**/*',r=>r.abort());
  await page.addScriptTag({content:bundle});
  const result=await page.evaluate(replay,code);
  assert.deepEqual(errors,[]);
  assert.equal(result.cases.length,5);
  assert.ok(result.cases.every(c=>c.count>0));
  save('internal/dashboard/testdata/pi-coding-moves.json',result);
  console.log(result.cases.length,'original React area callbacks,',result.steps.length,'recorded steps');
} finally {await engine.close()}

async function replay(code) {
  const run=(text,scope,out='undefined')=>Function(...Object.keys(scope),
    '"use strict";\n'+text+'\nreturn '+out)(...Object.values(scope));
  let fresh=0,phone=false,current,pending,cleanup;
  const tests=[],cases=[],steps=[];
  const tree=run(code.tree,{crypto:{getRandomValues(words){words[1]=++fresh;return words}}},
    '{activatePane,applyPaneEdit,closePanes,groupOf,groupsOf,keepPane,keepPanes,markPending,'+
    'openPane,openPending,panesOf,paneTree,parsePaneTree,splitPane}');
  const grid=run(code.grid,{...tree,codingWeb:{pageSlot:(_,o)=>o}},
    '{FRESH_AREA,TRANSCRIPT,arranged,closeViews,openView,paneOfView,samePiece,seen,withFocused,withPiece}');
  const main={kind:'main'};
  const hooks=run(code.hook,{...React,...tree,...grid,MAIN:main,
    useNarrowViewport:()=>phone,useScreenId:()=>String(steps.length)},'{useAreaMoves}');
  const fail=(message,a,b)=>{throw new Error([message,JSON.stringify(a),JSON.stringify(b)].join(' / '))};
  const assert={
    equal(a,b,m){if (!Object.is(a,b)) fail(m,a,b)},
    notEqual(a,b,m){if (Object.is(a,b)) fail(m,a,b)},
    ok(a,m){if (!a) fail(m,a,true)},
    deepEqual(a,b,m) {
      const equal=(x,y)=>Object.is(x,y) || (x!==null && y!==null &&
        typeof x==='object' && typeof y==='object' && Array.isArray(x)===Array.isArray(y) &&
        Object.keys(x).length===Object.keys(y).length &&
        Object.keys(x).every(k=>Object.hasOwn(y,k)&&equal(x[k],y[k])));
      if (!equal(a,b)) fail(m,a,b);
    },
  };
  const settle=()=>new Promise(done=>setTimeout(done,0));
  function flush() {
    if (!pending) return;
    if (pending.history && pending.route.length) {
      const view=current.grid.views[current.focused];
      assert.deepEqual([view?.part??view?.thing,...(view?.piece??[])],pending.route.slice(1),'committed route');
    }
    steps.push({...pending,output:current.grid,focus:current.focused,
      fresh:'g-'+fresh.toString(16).padStart(16,'0')});
    pending=undefined;
  }
  function useHostedRoute(_,address,set) {
    const move=(value,inner,how)=>{
      const piece=value.kind==='main'?[]:[value.kind==='side'?'~side':'~thing',
        value.part??value.thing,...(inner??[])];
      if (pending) {pending.history=how;pending.route=piece}
      set(piece,how);
    };
    return {inner:address.slice(2),value:address.length?{kind:'side',part:address[1]}:main,
      go:(value,inner)=>move(value,inner,'push'),replace:(value,inner)=>move(value,inner,'replace')};
  }
  function useAreaMoves(route,entries,slot) {
    const moves=hooks.useAreaMoves(route,entries,slot);
    React.useLayoutEffect(()=>{current=moves});
    const step=(action,fn)=>{
      flush();
      pending={input:current.grid,command:{kind:'navigate',focused:current.focused,narrow:phone,action},
        history:'',route:[]};
      // The mounted child's seen notification is a passive effect.
      // Give each synthetic user gesture its own React commit boundary.
      if (action.kind==='seen') fn();
      else flushSync(fn);
    };
    const open=(pick,value,options,group,fn)=>{
      const entry=entries.find(e=>e.part===pick.part);
      const view={kind:'part',part:entry.part,tabs:entry.tabs,piece:entry.pieceOf(value)};
      step({kind:'open',view,placement:entry.placement,tab:options?.pending?'pending':'kept',
        focus:options?.focus!==false,...(group?{group}:{})},fn);
    };
    const act=React.useMemo(()=>({
      seen:pane=>step({kind:'seen',pane},()=>moves.act.seen(pane)),
      arrange:edit=>step({kind:'arrange',edit},()=>moves.act.arrange(edit)),
      piece:(pane,piece,how)=>step({kind:'piece',pane,piece,how,
        placement:entries.find(e=>e.part===current.grid.views[pane].part)?.placement},()=>moves.act.piece(pane,piece,how)),
      close:closed=>step({kind:'close',closed},()=>moves.act.close(closed)),
      add:(pick,group)=>open(pick,undefined,undefined,group,()=>moves.act.add(pick,group)),
    }),[moves.act]);
    const side={open:(pick,value,options)=>open(pick,value,options,undefined,()=>moves.side.open(pick,value,options))};
    return {...moves,act,side};
  }
  run(code.suite,{...grid,...tree,React,...React,assert,useHostedRoute,useAreaMoves,context:{},
    codingRoute:{},messages:{message:k=>k},DESKTOP:false,PHONE:true,setImmediate:fn=>setTimeout(fn,0),
    describe:(_,fn)=>fn(),it:(name,fn)=>tests.push({name,fn}),afterEach:fn=>{cleanup=fn},
    waitFor:async check=>{
      for (let i=0;i<250;++i) {
        try {return check()} catch (e) {if(i===249)throw e}
        await new Promise(done=>setTimeout(done,8));
      }
    },
    pageStandIns:async({viewport})=>{
      phone=viewport;
      const el=document.createElement('div');
      document.body.append(el);
      const root=createRoot(el);
      return {render:view=>root.render(view),close:async()=>{root.unmount();el.remove()}};
    },
  });
  for (const test of tests) {
    const start=steps.length;
    try {
      await test.fn();
      await settle();
      flush();
      cases.push({name:test.name,start,count:steps.length-start});
    } finally {await cleanup()}
  }
  return {cases,steps};
}
