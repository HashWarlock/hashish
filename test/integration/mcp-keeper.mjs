// Both files and the OS keyring are private to policyPeers. A process
// sees a single generation of the test product at each activation.
import assert from 'node:assert/strict';
import {readFileSync,unlinkSync,writeFileSync} from 'node:fs';
import {join} from 'node:path';
import {policyPeers} from './mcp-probes.mjs';

export async function keptServers(t,httpMcp){
  const {a,b,root,secrets,probe,held,interrupt,finish}=
    await policyPeers(t,httpMcp,'--kept',process.env.HASHISH_KEPT_FIXTURE);
  const path=name=>join(root,name);
  const generation=n=>writeFileSync(path('generation'),String(n));
  const file=(name,files)=>writeFileSync(path(name),JSON.stringify({mcpServers:{files}}));
  const local=fields=>file('mcp.json',fields);
  const admin=fields=>file('admin.json',fields);
  const owner=()=>readFileSync(path('owner'),'utf8');
  const [first,second]=secrets;
  const left={url:a.url},right={url:b.url};
  generation(1);local(left);
  await probe('file-created');
  const life=owner();assert.ok(life);
  await probe('sign',first);await probe('list-a');
  generation(2);admin(right);
  await probe('file-denied');
  generation(3);admin(left);
  await probe('file-unchanged');await probe('list-a');
  generation(4);local(right);
  await probe('file-unchanged');await probe('list-a');
  generation(5);writeFileSync(path('admin.json'),'{"mcpServers":');
  await probe('file-hold');await probe('list-a');
  generation(6);admin({url:b.url,headers:{Authorization:'dummy'}});
  await probe('file-refused');await probe('list-a');
  generation(7);admin({url:'https://unregistered.example/mcp'});
  await probe('file-refused');await probe('list-a');
  // A late list from A cannot enter the catalog after B wins.
  await interrupt(async()=>{
    generation(8);unlinkSync(path('admin.json'));await probe('file-written');
    assert.equal(owner(),life);await held();await probe('sign',second);await probe('list-b');
  });
  generation(9);admin(right);await probe('file-unchanged');await probe('list-b');
  generation(10);admin(left);await probe('file-written');await held();await probe('sign',first);await probe('list-a');
  generation(11);admin({enabled:false,url:b.url,env:{UNUSED:'x'}});
  await probe('file-removed');await held();assert.equal(owner(),'');
  generation(12);unlinkSync(path('admin.json'));
  await probe('file-created');assert.notEqual(owner(),life);await held();
  await probe('sign',second);await probe('list-b');
  generation(13);unlinkSync(path('mcp.json'));
  await probe('file-removed');await held();await probe('file-absent');
  assert.ok(a.authorizations().length>0&&a.authorizations().every(h=>h==='Bearer '+first));
  assert.ok(b.authorizations().length>0&&b.authorizations().every(h=>h==='Bearer '+second));
  finish('processes, 13 generations, 1 stalled listing, connections');
}
