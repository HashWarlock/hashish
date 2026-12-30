// Run the six original driver callbacks. V controls input, history,
// diagnostics and disposal. Playwright observes the synthetic local page.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {mkdtemp,rm,stat} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join,resolve} from 'node:path';
import {setTimeout as sleep} from 'node:timers/promises';
import {source,evaluate} from './lib-pinned-roam.mjs';

const src=source('test/browser.test.ts');
const start=src.indexOf('const PROBE =');
const end=src.indexOf('/**\n * How `alone`',start);
assert.ok(start>0 && end>start);
const devices=source('src/api/v1/testing/browser.ts').split('\n')
  .filter(s=>/^export const (PHONE|DESKTOP): Viewport =/.test(s));
assert.equal(devices.length,2);
const {PHONE,DESKTOP}=evaluate(devices.join('\n'),{},'{PHONE,DESKTOP}');
const eventually=async(read,matches)=>{
  for(let i=0;i<200;i++) {
    const result=await read();
    if(matches(result))return result;
    await sleep(10);
  }
  throw Error('The pinned browser condition did not become true');
};
async function replay({origin,tmp,command,page,errors:serverErrors}){
  let turns=0;
  async function start(view=DESKTOP,dark=false) {
    let errors=[];
    const send=async(op,data={})=>{
      const result=await command({op,...data});
      if(result.missing)throw Error('no history entry');
      errors=result.errors;
      return result.text;
    };
    await send('start',{view:{...view,dark}});
    return {
      get errors(){return errors},
      size:view=>send('size',{view}),
      evaluate:expression=>page().evaluate(expression),
      // Poll the pinned expression directly. In-page string predicates can
      // invoke eval on a later animation frame and violate the fixture CSP.
      wait:expression=>eventually(()=>page().evaluate(expression),Boolean),
      call:async(method,args)=>{
        assert.equal(method,'Input.dispatchMouseEvent');
        assert.equal(args.type,'mouseWheel');
        const {x,y,deltaX:dx,deltaY:dy}=args;
        await send('wheel',{x,y,dx,dy});
        turns++;
      },
      open:target=>send('open',{target}),
      type:(target,value)=>send('type',{target,value}),
      text:target=>send('text',{target}),
      click:target=>send('click',{target}),
      history:async()=>{
        const {index,paths}=JSON.parse(await send('history'));
        return {index,urls:paths.map(path=>path==='about:blank'?path:origin+path)};
      },
      back:()=>send('back'), forward:()=>send('forward'), reload:()=>send('reload'),
      screenshot:async file=>{
        assert.equal(file,join(tmp,'browser-test-'+process.pid+'.png'));
        await send('screenshot');
      },
      close:()=>send('close')
    };
  }
  const openPage=async options=>{
    assert.equal(options.as.person,'anna');
    assert.deepEqual(options.plugins,['test/plugins/page-probe']);
    const browser=await start(options.viewport,options.colorScheme==='dark');
    return {browser,origin,open:browser.open,close:browser.close,server:{errors:serverErrors}};
  };
  const cases=[];
  evaluate(src.slice(start,end),{
    assert,context:{},ids:{person:id=>id},PHONE,DESKTOP,openPage,Browser:{start},
    eventually,stat,join,SHOTS:tmp,BROWSER_SKIP:false,
    describe:(_label,options,fn)=>{assert.equal(options.skip,false);fn()},
    it:(name,fn)=>cases.push({name,fn})
  });
  assert.equal(cases.length,6);
  for(const test of cases) {
    await test.fn();
    console.log('PASS',test.name);
  }
  assert.equal(turns,8);
}
const dir=await mkdtemp(join(tmpdir(),'vroom-probes-'));
try {
  const driver=process.env.HASHISH_BROWSER_DRIVER || join(dir,'driver');
  if(!process.env.HASHISH_BROWSER_DRIVER) {
    execFileSync(resolve('.tools/v',process.platform==='win32'?'v.exe':'v'),
      ['-cc','gcc','-cflags','-pipe','-o',driver,'test/integration/browser_sessions'],{stdio:'inherit'});
  }
  const {runBrowserSessions}=await import('../test/integration/browser-sessions.mjs');
  await runBrowserSessions(resolve(driver),replay);
}finally{
  await rm(dir,{recursive:true,force:true});
}
