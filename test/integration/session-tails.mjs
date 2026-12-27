// Committed session views over the public CLI, using only Pi fixture data.
import assert from 'node:assert/strict';
import {spawnSync} from 'node:child_process';
import {mkdtempSync,readFileSync,realpathSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join,resolve} from 'node:path';
import test from 'node:test';

const path=new URL('../../hashish/internal/durable/testdata/pi-session-tails.json',import.meta.url);
const {steps}=JSON.parse(readFileSync(path,'utf8'));
const windows=process.platform==='win32';
const cli=resolve(windows?'bin/hashish.exe':'bin/hashish');
const env=windows?{SystemRoot:process.env.SystemRoot,Path:process.env.PATH}:{};
const rejected={error:'Request rejected'};
const result=value=>({result:value});

for(const kind of ['memory-store','live-store','sqlite-store','chord-store']){
  test('Session views follow Pi commits, markers and forks over '+kind,t=>{
    const root=realpathSync(mkdtempSync(join(tmpdir(),'vroom-session-')));
    t.after(()=>rmSync(root,{recursive:true,force:true,maxRetries:3}));
    const memory=kind==='memory-store',chord=kind==='chord-store';
    const name=kind==='sqlite-store'?'views.sqlite':'views';
    const run=(mode,pairs)=>{
      const suffix=memory?[]:[mode,name,...(chord?['harness']:[]),'--root',root];
      const input=pairs.map(([q])=>JSON.stringify(q)+'\n').join('');
      const proc=spawnSync(cli,['vroom',kind,...suffix],{env,cwd:root,windowsHide:true,input,encoding:'utf8',timeout:30000});
      assert.ifError(proc.error);
      assert.equal(proc.status,0,proc.stderr);
      const rows=proc.stdout.trim().split('\n').map(JSON.parse);
      assert.equal(rows.length,pairs.length);
      for(const [i,[,expected]] of pairs.entries())assert.deepEqual(rows[i],expected,kind+' '+mode+' frame '+i);
    };
    const replay=[],historical=[];
    for(const {sequence,writes,conversationId,at,bounds,view,invalid} of steps){
      if(writes){
        const committed=sequence+Number(chord);
        const req={op:'commit',batches:[writes],...(!memory?{expectedSequence:committed-1}:{})};
        replay.push([req,result({kind:'stored',stored:1,receipts:[[0,committed]]})]);
        continue;
      }
      for(const [op,response] of [['contextBounds',bounds],['readContext',view]]){
        const read=[{op,conversationId,at},invalid?rejected:result(response)];
        replay.push(read,read);
        // Reopen at the exact cutoff after all later appends and resets.
        if(invalid||bounds)historical.push([{op,conversationId,at:at??bounds.tail},read[1]]);
      }
    }
    run('create',replay);
    if(!memory)run('read',historical);
  });
}
