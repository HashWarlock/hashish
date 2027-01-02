// Run through scripts/vroom-mcp-policy-conformance.mjs.
import assert from 'node:assert/strict';
import {writeFileSync} from 'node:fs';
import {join} from 'node:path';
import {policyPeers} from './mcp-probes.mjs';

export async function routePolicy(t,httpMcp){
  const {a,b,root,secrets,probe,held,interrupt,finish}=
    await policyPeers(t,httpMcp,'--route',process.env.HASHISH_ROUTE_FIXTURE);
  const version=n=>writeFileSync(join(root,'generation'),String(n));
  version(1);
  await probe('prepare','',true);
  await held();await probe('pending');
  await probe('sign',secrets[0]);await probe('list-a');
  await held('other');
  await probe('stale');await probe('list-a');
  await probe('mark','',true);await held();
  await probe('recover-a');await probe('list-a');
  await interrupt(async()=>{
    version(2);await held();await probe('deny-sign',secrets[1]);
  });
  version(3);await probe('list-a');
  await interrupt(async()=>{
    await probe('to-b');await held();
    await probe('sign',secrets[1]);await probe('list-b');
  });
  await probe('to-a');await held();
  await probe('sign',secrets[0]);await probe('list-a');
  await probe('commit','',true);await held();
  await probe('recover-b');await held();
  await probe('sign',secrets[1]);await probe('list-b');
  await probe('out');await held();
  for(const [i,peer] of [a,b].entries()){
    assert.ok(peer.connects()>0&&peer.authorizations().every(h=>h==='Bearer '+secrets[i]),'credential isolation');
  }
  finish('processes, 3 crashes, 2 stalled listings, connections');
}
