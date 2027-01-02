// Run with Node 26 --conditions=source --input-type=module from the
// pinned Pi apps/roam/plugins/terminals directory, with this file on
// stdin. Uses Pi's unmodified store and actual Chord SQLite adapter.
// The store fixture and lifecycle follow test/store.test.ts (Pi MIT).
import assert from 'node:assert/strict';
import {NodeSqliteDatabase} from '@earendil-works/chord/sqlite/node';
import {BACKGROUND_CONTEXT as ctx,createHost,defineFacet,openStore,Server,sqliteBackend}
  from '@earendil-works/pi-roam/v1';
import {callerKey} from '@earendil-works/pi-roam/v1/server';
import {ids} from '@earendil-works/pi-roam/v1/testing';
import {Machine} from '@earendil-works/pi-roam/v1/environments';
import {recorded} from '../../test/things/plans.ts';
import {serveStore,TerminalsStore} from './store.ts';

const recording=recorded(/pi\.terminals\.store:/);
const opened=await openStore(sqliteBackend(new NodeSqliteDatabase(recording.database)),ctx);
const h=createHost({address:Server(),principal:{kind:'server'},principalKey:callerKey,store:opened,
  onError:e=>assert.fail(e.kind)});
try {
  await h.load([{name:'terminals',facet:defineFacet(f=>serveStore(f))}],ctx);
  const store=await h.get(TerminalsStore,{},ctx);
  const session=ids.session('s1'), other=ids.session('s2');
  const opener={kind:'person',person:ids.person('ann')};
  const machine=ids.thing('m1',Machine);
  const key='task-1';
  const start=()=>store.beginCall({session,key},ctx);
  const insert=async(terminal,room=session,folder='/w')=>store.insert({
    session:room,terminal,name:'',opener,location:{machine,folder}},ctx);
  const rows=async room=>(await store.stored.ofSession.page({session:room},10,ctx)).items;
  const events=[];
  const snap=async(label,room=session)=>{
    const ws=await rows(room);
    assert.ok(ws.every((w,i)=>!i||w.openedAt>ws[i-1].openedAt));
    events.push({label,rows:ws.map(w=>({id:w.terminal,number:w.number,name:w.name,folder:w.location.folder,
      kept:w.kept,cursor:w.readAt,ended:w.run.kind==='ended',code:w.run.exitCode??-1}))});
  };
  await insert('a');
  await insert('b',session,'C:\\Users\\ann');
  await insert('d',other);
  await snap('opened');
  await store.setKept({session,terminal:'a',kept:'device-42'},ctx);
  await store.rename({session,terminal:'a',name:'build'},ctx);
  await store.setReadAt({session,terminal:'a',readAt:20},ctx);
  await store.setReadAt({session,terminal:'a',readAt:10},ctx);
  for(const exitCode of [3,9])await store.setEnded({session,terminal:'a',exitCode},ctx);
  await snap('edited');
  const calls=[(await start()).kind,(await start()).kind];
  await store.remove({session,terminal:'a'},ctx);
  await store.endCall({session,key,result:{kind:'closed',window:1,terminal:'a'}},ctx);
  const done=await start();
  assert.deepEqual(done.result,{kind:'closed',window:1,terminal:'a'});
  calls.push(done.kind);
  await store.dropCall({session,key},ctx);
  calls.push((await start()).kind);
  await insert('c');
  await snap('reused');
  await store.clear({session},ctx);
  await snap('cleared');
  await snap('other',other);
  calls.push((await start()).kind);
  console.log(JSON.stringify({events,calls},null,2));
} finally {
  await h.close(ctx);
  await opened.close(ctx);
}
