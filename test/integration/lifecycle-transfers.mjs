import assert from 'node:assert/strict';
import test from 'node:test';

const picked = (name,content) => ({name,mimeType:'text/plain',buffer:Buffer.from(content)});
const selectors = page => ({
  field:name => page.locator('#lifecycle-' + name),
  cards:page.locator('.file-transfer'),
  notice:page.locator('.file-notice'),
});
const action = (card,name) => card.getByRole('button',{name,exact:true});
const writes = requests => requests.filter(r => r.tool === 'vroom.write').map(r => r.args);
const wait = (page,text) => page.locator('.file-notice').filter({hasText:text}).waitFor();

export function registerFileTransfers(openFileRoom,origin) {
  test('lifecycle upload keeps pick order, requires consent and reconciles a lost receipt',async t => {
    const {page,requests,files,room} = await openFileRoom(t);
    const {cards,field} = selectors(page);
    await field('files').click();
    const selection = page.waitForEvent('filechooser');
    await field('upload').click();
    await (await selection).setFiles([picked('Plan.MD','A 🌍\r\n'),picked('plan.md','Lost response')]);
    assert.equal(await cards.count(),2);
    assert.equal(await cards.first().locator('input').inputValue(),'plan.md');
    assert.ok(await action(cards.last(),'Upload').isDisabled());
    assert.deepEqual(writes(requests),[]);
    await action(cards.first(),'Upload').click();
    await wait(page,'Uploaded plan/plan.md.');
    assert.equal(files.get('plan/plan.md').content,'A 🌍\r\n');
    assert.equal(await cards.count(),1);
    assert.equal(writes(requests).length,1);
    await action(cards,'Replace').click();
    await cards.waitFor({state:'detached'});
    await wait(page,'Uploaded plan/plan.md.');
    assert.equal(await field('content').inputValue(),'Lost response');
    assert.deepEqual(writes(requests).map(w => [w.path,w.action,w.revision]),
      [['plan/plan.md','put_file',1],['plan/plan.md','put_file',2]]);
    assert.equal(room.revision,3);
    assert.notEqual(...writes(requests).map(w => w.requestId));
  });

  test('lifecycle upload drops onto a stage, protects drafts and blocks invalid or secret content',async t => {
    const {page,requests,files} = await openFileRoom(t);
    const {cards,field} = selectors(page);
    await field('files').click();
    await field('new').click();
    await field('content').fill('Unfinished draft');
    await field('picker').setInputFiles(picked('outcome.md','New'));
    await cards.first().getByText(/discard the draft/).waitFor();
    assert.ok(await action(cards.first(),'Upload').isDisabled());
    await field('stage-design').evaluate(target => {
      const dataTransfer=new DataTransfer();
      dataTransfer.items.add(new File(['{"valid":true}'],'aux.json'));
      target.dispatchEvent(new DragEvent('drop',{dataTransfer,bubbles:true,cancelable:true}));
    });
    const next = cards.nth(1);
    assert.ok(await action(next,'Upload').isDisabled());
    await next.locator('input').fill('rules.json');
    await action(next,'Upload').click();
    await wait(page,'Uploaded design/rules.json.');
    assert.equal(files.get('design/rules.json').content,'{"valid":true}');
    await action(cards,'Cancel').click();
    await field('stage-plan').click();
    await page.locator('.lifecycle-file[data-path="new:plan"]').click();
    assert.equal(await field('content').inputValue(),'Unfinished draft');
    const invalid = [picked('bad.json','{'),picked('empty.md','    '),picked('host.txt','http://localhost:8080/#private'),
      picked('binary.md',[0xfe,0xff]),picked('zero.md',[0x41,0,0x42])];
    await field('picker').setInputFiles(invalid);
    for (const [i,message] of [/valid JSON/,/Enter file content/,/private session/,/UTF-8/,/UTF-8/].entries()) {
      await action(cards.nth(i),'Upload').click();
      await cards.nth(i).getByText(message).waitFor();
    }
    await field('picker').setInputFiles(picked('big.txt','é'.repeat(2049)));
    assert.ok(await action(cards.last(),'Upload').isDisabled());
    await field('picker').setInputFiles(Array.from({length:11},(_,i)=>picked('n'+i+'.txt','a')));
    await wait(page,'up to 16');
    assert.equal(await cards.count(),6);
    assert.equal(writes(requests).length,1);
  });

  test('lifecycle upload cancels a delayed read on dismiss, close or revocation',async t => {
    const {page,requests,product} = await openFileRoom(t);
    const {cards,field} = selectors(page);
    await field('files').click();
    await page.evaluate(() => {
      const original=File.prototype.arrayBuffer;
      File.prototype.arrayBuffer=async function() {
        const bytes=await original.call(this);
        return new Promise(resolve=>{ window.finishRead=()=>{ delete window.finishRead; resolve(bytes) } });
      };
    });
    for (const way of ['dismiss','close','revoke']) {
      await field('picker').setInputFiles(picked('local.md','Local only'));
      await action(cards,'Upload').click();
      await page.waitForFunction(()=>Boolean(window.finishRead));
      if (way === 'dismiss') await action(cards,'Cancel').click();
      if (way === 'close') { await field('back').click(); await field('files').click() }
      if (way === 'revoke') {
        product.permissions=product.permissions.filter(x=>x!=='vroom.write');
        await page.locator('#refresh').click();
        await field('files').click();
        await field('stage-plan').waitFor();
        assert.equal(await field('upload').count(),0);
      }
      await cards.waitFor({state:'detached'});
      await page.evaluate(()=>window.finishRead());
      assert.deepEqual(writes(requests),[]);
    }
  });

  test('lifecycle upload reuses one request on retry and rejects a competing commit with identical bytes',async t => {
    const {page,requests,room,commit} = await openFileRoom(t);
    const {cards,field} = selectors(page);
    await field('files').click();
    const attempts = [];
    await page.route(origin + '/api',async route => {
      const {tool,args} = route.request().postDataJSON();
      if (tool !== 'vroom.write' || args.action !== 'put_file') return route.fallback();
      attempts.push(args);
      if (attempts.length === 1) return route.abort();
      if (attempts.length === 3) {
        commit({...args,requestId:'00000000-0000-4000-8000-000000000001'});
        return route.abort();
      }
      return route.fallback();
    });
    await field('picker').setInputFiles(picked('first.txt','test'));
    await action(cards,'Upload').click();
    await action(cards,'Retry').click();
    await wait(page,'Uploaded plan/first.txt.');
    assert.deepEqual(attempts[0],attempts[1]);
    await field('picker').setInputFiles(picked('second.txt','collision'));
    await action(cards,'Upload').click();
    await cards.getByText(/The Vroom changed/).waitFor();
    assert.ok(await action(cards,'Replace').isEnabled());
    assert.equal(room.revision,3);
    assert.equal(writes(requests).length,1);
    assert.equal(attempts.length,3);
  });

  test('lifecycle upload rechecks a draft and a newer revision after a delayed file read',async t => {
    const {page,requests,commit} = await openFileRoom(t);
    const {cards,field} = selectors(page);
    commit({action:'put_file',path:'plan/team.txt',content:'Original'});
    await page.locator('#refresh').click();
    await field('files').click();
    await field('content').waitFor();
    await page.evaluate(() => {
      const original=File.prototype.arrayBuffer;
      File.prototype.arrayBuffer=async function() {
        const bytes=await original.call(this);
        return new Promise(resolve=>{ window.releaseFile=()=>{ delete window.releaseFile; resolve(bytes) } });
      };
    });
    await field('picker').setInputFiles(picked('team.txt','Replacement'));
    await action(cards,'Replace').click();
    await page.waitForFunction(()=>Boolean(window.releaseFile));
    await field('content').fill('My own revision');
    await page.evaluate(()=>window.releaseFile());
    await cards.getByText(/discard the draft/).waitFor();
    assert.deepEqual(writes(requests),[]);
    await page.getByRole('button',{name:'Discard draft'}).click();
    await action(cards,'Replace').click();
    await page.waitForFunction(()=>Boolean(window.releaseFile));
    commit({action:'put_file',path:'plan/team.txt',content:'From teammate'});
    await page.locator('#refresh').click();
    await page.waitForFunction(()=>document.querySelector('#lifecycle-content')?.value==='From teammate');
    await page.evaluate(()=>window.releaseFile());
    await cards.getByText(/Replace it for all/).waitFor();
    assert.deepEqual(writes(requests),[]);
    await action(cards,'Cancel').click();
    assert.equal(await field('content').inputValue(),'From teammate');
  });

  test('lifecycle upload verifies the digest even with a matching receipt and protects the final slot',async t => {
    const {page,requests,files,commit} = await openFileRoom(t);
    const {cards,field} = selectors(page);
    for (let i=0;i<63;i++) commit({action:'put_file',path:'plan/doc-'+i+'.txt',content:'test'});
    await page.locator('#refresh').click();
    await field('files').click();
    await page.route(origin + '/api',async route => {
      const {tool,args} = route.request().postDataJSON();
      if (tool !== 'vroom.write' || args.action !== 'put_file') return route.fallback();
      commit({...args,content:'wrong'});
      return route.fulfill({json:{...args,revision:args.revision+1,product:'dispatch'}});
    });
    await field('picker').setInputFiles([picked('last.txt','right'),picked('extra.md','too many')]);
    await action(cards.first(),'Upload').click();
    await cards.first().getByText(/Review the current file/).waitFor();
    assert.equal(files.get('plan/last.txt').content,'wrong');
    assert.ok(await action(cards.first(),'Replace').isEnabled());
    assert.ok(await action(cards.last(),'Upload').isDisabled());
    await cards.last().getByText(/64 files/).waitFor();
    assert.equal(files.size,64);
    assert.equal(writes(requests).length,0);
  });

  test('lifecycle upload on a narrow phone fits a 4 KiB file and discards the queue on archive',async t => {
    const {page,room,add,files} = await openFileRoom(t,true);
    const {cards,field} = selectors(page);
    await field('files').click();
    await field('picker').setInputFiles(picked('a'.repeat(102)+'.txt','é'.repeat(2048)));
    await cards.locator('input').fill('limit.txt');
    assert.ok(await page.locator('.lifecycle-panel').evaluate(e => e.scrollWidth <= e.clientWidth + 1));
    await action(cards,'Upload').tap();
    await wait(page,'Uploaded plan/limit.txt.');
    assert.equal(files.get('plan/limit.txt').bytes,4096);
    await field('picker').setInputFiles(picked('local.txt','unpublished'));
    add(room,{action:'archive'});
    await page.locator('#refresh').click();
    await page.locator('.lifecycle .muted').filter({hasText:'Archived'}).waitFor();
    assert.equal(await cards.count(),0);
    assert.equal(await field('upload').count(),0);
    assert.equal(files.size,1);
  });
}

