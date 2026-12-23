import {DatabaseSync} from 'node:sqlite';
import {spawnSync} from 'node:child_process';
import {mkdtempSync,readFileSync,rmSync,writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {pathToFileURL} from 'node:url';
import test from 'node:test';
import {strict as assert} from 'node:assert';
import {dashboardFor,demo} from '../../products/board/build.mjs';
import {createBoard} from '../../products/board/worker.mjs';
const snapshot=demo();
const createWorker=()=>createBoard(snapshot.page,snapshot.services,snapshot.dashboard);
const worker=createWorker();
const db=new DatabaseSync(':memory:');
db.exec(readFileSync('products/board/0000_board.sql','utf8'));
db.exec(readFileSync('products/board/0001_dashboard.sql','utf8'));
db.exec(readFileSync('products/board/0002_system_theme.sql','utf8'));
const env={DB:{prepare(sql){
 const stmt=db.prepare(sql);
 return {bind(...values){return {
   first:()=>stmt.get(...values),
   run:()=>({meta:stmt.run(...values)})
 }}}
}}};
const host='https://test.invalid';
function request(path,who,body,origin=host,handler=worker){
 const headers=who?{'oai-authenticated-user-id':who}:{};
 if(body!==undefined){
   headers.origin=origin;headers['content-type']='application/json';headers['content-length']=String(Buffer.byteLength(JSON.stringify(body)))
 }
 return handler.fetch(new Request(host+path,{method:body===undefined?'GET':'PUT',headers,body:JSON.stringify(body)}),env)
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
 const classic=createBoard(snapshot.page,snapshot.services);
 const conflict=await request(paths[0],'two',edit,host,classic);
 assert.equal(conflict.status,409);
 assert.equal((await request('/dashboard','two',undefined,host,classic)).status,404);
 assert.equal((await request('/api/dashboard','two',undefined,host,classic)).status,404);
 const current=await (await request(paths[0],'two')).json();
 assert.deepEqual(current,{...edit,revision:1});
 assert.equal((await request(paths[0],'two',{...current,reviewed:['orders','support']})).status,200);
 assert.equal((await (await request(paths[0],'one')).json()).revision,2);
 assert.deepEqual((await (await request(paths[1],'one')).json()).reviewed,[]);
 assert.equal((await request('/api/board/'+'0'.repeat(64),'one')).status,404)
});

const layoutPath='/api/dashboard';
const emptyLayout={revision:0,theme:'paper',tiles:[]};
const layout={
  revision:0,theme:'midnight',
  tiles:[
    {id:'product:system-inventory',size:'large'},
    {id:'metric:quality',size:'small'},
    {id:'service:orders',size:'wide'}
  ]
};

test('private dashboard assets package exactly the V demo runs and selectable tiles',async()=>{
  const {dashboard}=snapshot;
  const snapshots=JSON.parse(snapshot.page.match(/id="snapshots">(.+?)<\/script>/)[1]);
  assert.deepEqual(dashboard.ids,[
    'product:system-inventory','product:delivery-pipeline','metric:apis','metric:gateways',
    'metric:quality','metric:security',...snapshots[0].delivery.services.map(s=>'service:'+s.id)
  ]);
  assert.equal(new Set(dashboard.ids).size,16);
  for(const [route,value,type] of [
    ['/dashboard',dashboard.page,'text/html'],['/dashboard.js',dashboard.js,'text/javascript'],
    ['/dashboard.css',dashboard.css,'text/css'],['/demo.js',dashboard.demo,'text/javascript']
  ]) {
    assert.equal((await request(route)).status,401);
    const response=await request(route,'viewer');
    assert.equal(response.status,200);
    assert.equal(response.headers.get('cache-control'),'private, no-store');
    assert.equal(response.headers.get('content-type'),type+'; charset=utf-8');
    assert.equal(await response.text(),value);
    assert.ok(value.length>0);
  }
  assert.ok(!dashboard.page.includes('%%HASHISH_DATA%%'));
  assert.deepEqual(JSON.parse(dashboard.page.match(/id="reports">(.+?)<\/script>/)[1]),snapshots);
  for(const script of [dashboard.js,dashboard.demo])assert.doesNotThrow(()=>new Function(script));
  const marker='</script><div>outside snapshots</div>$&';
  const generated=dashboardFor([{...snapshots[0],marker}]);
  assert.ok(!generated.page.includes(marker));
  assert.ok(generated.page.includes('\\u003c/script\\u003e'));
});

