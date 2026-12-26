// Run only Pi's pinned tool attempt, output publisher and result builder.
// A synthetic clock holds back the next frame to exercise final delivery.
import assert from 'node:assert/strict';
import {readFileSync,writeFileSync} from 'node:fs';
import {toolReference} from './vroom-tool-loop-reference.mjs';

const [repo,mode]=process.argv.slice(2);
assert.ok(repo && ['--check','--write'].includes(mode) && process.argv.length===4);
const {pi,revision}=await toolReference(repo,{output:true});
const text=(s,repeat=1,skip)=>({text:s,repeat,...(skip?{skip}:{})});
const raw=(s,skip)=>({raw:s,repeat:1,...(skip?{skip}:{})});
const skip={bytes:91273,newlines:211,endsWithNewline:true};
const trials=[
  ['empty','head',32,2,[]],
  ['unterminated','tail',9,3,[raw('f09f'),raw('99')]],
  ['split','head',24,2,[raw('ef'),raw('bbbf41f09f'),raw('9982e282')]],
  ['bytes','tail',10,2,[raw('efbbbf6162'),raw('c0af7f0a'),text('é🔥\n')]],
  ['head','head',19,3,[text('review\n'),text('test 🙂\n',262144),text('done\n')]],
  ['tail','tail',19,3,[text('review\n'),text('test 🙂\n',262144),text('done\n')]],
  ['skip','tail',10,2,[text('old\n'),text('start\nok\nend\n',1,skip)]],
  ['gap','tail',12,2,[raw('6162f09f'),raw('6162636465666768696a6b6c6d6e6f70',{bytes:4294967299,newlines:2,endsWithNewline:false}),text('!\n')]],
  ['controls','head',23,3,[text('\x1b[31mBilling\x1b[0m\n'),text('API\n'),raw('e282')]],
  ['no-window','tail',0,0,[text('hidden\n'),text('even more\n')]],
  ['line','head',256,1,[text('first'),text('\nsecond\n'),text('third')]],
  ['long-line','tail',13,1,[text('header'),text('é💡',32768),text('end')]],
  ['tail-repeated','tail',5,2,[text('same\n'),text('same\n'),text('same\n')]],
  ['default','head',51200,2000,[text('ok.\n'),text('ok.\n',2101)]],
];
const results=[];
for(const [label,retain,maxBytes,maxLines,steps] of trials) {
  const input={kind:'model'},call={id:'call_1',name:'inspect'},context={};
  const slot={taskId:1,status:'running'},live={tools:[slot]},commits=[],reports=[];
  const tx={doc(token,id){assert.equal(token,pi.LiveDoc);assert.equal(id,4);return live}};
  let timer;
  const runtime={
    taskId:1,conversationId:4,now:()=>0,settings:{progress:{outputIntervalMs:100}},
    signal:new AbortController().signal,hooks:{each(name){assert.equal(name,'afterTool')}},
    setTimer(callback,ms){assert.ok(ms>0 && !timer);timer=callback;return ()=>{timer=undefined}},
    async commit(write,ctx,options) {
      assert.equal(ctx,context);
      assert.equal(options.persistence.kind,'deferred');
      await write(tx);
      commits.push({text:slot.output??'',bytes:slot.droppedBytes??0,lines:slot.droppedLines??0});
    },
    report(e){reports.push(e)},
  };
  const before=[];
  const tool={name:call.name,replay:'safe',outputLimits:label==='default'?undefined:{retain,maxBytes,maxLines},
    async execute(args,api){
      assert.deepEqual(api.outputWindow,retain==='head'?undefined:{maxBytes,maxLines,minIntervalMs:100,bytesPerSecond:102400});
      for(const item of steps){
        const chunk=item.raw?Buffer.from(item.raw,'hex'):item.text.repeat(item.repeat);
        api.output(chunk,item.skip);
        before.push(api.retainedOutput());
        await new Promise(resolve=>setImmediate(resolve));
      }
      return {};
    }};
  const attempt=await pi.startAttempt(runtime,input,call,tool,{},context);
  const value=await tool.execute({},attempt.api);
  const pending=await attempt.end();
  assert.equal(pending.length,0);
  assert.equal(timer,undefined);
  assert.deepEqual(reports,[]);
  assert.throws(()=>attempt.api.output('late'),/settled/);
  assert.throws(()=>attempt.api.retainedOutput(),/settled/);
  const final=await pi.finalResult(runtime,input,call,tool,value,attempt.reported,context);
  const snapshot=attempt.reported.output.snapshot();
  assert.equal(final.output[0]?.text??'',snapshot.text);
  assert.equal(final.diagnostics.length,Number(snapshot.droppedBytes>0));
  if(final.diagnostics.length){
    assert.equal(final.diagnostics[0].severity,'warn');
    assert.equal(final.diagnostics[0].code,'truncated');
  }
  results.push({label,tail:retain==='tail',max_bytes:maxBytes,max_lines:maxLines,steps,before,commits,
    final:{text:snapshot.text,bytes:snapshot.droppedBytes,lines:snapshot.droppedLines,
      warning:final.diagnostics[0]?.message??''}});
}
const path=new URL('../hashish/internal/durable/testdata/pi-tool-output.json',import.meta.url);
const costs=[
  ['same','same'],['ok','oké'],['old💡abc','💡abcd'],['old💡abc','✨abc'],
  ['x'.repeat(70),'x'.repeat(68)+'💡'],['😎',''],['old👨‍👩‍👧','👨‍👩‍👧!'],
  ['ab'.repeat(65),'ab'.repeat(45)+'!'],['🌐'.repeat(50),'🌐'.repeat(47)+' data'],
].map(([from,to])=>{
  const common=to.startsWith(from)?from.length:pi.overlap(from,to,65536);
  return {from,to,bytes:Buffer.byteLength(to.slice(common))};
});
const json=JSON.stringify({revision,results,costs},null,2)+'\n';
if(mode==='--write')writeFileSync(path,json);
else assert.equal(readFileSync(path,'utf8'),json,'Pi tool output changed');
console.log(results.length,'Pi tool attempts,',results.reduce((n,r)=>n+r.before.length,0),'retained views and',results.length,'settled outputs',mode);