// Exercise the compiled writer and SQLite history, including a response
// that disappears after commit. Never log URLs, request bodies or keys.
export async function checkSignedInTransfers(page,id,post,{ benchmark = true } = {}) {
  await page.setViewportSize({width:1440,height:920});
  const {field,cards} = selectors(page);
  await field('files').click();
  const before = await post('vroom.read',{id});
  const path = 'plan/coverage.md';
  const text = 'Applies to weekend dispatch 📦\r\n';
  await field('stage-plan').click();
  let attempts = 0, request, receipt;
  const lose = async route => {
    const {tool,args} = route.request().postDataJSON();
    if (tool !== 'vroom.write' || args.path !== path) return route.fallback();
    attempts++;
    const answer = await route.fetch();
    assert.equal(answer.status(),200);
    request = args;
    receipt = await answer.json();
    await route.abort();
  };
  await page.route('**/api',lose);
  try {
    await field('picker').setInputFiles(picked('coverage.md',text));
    await action(cards,'Upload').click();
    await wait(page,'Uploaded ' + path + '.');
  } finally { await page.unroute('**/api',lose) }
  assert.equal(attempts,1);
  const revision = before.revision + 1;
  assert.equal((await post('vroom.read',{id})).revision,revision);
  assert.equal((await post('vroom.read',{id,path,revision})).content,text);
  const replacement = '# Coverage\nWeekend support';
  await field('picker').setInputFiles(picked('coverage.md',replacement));
  await action(cards,'Replace').click();
  await cards.waitFor({state:'detached'});
  assert.equal(await field('content').inputValue(),replacement);
  const room = await post('vroom.read',{id});
  assert.equal(room.revision,revision+1);
  assert.equal((await post('vroom.read',{id,path,revision})).content,text);
  assert.equal((await post('vroom.read',{id,path,revision:room.revision})).content,replacement);
  assert.deepEqual(room.entries.slice(-2).map(row=>[row.path,row.action,Object.hasOwn(row,'content')]),
    [[path,'put_file',false],[path,'put_file',false]]);
  console.log('Signed-in lifecycle upload, lost receipt, explicit replacement and prior revision passed');
  if (benchmark && process.env.HASHISH_LIFECYCLE_BENCH === '1') await measureTransfers(page,id,post,room.revision);
  return { request, receipt, replacement };
}

