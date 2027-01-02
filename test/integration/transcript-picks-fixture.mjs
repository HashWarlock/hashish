// Browser-only test host for Pi's original stand-in. React handles the
// mount and callbacks. VroomReader owns the actual picker and reply policy.
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {fileURLToPath} from 'node:url';
import {buildSync,transformSync} from 'esbuild';
import {chromium,firefox,webkit} from 'playwright';

export async function replay(source){
  const clean=source.replace(/^import [^;]+;/gm,'');
  const {code}=transformSync(clean,{loader:'tsx',target:'es2022',jsxFactory:'React.createElement'});
  assert.doesNotMatch(code,/\bimport\s*[('"{}]|\brequire\s*\(/);
  const engine=process.env.HASHISH_READER_ENGINE||'chromium';
  const browser=await {chromium,firefox,webkit}[engine].launch(
    engine==='chromium'?{executablePath:process.env.CHROMIUM_PATH}:{});
  const errors=[];
  try{
    const page=await browser.newPage({serviceWorkers:'block'});
    page.on('pageerror',err=>errors.push(err.message));
    await page.route('**/*',route=>route.abort());
    const react=buildSync({stdin:{contents:"export * from 'react'; export {createRoot} from 'react-dom/client';",
      resolveDir:fileURLToPath(new URL('.',import.meta.url))},define:{'process.env.NODE_ENV':'"production"'},
      bundle:true,write:false,format:'iife',globalName:'React'}).outputFiles[0].text;
    await page.addScriptTag({content:react});
    for(const name of ['session','reader']){
      const file=new URL('../../hashish/internal/canvas/'+name+'.js',import.meta.url);
      await page.addScriptTag({content:readFileSync(file,'utf8')});
    }
    const tested=await page.evaluate(run,code);
    assert.equal(tested.length,1);
    assert.deepEqual(errors,[]);
    return {engine,tested};
  }finally{await browser.close();}
}

async function run(code){
  const tests=[];
  let begin,end;
  function eq(a,b,reason=''){
    if(a!==b)throw Error(reason+' expected '+JSON.stringify(b)+' got '+JSON.stringify(a));
  }
  const assert={ok:(a,r)=>eq(!!a,true,r),equal:eq,deepEqual:(a,b,r)=>eq(JSON.stringify(a),JSON.stringify(b),r)};
  function useModelChoice(saved,set){
    const [,redraw]=React.useReducer(n=>n+1,0);
    const scope=React.useRef({}).current;
    const row=React.useRef();
    row.current={scope,read:true,configure:true,saved,set};
    const instance=React.useMemo(()=>new VroomReader.ModelChoice(()=>row.current,redraw),[]);
    React.useLayoutEffect(()=>()=>instance.close(),[instance]);
    return instance.state;
  }
  const bindings={assert,useModelChoice,context:{},ids:{thing:x=>x,model:x=>x},ModelProvider:{},
    describe:(_,fn)=>fn(),it:(label,fn)=>tests.push({label,fn}),beforeEach:fn=>{begin=fn;},afterEach:fn=>{end=fn;},
    async waitFor(read){
      const until=performance.now()+10000;
      for(;;){
        try{return read();}catch(err){if(performance.now()>=until)throw err;}
        await new Promise(resolve=>setTimeout(resolve,8));
      }
    },
    async pageStandIns(){
      const host=document.body.appendChild(document.createElement('div'));
      const root=React.createRoot(host);
      return {errors:[],render:node=>root.render(node),close:()=>{root.unmount();host.remove();}};
    },
  };
  Function(...Object.keys(bindings),'"use strict";\n'+code)(...Object.values(bindings));
  for(const test of tests){
    await begin();
    try{await test.fn();}finally{await end();}
  }
  return tests.map(t=>t.label);
}