test('standalone Worker bundle includes the dashboard and fails closed without storage',async t=>{
  const scratch=mkdtempSync(join(tmpdir(),'hashish-bundle-'));
  t.after(()=>rmSync(scratch,{recursive:true,force:true}));
  const file=join(scratch,'worker.mjs');
  const built=spawnSync(process.execPath,['products/board/build.mjs',file],{encoding:'utf8'});
  assert.equal(built.status,0,built.stderr);
  const {default:packaged}=await import(pathToFileURL(file).href);
  const headers={'oai-authenticated-user-id':'bundle-viewer'};
  for(const path of ['/','/dashboard','/dashboard.js','/demo.js','/dashboard.css']) {
    assert.equal((await packaged.fetch(new Request(host+path,{headers}),{})).status,200);
  }
  const api=new Request(host+layoutPath,{headers});
  assert.deepEqual(await (await packaged.fetch(api,env)).json(),emptyLayout);
  const failure=await packaged.fetch(api,{DB:{prepare(){throw Error('private database details')}}});
  assert.equal(failure.status,503);
  assert.doesNotMatch(await failure.text(),/private database details/);
});

test('dashboard is private to the signed-in viewer, persistent and revision checked',async()=>{
  assert.equal((await request(layoutPath)).status,401);
  assert.equal((await request(layoutPath,undefined,layout)).status,401);
  const read=async who=>(await request(layoutPath,who,undefined,host,createWorker())).json();
  assert.deepEqual(await read('alice'),emptyLayout);
  const alice=await request(layoutPath,'alice',layout);
  assert.equal(alice.status,200);
  const rev1={...layout,revision:1};
  assert.deepEqual(await alice.json(),rev1);
  assert.deepEqual(await read('alice'),rev1);
  assert.deepEqual(await read('bob'),emptyLayout);
  const other={...layout,theme:'grove',tiles:layout.tiles.toReversed()};
  const stale=await request(layoutPath,'alice',other);
  assert.equal(stale.status,409);
  assert.deepEqual(await stale.json(),rev1);
  assert.equal((await request(layoutPath+'?viewer=alice','bob',other)).status,200);
  assert.deepEqual(await read('bob'),{...other,revision:1});
  assert.deepEqual(await read('alice'),rev1);
  // Both tabs have revision 1. Only one may advance it, and the other gets the winner.
  const attempts=await Promise.all(['paper','grove'].map(theme=>request(layoutPath,'alice',{...rev1,theme})));
  assert.deepEqual(attempts.map(r=>r.status).sort(),[200,409]);
  const winner=await attempts.find(r=>r.status===200).json();
  assert.equal(winner.revision,2);
  assert.deepEqual(await attempts.find(r=>r.status===409).json(),winner);
  assert.deepEqual(await read('alice'),winner);
  assert.deepEqual(await read('bob'),{...other,revision:1});
  assert.equal(db.prepare('SELECT count(*) AS n FROM dashboard_state WHERE viewer IN (?,?)').get('alice','bob').n,0);
});

test('dashboard accepts only complete layouts from the same origin, capped at 48 known tiles',async()=>{
  const tile=layout.tiles[0];
  const who='bad-layouts';
  assert.equal((await request(layoutPath,who,layout,'https://other.invalid')).status,403);
  for(const value of [
    null,emptyLayout,{},[],{...layout,viewer:'alice'},{...layout,theme:'black'},
    ...[-1,1.5,'1',null,true,2147483647].map(revision=>({...layout,revision})),
    ...[null,{},[null],[tile,tile],[{...tile,size:'giant'}],[{...tile,id:'service:foreign'}],
      [{...tile,description:'ignored'}],[{id:tile.id}]].map(tiles=>({...layout,tiles}))
  ])assert.equal((await request(layoutPath,who,value)).status,400);
  const headers={'oai-authenticated-user-id':who,origin:host};
  const send=init=>worker.fetch(new Request(host+layoutPath,{headers,...init}),env);
  assert.equal((await send({method:'PUT',body:JSON.stringify(layout)})).status,403);
  assert.equal((await send({method:'DELETE'})).status,405);
  assert.deepEqual(await (await request(layoutPath,who)).json(),emptyLayout);
  const ids=Array.from({length:49},(_,i)=>'service:service-'+i);
  const large=createBoard(snapshot.page,snapshot.services,{...snapshot.dashboard,ids});
  const put=n=>request(layoutPath,'many',{...layout,tiles:ids.slice(0,n).map(id=>({id,size:'small'}))},host,large);
  assert.equal((await put(49)).status,400);
  assert.equal((await put(48)).status,200);
});

