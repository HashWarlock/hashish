import {DatabaseSync} from 'node:sqlite';
import {readFileSync} from 'node:fs';
import test from 'node:test';
import {strict as assert} from 'node:assert';
import {demo} from '../../products/board/build.mjs';
import {createBoard} from '../../products/board/worker.mjs';
const snapshot=demo();
let worker=createBoard(snapshot.page,snapshot.services);
const db=new DatabaseSync(':memory:');
db.exec(readFileSync('products/board/0000_board.sql','utf8'));
const env={DB:{prepare(sql){
 const stmt=db.prepare(sql);
 return {bind(...values){return {
   first:()=>stmt.get(...values),
   run:()=>({meta:stmt.run(...values)})
 }}}
}}};
const host='https://test.invalid';
function request(path,who,body,origin=host){
 const headers=who?{'oai-authenticated-user-id':who}:{};
 if(body){
   headers.origin=origin;headers['content-type']='application/json';headers['content-length']=String(Buffer.byteLength(JSON.stringify(body)))
 }
 return worker.fetch(new Request(host+path,{method:body?'PUT':'GET',headers,body:JSON.stringify(body)}),env)
}
test('two viewers, durable updates and stale version rejection',async()=>{
 assert.equal((await request('/')).status,401);
 const page=await (await request('/','one')).text();
 const snapshots=JSON.parse(page.match(/id="snapshots">(.+?)<\/script>/)[1]);
 const code=page.split('<script>')[1].split('</script>')[0];
 assert.doesNotThrow(()=>new Function(code));
 assert.equal(snapshots.length,2);
 const paths=snapshots.map(run=>'/api/board/'+run.digest.slice(7));
 const initial=await (await request(paths[0],'one')).json();
 assert.equal(initial.order.length,10);assert.equal(initial.revision,0);
 const edit={...initial,reviewed:['orders'],order:initial.order.toReversed()};
 assert.equal((await request(paths[0],'one',edit,'https://not-allowed.invalid')).status,403);
 assert.equal((await request(paths[0],undefined,edit)).status,401);
 assert.equal((await request(paths[0],'one',{...edit,reviewed:['foreign']})).status,400);
 assert.equal((await request(paths[0],'one',edit)).status,200);
 worker=createBoard(snapshot.page,snapshot.services);
 const conflict=await request(paths[0],'two',edit);
 assert.equal(conflict.status,409);
 const current=await (await request(paths[0],'two')).json();
 assert.deepEqual(current,{...edit,revision:1});
 assert.equal((await request(paths[0],'two',{...current,reviewed:['orders','support']})).status,200);
 assert.equal((await (await request(paths[0],'one')).json()).revision,2);
 assert.deepEqual((await (await request(paths[1],'one')).json()).reviewed,[]);
 assert.equal((await request('/api/board/'+'0'.repeat(64),'one')).status,404)
});

test('all eight API forms transform on each fixture stack with five gateway families', async t => {
  const {spawnSync}=await import('node:child_process');
  const {join}=await import('node:path');
  const {tmpdir}=await import('node:os');
  const {mkdtempSync,rmSync,writeFileSync}=await import('node:fs');
  const scratch=mkdtempSync(join(tmpdir(),'hashish-matrix-'));
  t.after(()=>rmSync(scratch,{recursive:true,force:true}));
  const entries=JSON.parse(readFileSync('products/fixtures/ready.json','utf8')).services;
  const apis=new Map(entries.map(s=>[s.api.type,s.api]));
  assert.equal(apis.size,8);
  assert.equal(new Set(entries.map(s=>s.stack)).size,10);
  for(const [gateway,family] of [['kong','api-gateway'],['envoy','reverse-proxy'],
      ['azure-apim','managed'],['istio','service-mesh'],['none','none']]) {
    const services=entries.flatMap(s=>Array.from(apis.values(),api=>({
      ...s,id:s.stack+'-'+api.type,api,gateway:{type:gateway,tls:true,public:gateway!=='none'}
    })));
    const file=join(scratch,'input.json');
    writeFileSync(file,JSON.stringify({version:1,services}));
    const run=spawnSync(process.platform==='win32'?'bin/hashish.exe':'bin/hashish',
      ['pipeline','run',file,'--root',scratch],{encoding:'utf8',maxBuffer:4*1024*1024});
    assert.equal(run.status,0,run.stderr);
    const report=JSON.parse(run.stdout);
    assert.equal(report.delivery.summary.ready,80);
    for(const service of report.delivery.services) {
      const results=Object.fromEntries(service.stages.map(s=>[s.id,s.result]));
      assert.equal(results.gateway.family,family);
      assert.equal(results.gateway.protocol,results.api.protocol);
      assert.equal(results.backend.stack,service.stack);
      assert.equal(service.id,service.stack+'-'+results.api.type);
    }
  }
});
