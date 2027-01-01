// Pinned sender identity, queued row updates, presence and chat access.
// Pi test source is MIT, docs/vroom/PI-LICENSE.
import assert from 'node:assert/strict';
import {execFileSync,spawn} from 'node:child_process';
import {mkdtemp,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join,resolve} from 'node:path';
import {createInterface} from 'node:readline';
import {evaluate,save,source} from './lib-pinned-roam.mjs';
import {replay} from '../test/integration/transcript-senders-fixture.mjs';

const path=file=>source('plugins/transcript/'+file);
const ids={person:x=>x,session:x=>x,conversation:x=>x};
const actual=evaluate(path('senders.ts'),{createContext:()=>null},'({senderOf,sameAuthor})');
const tests=[],senders=[],pairs=[];
function senderOf(author,view) {
  const sender=actual.senderOf(author,view);
  const live=author?.person && view.nameOf(author.person);
  const names=live?{[author.person]:live}:{};
  senders.push({author:author??{},view:{reader:view.reader??'',names},sender});
  return sender;
}
function sameAuthor(a,b){
  const same=actual.sameAuthor(a,b);
  pairs.push({a:a??{},b:b??{},same});
  return same;
}
evaluate(path('test/senders.test.ts'),{assert,ids,senderOf,sameAuthor,
  describe:(_,fn)=>fn(),it:(name,fn)=>{fn();tests.push(name);}});
assert.equal(tests.length,4);
const plugin={kind:'plugin',plugin:'example',name:'Build'};
senderOf(plugin,{reader:'anna'});
sameAuthor(plugin,{...plugin});
sameAuthor(plugin,{...plugin,name:'Review'});
sameAuthor(plugin,{...plugin,plugin:'another'});
save('internal/roomtranscript/testdata/pi-senders.json',{tests,senders,pairs});

const dir=await mkdtemp(join(tmpdir(),'transcript-senders-'));
try{
  const exe=process.env.VROOM_TRANSCRIPT_SENDERS||join(dir,process.platform==='win32'?'senders.exe':'senders');
  if(!process.env.VROOM_TRANSCRIPT_SENDERS){
    execFileSync(process.env.VEXE||resolve('.tools/v/v'),['-cc','gcc','-o',exe,'test/integration/transcript_senders'],
      {timeout:300000,stdio:'inherit'});
  }
  const child=spawn(exe,[],{stdio:['pipe','pipe','inherit']});
  const lines=createInterface({input:child.stdout})[Symbol.asyncIterator]();
  const samples=[];
  async function step(request){
    const start=process.hrtime.bigint();
    assert.ok(child.stdin.writable,'V Transcript host unavailable');
    child.stdin.write(JSON.stringify(request)+'\n');
    const line=await lines.next();
    assert.equal(line.done,false,'No reply for '+request.op);
    const frame=JSON.parse(line.value);
    samples.push(Number(process.hrtime.bigint()-start)/1e3);
    return frame;
  }
  try{
    const passed=await replay(path,step);
    assert.equal(passed.length,11);
    samples.sort((a,b)=>a-b);
    console.log(JSON.stringify({identity:tests.length,senders:senders.length,pairs:pairs.length,
      callbacks:passed.length,frames:samples.length,p50_us:samples[Math.ceil(samples.length*.5)-1],
      p95_us:samples[Math.ceil(samples.length*.95)-1],passed}));
  }finally{child.stdin.end();child.kill();}
}finally{await rm(dir,{recursive:true,force:true});}
