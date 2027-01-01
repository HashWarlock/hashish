// Pin the original context, latest request, cache rate and ledger calls.
// Pi source is MIT, docs/vroom/PI-LICENSE. Test data is synthetic.
import assert from 'node:assert/strict';
import {execFileSync,spawn} from 'node:child_process';
import {mkdtemp,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join,resolve} from 'node:path';
import {createInterface} from 'node:readline';
import {evaluate,save,source} from './lib-pinned-roam.mjs';
import {replay} from '../test/integration/transcript-figures-fixture.mjs';

const read=file=>source('plugins/transcript/'+file);
const pi=evaluate(read('conversation-figures.ts'),{},'({transcriptFigures,promptOf,cacheHitRate,spentOf})');
const cases=[],transcripts=[],ledgers=[],rates=[],prompts=[];
let active;
function amounts(u){
  if(!u)return null;
  const {input,output,cacheRead,cacheWrite,totalTokens,cost}=u;
  return {input,output,cache_read:cacheRead,cache_write:cacheWrite,total_tokens:totalTokens,
    cost:{input:cost.input,output:cost.output,cache_read:cost.cacheRead,cache_write:cost.cacheWrite,total:cost.total}};
}
function transcriptFigures(items){
  const result=pi.transcriptFigures(items);
  transcripts.push({label:active,items,context:result.context??-1,last:amounts(result.last)});
  return result;
}
function spentOf(ledger){
  const result=pi.spentOf(ledger);
  ledgers.push({label:active,ledger,spent:amounts(result)});
  return result;
}
function cacheHitRate(value){
  const result=pi.cacheHitRate(value);
  rates.push({sample:amounts(value),rate:result??-1});
  return result;
}
function promptOf(value){
  const result=pi.promptOf(value);
  prompts.push({sample:amounts(value),tokens:result});
  return result;
}
evaluate(read('test/conversation-figures.test.ts'),{assert,ids:{entry:x=>x},
  describe:(_,fn)=>fn(),it:(label,fn)=>{active=label;fn();cases.push(label);},
  transcriptFigures,spentOf,cacheHitRate,promptOf});
assert.equal(cases.length,18);
save('internal/durable/testdata/pi-transcript-figures.json',{cases,transcripts,ledgers,rates,prompts});

const dir=await mkdtemp(join(tmpdir(),'transcript-figures-'));
try{
  const exe=process.env.VROOM_TRANSCRIPT_FIGURES||join(dir,process.platform==='win32'?'figures.exe':'figures');
  if(!process.env.VROOM_TRANSCRIPT_FIGURES){
    execFileSync(process.env.VEXE||resolve('.tools/v/v'),['-cc','gcc','-o',exe,'test/integration/transcript_figures'],
      {timeout:840000,stdio:'inherit'});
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
    const {engine,streams,passed}=await replay(read('test/figures.test.ts'),evaluate,step);
    assert.equal(passed.length,4);
    samples.sort((a,b)=>a-b);
    console.log(JSON.stringify({engine,streams,reference:cases.length,
      callbacks:passed.length,frames:samples.length,p50_us:samples[Math.ceil(samples.length*.5)-1],
      p95_us:samples[Math.ceil(samples.length*.95)-1],passed}));
  }finally{child.stdin.end();child.kill();}
}finally{await rm(dir,{recursive:true,force:true});}
