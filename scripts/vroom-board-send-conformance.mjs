// Original Pi send.test.ts on the pinned Chord/Things board server,
// plus the corresponding harness and Durable admission records.
import assert from 'node:assert/strict';
import {save} from './lib-pinned-roam.mjs';
import {kindReference} from './lib-pinned-kind.mjs';

const ref=await kindReference({canvasSend:true});
try{
  const cases=await ref.run('send');
  const {trace,entries}=ref.sender;
  assert.equal(cases.length,6);
  assert.equal(trace.length,7);
  assert.equal(entries.length,12);
  assert.equal(trace.filter(x=>x.placed).length,6);
  const ids=new Map();
  for(const {packet} of trace){
    const board=packet.entry.data.board;
    if(!ids.has(board))ids.set(board,'00000000-0000-4000-8000-'+String(ids.size+1).padStart(12,'0'));
  }
  assert.equal(ids.size,5);
  ids.set(trace[0].packet.author.person,'sha256:'+'a'.repeat(64));
  let value=JSON.stringify(trace);
  for(const [id,synthetic] of ids)value=value.replaceAll(id,synthetic);
  save('internal/durable/testdata/pi-board-send.json',{cases,trace:JSON.parse(value)});
  console.log('Pi board sends 6 callbacks, 7 submissions, 6 placements, 1 retry, 2 refusals');
}finally{ref.close()}