// Use the page clock for both endpoints. Stop only once the confirmed
// revision has rendered the expected body. Exclude file-picker automation.
async function measureTransfers(page,id,post,revision) {
  const {field,cards} = selectors(page);
  const warmup=5, samples=30, ms=[];
  const path='plan/coverage.md';
  for (let i=0;i<warmup+samples;i++) {
    const content=('Revision '+i+'\n').padEnd(4096,'x');
    await field('picker').setInputFiles(picked('coverage.md',content));
    const replace=action(cards,'Replace');
    await replace.waitFor();
    const elapsed=await replace.evaluate((button,text)=>new Promise((resolve,reject)=>{
      const timer=setTimeout(()=>{watch.disconnect();reject(Error('File render deadline'))},15000);
      const watch=new MutationObserver(()=>{
        if (document.querySelector('.file-transfer') ||
            document.querySelector('.file-notice')?.textContent!=='Uploaded plan/coverage.md.' ||
            document.querySelector('#lifecycle-content')?.value!==text) return;
        const total=performance.now()-start;
        clearTimeout(timer);
        watch.disconnect();
        resolve(total);
      });
      watch.observe(document.querySelector('#board'),{subtree:true,childList:true});
      const start=performance.now();
      button.click();
    }),content);
    if (i>=warmup) ms.push(Math.round(elapsed*10)/10);
  }
  const current=revision+warmup+samples;
  assert.equal((await post('vroom.read',{id})).revision,current);
  assert.equal((await post('vroom.read',{id,path,revision:current})).bytes,4096);
  const sorted=ms.toSorted((a,b)=>a-b);
  const percentile=p=>sorted[Math.ceil(samples*p)-1];
  console.log('Lifecycle file benchmark',JSON.stringify({platform:process.platform,arch:process.arch,
    browser:page.context().browser().version(),warmup,samples,bytes:4096,
    p50Ms:percentile(.5),p95Ms:percentile(.95),p99Ms:percentile(.99),ms}));
}
