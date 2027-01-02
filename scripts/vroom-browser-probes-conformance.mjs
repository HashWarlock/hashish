// Six driver, three context and eight process callbacks from Pi.
// V controls input, history, diagnostics, page handles and disposal.
// Playwright observes the synthetic local page.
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
async function replay({origin,tmp,command,context,errors:serverErrors}){
  let turns=0;
  async function start(view=DESKTOP,dark=false) {
    let errors=[];
    const {handle}=await command({op:'start',view:{...view,dark}});
    const {cdp,page}=context(handle);
    const {targetInfo}=await cdp.send('Target.getTargetInfo');
    assert.ok(targetInfo.browserContextId);
    const send=async(op,data={})=>{
      const result=await command({op,handle,...data});
      if(result.missing)throw Error('no history entry');
      errors=result.errors;
      return result.text;
    };
    return {
      context:targetInfo.browserContextId,
      get errors(){return errors},
      size:view=>send('size',{view}),
      evaluate:expression=>page.evaluate(expression),
      // Poll the pinned expression directly. In-page string predicates can
      // invoke eval on a later animation frame and violate the fixture CSP.
      wait:expression=>eventually(()=>page.evaluate(expression),Boolean),
      call:async(method,args)=>{
        if(method==='Target.createTarget'){
          // The pinned tests try an extra tab in a live context, then
          // a target in a disposed one. No navigable URL is accepted.
          assert.deepEqual(args,{url:'about:blank',browserContextId:args.browserContextId});
          assert.ok(args.browserContextId);
          return cdp.send(method,args);
        }
        assert.equal(method,'Input.dispatchMouseEvent');
        assert.equal(args.type,'mouseWheel');
        const {x,y,deltaX:dx,deltaY:dy}=args;
        await send('wheel',{x,y,dx,dy});
        turns++;
      },
      open:target=>send('open',{target:target===origin+'/'?'/':target}),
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
  const contexts=src.indexOf('it("gives two pages at once');
  const afterContexts=src.indexOf('/** A directory for a run',contexts);
  assert.ok(contexts>end && afterContexts>contexts);
  // Use the existing origin, which also serves Pi's field fixture at /.
  evaluate(src.slice(contexts,afterContexts),{
    assert,Browser:{start},served:fn=>fn(origin),it:(name,fn)=>cases.push({name,fn})
  });
  assert.equal(cases.length,9);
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
  const {processChecks}=await import('./lib-pinned-browser-process.mjs');
  await processChecks(resolve(driver));
}finally{
  await rm(dir,{recursive:true,force:true});
}
