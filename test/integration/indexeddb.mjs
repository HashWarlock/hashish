import assert from 'node:assert/strict';
import {mkdtempDisposableSync,readFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import test from 'node:test';
import {chromium} from 'playwright';

const home='http://127.0.0.1:31337/';
const file=path=>readFileSync(new URL('../../'+path,import.meta.url),'utf8');
const assets=new Map([
  ['',['text/html','<!doctype html><script src="/indexeddb.js"></script>']],
  ['indexeddb.js',['text/javascript',file('hashish/internal/canvas/indexeddb.js')]],
]);
for (const [name,mime] of [['index.html','text/html'],['demo.js','text/javascript'],['demo.css','text/css']])
  assets.set(name,[mime,file('examples/vroom/indexeddb/'+name)]);
const policy="default-src 'none'; script-src 'self' 'wasm-unsafe-eval'; style-src 'self'";

// Only test data in an isolated browser context. Intercept every request.
async function storageTest(t) {
  const browser=await chromium.launch({executablePath:process.env.CHROMIUM_PATH});
  const context=await browser.newContext({serviceWorkers:'block'});
  const errors=[];
  t.after(async()=>{
    await context.close();
    await browser.close();
    assert.deepEqual(errors,[]);
  });
  return localAssets(context,errors);
}

async function localAssets(context,errors) {
  await context.route('**/*',route=>{
    const url=route.request().url();
    const asset=url.startsWith(home)&&assets.get(url.slice(home.length));
    if (!asset) {errors.push(url);return route.abort();}
    const [contentType,body]=asset;
    return route.fulfill({contentType,body,headers:{'Content-Security-Policy':policy}});
  });
  return async (path='')=>{
    const page=await context.newPage();
    page.on('pageerror',e=>errors.push(e.message));
    await page.goto(home+path);
    return page;
  };
}

test('reload restores committed state, rejects new work after close and drains pending writes',async t=>{
  const tab=await storageTest(t);
  const page=await tab();
  assert.deepEqual(await page.evaluate(async()=>{
    const db=await VroomIndexedDb.open('restart');
    const note={id:await db.mintId(),kind:'note',conversationId:1,data:{title:'Original'}};
    const batches=[[{type:'conversation',value:{id:1}}],[{type:'entry',value:note}]];
    const seen=[];
    const writing=db.commit(batches,(i,n)=>seen.push([i,n]));
    note.data.title='Changed';
    batches.length=0;
    await db.close();
    await db.close();
    const result=await writing;
    const closed=await db.mintId().then(()=>false,e=>e.message.includes('closed'));
    return {seen,result,closed};
  }),{seen:[[0,1],[1,2]],result:{kind:'stored',stored:2},closed:true});
  await page.close();
  const fresh=await tab();
  assert.deepEqual(await fresh.evaluate(async()=>{
    const db=await VroomIndexedDb.open('restart');
    const {entry,commitSeq}=await db.entry(1,2);
    return [entry.data.title,commitSeq,await db.mintId()];
  }),['Original',2,3]);
});

test('two tabs serialize ID allocation, competing claims and a subsequent read',async t=>{
  const tab=await storageTest(t);
  const pages=await Promise.all([tab(),tab()]);
  const ids=await Promise.all(pages.map(page=>page.evaluate(async()=>{
    window.db=await VroomIndexedDb.open('concurrent');
    return Promise.all(Array.from({length:16},()=>db.mintId()));
  })));
  assert.deepEqual(ids.flat().sort((a,b)=>a-b),Array.from({length:32},(_,i)=>2+i));
  const outcomes=await Promise.all(pages.map((page,writer)=>page.evaluate(async writer=>{
    const receipts=[];
    const result=await db.commit([[{type:'conversation',value:{id:1,writer}}]],(i,s)=>receipts.push(s));
    return [result.kind,receipts];
  },writer)));
  assert.deepEqual(outcomes.slice().sort(),[['refused',[]],['stored',[1]]]);
  const winner=outcomes.findIndex(([kind])=>kind==='stored');
  for (const page of pages) assert.equal(await page.evaluate(async()=>(await db.conversation(1)).writer),winner);
});

test('an asynchronous abort rolls back the whole transaction including counters and receipts',async t=>{
  const tab=await storageTest(t);
  const page=await tab();
  const result=await page.evaluate(async()=>{
    const db=await VroomIndexedDb.open('abort');
    const receipts=[],receive=(i,s)=>receipts.push([i,s]);
    const root={type:'conversation',value:{id:1}};
    const entry={type:'entry',value:{id:50,conversationId:1,kind:'note'}};
    const original=IDBObjectStore.prototype.add;
    let injected=false,rejected=false;
    IDBObjectStore.prototype.add=function(...args) {
      const r=original.apply(this,args);
      if (this.name==='entries') r.addEventListener('success',()=>{
        injected=true;
        this.transaction.abort();
      });
      return r;
    };
    try {await db.commit([[root],[entry]],receive);}
    catch {rejected=true;}
    finally {IDBObjectStore.prototype.add=original;}
    await db.close();
    const next=await VroomIndexedDb.open('abort');
    const empty=!(await next.conversation(1))&&!(await next.entry(50));
    const id=await next.mintId();
    // A refused batch stops the call before a later unclonable input.
    const prefix=await next.commit([[root],[root],[{fn:()=>{}}]],receive);
    return {injected,rejected,empty,id,receipts,prefix:prefix.kind};
  });
  assert.deepEqual(result,{injected:true,rejected:true,empty:true,id:2,receipts:[[0,1]],prefix:'refused'});
});

test('unsafe revision paths, cyclic ancestry and corrupt metadata fail closed',async t=>{
  const tab=await storageTest(t);
  const page=await tab();
  const result=await page.evaluate(async()=>{
    const db=await VroomIndexedDb.open('invalid');
    const conversation=(id,parent)=>({type:'conversation',value:{id,parent:{conversationId:parent,at:4}}});
    const record={id:3,kind:'note',history:'rewindable',scope:{kind:'conversation',conversationId:1},fork:'asOf'};
    const write=ops=>db.commit([[{type:'document.change',id:3,content:{kind:'delta',version:1,ops}}]],()=>{});
    await db.commit([[conversation(1,2),conversation(2,1),
      {type:'document.create',record,content:{kind:'base',version:1,value:{items:[0,1]}}}]],()=>{});
    const cycle=await db.scanEntries({conversationId:1},10).then(()=>false,e=>e.name==='StorageRequestError');
    const refusals=[];
    for (const path of [['__proto__','flag'],['constructor','prototype','flag'],['items',-1]])
      refusals.push((await write([['s',path,true]])).kind);
    refusals.push((await write([['m',['items'],[0,0]]])).kind);
    const unchanged=(await db.document(3,'current')).deltasSinceBase===0&&({}).flag===undefined;
    await db.close();
    await new Promise((resolve,reject)=>{
      const req=indexedDB.open('invalid');
      req.onerror=()=>reject(req.error);
      req.onsuccess=()=>{
        const tx=req.result.transaction('meta','readwrite');
        tx.objectStore('meta').put({key:'state',nextId:1,nextSeq:0});
        tx.oncomplete=()=>{req.result.close();resolve();};
        tx.onabort=()=>reject(tx.error);
      };
    });
    const corrupt=await VroomIndexedDb.open('invalid').then(()=>false,e=>e.message.includes('metadata'));
    return {cycle,refusals,unchanged,corrupt};
  });
  assert.deepEqual(result,{cycle:true,refusals:Array(4).fill('refused'),unchanged:true,corrupt:true});
});

test('the release journal persists sample decisions across reload and clears only its own demo',async t=>{
  const tab=await storageTest(t);
  const page=await tab('index.html');
  await page.getByText('No saved decisions').waitFor();
  const text='Approve <b>release</b> after review';
  await page.getByLabel('Release decision').fill(text);
  await page.getByRole('button',{name:'Save decision'}).click();
  await page.getByText('Saved at sequence 2',{exact:false}).waitFor();
  await page.getByRole('button',{name:'Reload'}).click();
  await page.getByText('Restored',{exact:false}).waitFor();
  assert.equal(await page.locator('li').count(),1);
  assert.equal(await page.locator('li b').count(),0);
  assert.equal(await page.locator('li').textContent(),'Decision 1'+text);
  await page.evaluate(async()=>{
    const db=await VroomIndexedDb.open('unrelated');
    await db.mintId();
    await db.close();
  });
  page.once('dialog',d=>d.accept());
  await page.getByRole('button',{name:'Clear demo data'}).click();
  await page.getByText('No saved decisions').waitFor();
  assert.equal(await page.locator('li').count(),0);
  assert.equal(await page.evaluate(async()=>(await VroomIndexedDb.open('unrelated')).mintId()),3);
});

test('a new Chromium process restores a decision from the same disposable profile',async()=>{
  const profile=mkdtempDisposableSync(join(tmpdir(),'vroom-idb-'));
  const errors=[];
  const decision='Restrict rollout to the pilot group';
  try {
    for (const restart of [false,true]) {
      const context=await chromium.launchPersistentContext(profile.path,{
        executablePath:process.env.CHROMIUM_PATH,serviceWorkers:'block',
      });
      try {
        const tab=await localAssets(context,errors);
        const page=await tab('index.html');
        if (!restart) {
          await page.getByText('No saved decisions').waitFor();
          await page.getByLabel('Release decision').fill(decision);
          await page.getByRole('button',{name:'Save decision'}).click();
          await page.getByText('Saved at sequence 2',{exact:false}).waitFor();
        } else {
          await page.getByText('Restored',{exact:false}).waitFor();
          assert.equal(await page.locator('li').textContent(),'Decision 1'+decision);
          await page.getByLabel('Release decision').fill('Expand the pilot');
          await page.getByRole('button',{name:'Save decision'}).click();
          await page.getByText('Saved at sequence 3',{exact:false}).waitFor();
          assert.deepEqual(await page.locator('li').allTextContents(),
            ['Decision 2Expand the pilot','Decision 1'+decision]);
        }
      } finally {await context.close();}
    }
  } finally {profile.remove();}
  assert.deepEqual(errors,[]);
});

if (process.env.HASHISH_INDEXEDDB_BENCH==='1') {
  test('time one-entry commits, ten-entry scans and reopen plus point reads',async t=>{
    const tab=await storageTest(t);
    const page=await tab();
    const samples=await page.evaluate(async()=>{
      const data=[];
      const receive=()=>{};
      let db=await VroomIndexedDb.open('measure');
      await db.commit([[{type:'conversation',value:{id:1}}]],receive);
      for (let i=0;i<110;i++) {
        const value={id:i+2,conversationId:1,kind:'note',data:{text:'v'.repeat(256)}};
        const start=performance.now();
        const result=await db.commit([[{type:'entry',value}]],receive);
        const written=performance.now();
        const {items}=await db.scanEntries({conversationId:1},10);
        const scanned=performance.now();
        await db.close();
        const closed=performance.now();
        db=await VroomIndexedDb.open('measure');
        const row=await db.entry(1,value.id);
        const read=performance.now();
        if (row.commitSeq!==i+2||row.entry.data.text!==value.data.text||result.stored!==1||
            items.length!==Math.min(i+1,10)||items[0].id!==value.id) throw Error('Benchmark data mismatch');
        if (i>=10) data.push([written-start,scanned-written,read-closed].map(n=>Math.round(n*1000)/1000));
      }
      await db.close();
      return data;
    });
    assert.equal(samples.length,100);
    console.log('Chromium',page.context().browser().version());
    console.log('Timing samples in ms',JSON.stringify(samples));
    ['commit','scan','reopen + read'].forEach((name,i)=>{
      const sorted=samples.map(row=>row[i]).sort((a,b)=>a-b);
      console.log(name,'median',sorted[49],'p95',sorted[94],'max',sorted[99],'ms');
    });
  });
}