test('both APIs limit actual streamed bytes and accept chunked JSON without Content-Length',async()=>{
  const who='streamed';
  const boardPath='/api/board/'+Object.keys(snapshot.services)[1];
  const initial=await (await request(boardPath,who)).json();
  for(const [path,edit,limit] of [[boardPath,{...initial,reviewed:['orders']},4096],[layoutPath,layout,8192]]) {
    const stream=(chunks,length)=>{
      const headers={'oai-authenticated-user-id':who,origin:host,'content-type':'application/json; charset=utf-8'};
      if(length!==undefined)headers['content-length']=String(length);
      const body=new ReadableStream({start(controller){
        for(const chunk of chunks)controller.enqueue(Buffer.from(chunk));
        controller.close();
      }});
      const req=new Request(host+path,{method:'PUT',headers,body,duplex:'half'});
      if(length===undefined)assert.equal(req.headers.has('content-length'),false);
      return worker.fetch(req,env);
    };
    const padded=JSON.stringify(edit).padEnd(limit);
    assert.equal((await stream([padded,' '])).status,413);
    assert.equal((await stream([padded,' '],1)).status,413);
    assert.equal((await stream([padded],limit+1)).status,413);
    assert.equal((await stream([padded],limit-1)).status,400);
    assert.equal((await stream([Buffer.from([255])])).status,400);
    assert.equal((await stream(['{'])).status,400);
    assert.equal((await stream([])).status,400);
    const accepted=await stream([padded.slice(0,11),padded.slice(11)]);
    assert.equal(accepted.status,200);
    assert.deepEqual(await accepted.json(),{...edit,revision:1});
  }
});

test('all eight API forms transform on each fixture stack with five gateway families', async t => {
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

test('split layouts persist only complete, bounded pane trees', async()=>{
  const who='split-viewer';
  const rows=panes=>panes.map((pane,i)=>({id:snapshot.dashboard.ids[i],size:'small',pane}));
  for (const panes of [
    ['x50a'],['x50a','x50a'],['x50a','x55b'],['x50a','y50b'],['x50a','x50b','x50bx50a'],
    ['x50a','x50b',undefined],['x50a','x50b\n'],['x05a','x05b'],['x51a','x51b'],
    ['x50a','x50by50a'],['x50a','x50by50b'],['x50a','x50b'.repeat(13)],['z50a','z50b']
  ]) assert.equal((await request(layoutPath,who,{...layout,tiles:rows(panes)})).status,400);
  const split={...layout,tiles:rows(['x50a','x50by35a','x50by35b'])};
  assert.equal((await request(layoutPath,who,split)).status,200);
  assert.deepEqual(await (await request(layoutPath,who)).json(),{...split,revision:1});
  assert.equal((await request(layoutPath,who,{...layout,revision:1,tiles:rows([''])})).status,200);
});

test('the system theme migration preserves fixed palettes and rejects inconsistent settings',async()=>{
  const source=new DatabaseSync(':memory:');
  try {
    source.exec(readFileSync('products/board/0001_dashboard.sql','utf8'));
    const viewer='a'.repeat(64);
    const tiles=JSON.stringify(layout.tiles);
    source.prepare('INSERT INTO dashboard_state VALUES(?,42,?,?)').run(viewer,'midnight',tiles);
    source.exec(readFileSync('products/board/0002_system_theme.sql','utf8'));
    assert.deepEqual({...source.prepare('SELECT * FROM dashboard_state').get()},
      {viewer,revision:42,theme:'midnight',tiles,follow_system:0});
    assert.throws(()=>source.exec('UPDATE dashboard_state SET follow_system=1'),/CHECK/);
  } finally {source.close()}
  const who='auto';
  for(const [revision,theme] of ['system-grove','system','midnight'].entries()){
    const res=await request(layoutPath,who,{...layout,revision,theme});
    assert.equal(res.status,200);
    const saved=await request(layoutPath,who,undefined,host,createWorker());
    assert.deepEqual(await saved.json(),{...layout,revision:revision+1,theme});
  }
  assert.equal((await request(layoutPath,who,{...layout,revision:3,theme:'system-midnight'})).status,400);
});
