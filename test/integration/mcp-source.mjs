// Run through scripts/vroom-mcp-source-conformance.mjs. The two real
// test peers check every Authorization header, including the delayed list.
import assert from 'node:assert/strict';
import {randomBytes} from 'node:crypto';
import {existsSync,readFileSync,writeFileSync} from 'node:fs';
import {join} from 'node:path';
import {policyPeers} from './mcp-probes.mjs';

export async function managedSource(t,httpMcp){
  const {a,b,root,secrets,probe,held,interrupt,finish}=
    await policyPeers(t,httpMcp,'--source',process.env.HASHISH_SOURCE_FIXTURE);
  const state=(route,version,policy='all',archive='live')=>
    writeFileSync(join(root,'source'),[route,version,route==='off'?'out':'in',archive,policy].join(' '));
  const original=secrets[0],second=secrets[1],replacement=randomBytes(32).toString('hex');
  secrets.push(replacement);
  state('a',1);
  await probe('make');await held();
  await probe('foreign',second);await probe('sign',original);await probe('list-a');
  await held('other');
  await probe('reserve',second,true);await probe('cleanup');await probe('list-a');
  await interrupt(async()=>{
    state('off',2);await probe('signed-out');await held();
  });
  const previous=a.authorizations().length;
  a.requireBearer(replacement);
  state('a',3);
  await held();await probe('old',original);await held();
  await probe('sign',replacement);await probe('list-a');
  state('missing',4);await probe('unavailable');await held();
  state('foreign',5);await probe('unavailable');await held();
  state('a',6);
  await held();await probe('sign',replacement);await probe('list-a');
  state('b',7,'a');
  await probe('refused');await held();await probe('denied',second);
  state('a',8,'a');
  await probe('unchanged');await probe('sign',replacement);await probe('list-a');
  await interrupt(async()=>{
    state('b',9,'b','archived');
    await probe('waiting');await held();
    state('b',9,'none');
    await probe('refused');await held();
    state('b',9,'b');
    await probe('written');await held();await probe('sign',second);await probe('list-b');
  });
  assert.ok(a.authorizations().slice(0,previous).every(h=>h==='Bearer '+original));
  assert.ok(a.authorizations().slice(previous).every(h=>h==='Bearer '+replacement));
  assert.ok(b.authorizations().every(h=>h==='Bearer '+second));
  assert.ok(a.connects()>0&&b.connects()>0);
  await probe('fail-delete');await held();
  assert.equal(existsSync(join(root,'notice')),false);
  await probe('delete');await probe('delete');await probe('gone');await held();
  assert.equal(readFileSync(join(root,'notice'),'utf8'),readFileSync(join(root,'life'),'utf8'));
  finish('processes, 1 interrupted credential write, 2 stalled listings, connections');
}
