// Execute the pinned uploads hook with synchronous state setters, held
// transport promises and explicit cleanup. Compare publication decisions,
// not React scheduling or the time at which a prompt appears.
import assert from 'node:assert/strict';
import {evaluate,save,source} from './lib-pinned-roam.mjs';

export async function checkFilePanel(paths) {
  const names=[];
  const drag=evaluate(source('plugins/files/file-drag.ts'),{lastName:paths.lastName},'fileDragFile');
  evaluate(source('plugins/files/test/file-drag.test.ts'),{
    assert,describe:(_,body)=>body(),it:(_,body)=>body(),
    fileDragFile(subject,label,from) {
      const file=drag(subject,label,from);
      names.push({path:subject.path,label,name:file?.name??''});
      return file;
    }
  });
  assert.equal(names.length,3);
  save('internal/roomfiles/pi-file-drag.json',{names});
  const code = source('plugins/files/uploads.ts');
  const step = () => new Promise(resolve => setImmediate(resolve));
  function panel() {
    const state = [], sends = [], landed = Symbol('landed');
    let cleanup;
    const hook = evaluate(code,{
      useCallback:f=>f,useRef:current=>({current}),useMemo:f=>f(),
      useEffect:f=>{ cleanup=f() },
      useState:value=>{
        const i=state.push(value)-1;
        return [value,update=>{state[i]=update(state[i])}];
      },
      messages:{},useMessages:()=>({t:key=>key}),withAbortSignal:signal=>signal,
      useAction:()=>({overlap:async f=>{
        try {return {kind:'ok',value:await f({})}} catch {return {kind:'failed',error:'failed'}}
      }}),
      LANDED:landed,
      sendFile:(_file,{folder,name},_progress,signal)=>new Promise(resolve=>{
        signal.addEventListener('abort',()=>resolve(403),{once:true});
        sends.push({folder,name,signal,finish:(ok=true)=>resolve(ok?landed:403)});
      }),
    },'useUploads');
    const access={entry:async ({name})=>{
      if (name==='error.md') throw Error('unavailable');
      return {kind:name==='old.md'?'file':'absent'};
    }};
    const actions=hook(access);
    const start=(folder,...names)=>actions.start(names.map(name=>({name,size:2})),folder);
    return {actions,start,sends,close:cleanup,states:()=>state[0].map(job=>state[1].get(job.id).kind)};
  }
  const attempts=[];
  const observe=(name,p,expected)=>{
    assert.deepEqual(p.states(),expected);
    attempts.push({name,states:p.states(),sends:p.sends.map(s=>s.folder+'/'+s.name),
      cancelled:p.sends.map(s=>s.signal.aborted)});
  };
  const a=panel();
  a.start('plan','same.md','same.md');
  await step();
  observe('duplicate',a,['sending','asking']);
  const second=a.actions.replace(1);
  await step();
  observe('wait',a,['sending','checking']);
  assert.equal(a.sends.length,1);
  a.sends[0].finish(false);
  await step();
  observe('after failure',a,['failed','sending']);
  a.actions.retry(0);
  await step();
  observe('retry during replacement',a,['asking','sending']);
  a.sends[1].finish();
  await second;
  await step();
  a.actions.cancel(0);
  await step();
  observe('cancel',a,[]);
  const b=panel();
  b.start('plan','one.md','two.md');
  b.start('design','one.md');
  await step();
  observe('independent',b,['sending','sending','sending']);
  b.close();
  await step();
  observe('close',b,['sending','sending','sending']);
  assert.ok(b.sends.every(s=>s.signal.aborted));
  const c=panel();
  c.start('plan','old.md','error.md');
  await step();
  observe('conflict',c,['asking','failed']);
  c.actions.cancel(1);
  const replace=c.actions.replace(0);
  await step();
  observe('replace',c,['sending']);
  c.sends[0].finish();
  await replace;
  await step();
  observe('done',c,[]);
  const retry=panel();
  retry.start('plan','retry.md');
  await step();
  retry.sends[0].finish(false);
  await step();
  observe('failed',retry,['failed']);
  retry.actions.retry(0);
  await step();
  observe('retry',retry,['sending']);
  retry.actions.cancel(0);
  await step();
  observe('cancel send',retry,[]);
  const d=panel();
  d.start('plan','cancel.md');
  d.actions.cancel(0);
  await step();
  observe('before send',d,[]);
  assert.equal(d.sends.length,0);
  save('internal/canvas/testdata/pi-file-panel.json',{attempts});
  console.log('Pi Files uploads hook',attempts.length,'observations');
}
