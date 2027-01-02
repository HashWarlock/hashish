import assert from 'node:assert/strict';
import {spawnSync} from 'node:child_process';
import {existsSync, readFileSync, symlinkSync} from 'node:fs';
import {join,resolve} from 'node:path';
import test from 'node:test';
import {git,project,scenarios} from './git-review-fixture.mjs';

const reviewer=resolve(process.env.VROOM_REVIEWER || (process.platform==='win32'?'bin/git-review.exe':'bin/git-review'));
const fixture=JSON.parse(readFileSync(new URL('../../hashish/internal/roomgit/testdata/pi-git.json',import.meta.url),'utf8'));
function request(env,q,denied=false,extra={}) {
  const child=spawnSync(reviewer,[env.mount,git,JSON.stringify(q)],{
    encoding:'utf8',timeout:60000,maxBuffer:4*1024*1024,env:{...process.env,...extra},
  });
  if(child.error) throw child.error;
  assert.equal(child.status,denied?2:0,JSON.stringify([q,child.stderr,child.stdout.slice(0,150)]));
  if(denied) {
    assert.equal(child.stderr.trim(),'Review unavailable');
    assert.equal(child.stdout,'');
    return;
  }
  assert.equal(child.stderr,'');
  const body=JSON.parse(child.stdout);
  if(q.op==='stack'){
    assert.equal(body.root,'/project');
    assert.match(body.review,/^sha256:[0-9a-f]{64}$/);
    for (const row of body.revisions) if(row.kind==='working') assert.ok(row.at>0);
  }
  return body;
}

test('native V host matches the pinned Pi backend over complete Git histories',async()=>{
  assert.equal(fixture.revision,'24110871cb139a4a4cfb77fcec32cc6ceb147708');
  const rows=await scenarios((env,q,review)=>request(env,{...q,review:review||''}));
  assert.equal(rows.length,36);
  rows.forEach((row,index)=>assert.deepEqual(row,fixture.rows[index],row.label));
});

const stack={op:'stack'};
const work=review=>({op:'files',review,from:'working',to:'working'});
const patch=(review,path='note.md')=>({...work(review),op:'patch',path});

test('queued patches recheck permission and grant generation before dispatch',async()=>project(env=>{
  env.put('note.md','one\n');
  env.commit('Initial');
  env.put('note.md','two\n');
  const {review}=request(env,stack);
  const queued={...patch(review),op:'queued'};
  const expected=request(env,patch(review));
  assert.deepEqual(request(env,queued),expected);
  for(const mode of ['dismissed','expired','removed','denied','rotate','tools','moved','unreadable'])
    request(env,{...queued,mode,after:1},true);
  assert.deepEqual(request(env,queued),expected);
}));

test('review permission, principal, grant generation and branch are all live',async()=>project(env=>{
  env.put('note.md','one\n');
  const first=env.commit('Initial');
  env.put('note.md','two\n');
  const {review}=request(env,stack);
  assert.match(request(env,patch(review)).text,/\+two\n/);
  for(const mode of ['disabled','removed','unreadable','expired','denied','moved']) {
    request(env,{...stack,mode},true);
    request(env,{...patch(review),mode},true);
  }
  for(const mode of ['expired','removed','denied','rotate','tools','moved'])
    request(env,{...patch(review),mode,after:5},true);
  for(const scope of [{mode:'rotate'},{person:'someone-else'},{product:'other'},
    {room:'13c6148a-a23a-4c5c-a348-14c29fe57315'},{machine:'other'}])
    request(env,{...work(review),...scope},true);
  for(const span of [{from:'--output=outside'},{from:'abcdef12'},{to:'HEAD'},
    {to:first},{from:'0'.repeat(40)},{from:first.slice(0,7)},{review:''}])
    request(env,{...work(review),...span},true);
  env.command('switch','-qc','another');
  request(env,patch(review),true);
  const updated=request(env,stack);
  assert.notEqual(updated.review,review);
  env.commit('Commit after selection');
  request(env,work(updated.review),true);
  assert.equal(existsSync(join(env.root,'outside')),false);
}));

test('metadata and patch responses omit private paths and credential-like content',async()=>project(env=>{
  env.put('note.md','hello\n');
  env.put('.env','private_value\n');
  env.commit('Base');
  env.put('note.md','Authorization: Bearer discarded-example-value\n');
  env.put('.env','new private_value\n');
  env.put('.ssh/settings','sensitive\n');
  env.put('allowed.txt','ok\n');
  const {review}=request(env,stack);
  assert.deepEqual(request(env,work(review)).files.map(f=>f.path),['allowed.txt','note.md']);
  for(const path of ['note.md','.env','.ssh/settings','../outside','/project/note.md',
    'allowed.txt/../note.md','*','./note.md','.git/config','not-changed','']) {
    request(env,patch(review,path),true);
  }
  request(env,{...work(review),folder:'..'},true);
  request(env,{...stack,root:'/'},true);
  request(env,{...stack,root:'/project/..'},true);
  env.command('mv','.env','renamed.txt');
  const next=request(env,stack).review;
  assert.ok(!request(env,work(next)).files.some(row=>row.path==='renamed.txt'));
  request(env,patch(next,'renamed.txt'),true);
  env.put('renamed.txt','private_value\n');
  const exact=request(env,stack).review;
  request(env,patch(exact,'renamed.txt'),true);
  env.commit('Authorization: Bearer discarded-example-value');
  request(env,stack,true);
}));

test('root discovery cannot escape through links or Git indirection',async()=>project(env=>{
  env.put('note.md','hello\n');
  env.commit('Base');
  env.put('nested/child.txt','child\n');
  env.put('linked/.git','gitdir: ../.git\n');
  request(env,{...stack,root:'/project/nested'},true);
  request(env,{...stack,root:'/project/linked'},true);
  if(process.platform!=='win32') {
    symlinkSync(env.root,join(env.root,'jump'));
    request(env,{...stack,root:'/project/jump'},true);
    symlinkSync('../unavailable',join(env.root,'link'));
    const {review}=request(env,stack);
    request(env,patch(review,'link'),true);
  }
}));

test('no external filters, text converters, inherited Git routing or optional index writes',async()=>project(env=>{
  env.put('note.md','one\n');
  env.commit('Base');
  const sentinel=join(env.root,'callback');
  env.put('.gitattributes','*.md filter=review diff=review\n');
  for(const key of ['filter.review.clean','filter.review.smudge','filter.review.process',
    'diff.review.command','diff.review.textconv','core.fsmonitor'])
    env.command('config',key,'echo invoked >> callback');
  env.command('config','filter.review.required','true');
  env.put('note.md','two longer\n');
  const index=join(env.root,'.git','index');
  const saved=readFileSync(index);
  const hostile={GIT_DIR:'missing',GIT_WORK_TREE:'/wrong',GIT_EXTERNAL_DIFF:'missing',
    GIT_CONFIG_COUNT:'1',GIT_CONFIG_KEY_0:'core.bare',GIT_CONFIG_VALUE_0:'true'};
  const {review}=request(env,stack,false,hostile);
  assert.match(request(env,patch(review),false,hostile).text,/\+two longer/);
  assert.equal(existsSync(sentinel),false);
  assert.deepEqual(readFileSync(index),saved);
  assert.equal(existsSync(index+'.lock'),false);
  env.command('config','include.path','../other.config');
  request(env,stack,true);
}));

test('literal paths, deletion, line-safe patch limit and binary counts',async()=>project(env=>{
  env.put('gone.md','gone\n');
  env.put('metadata.bin',Buffer.from([1,0,2]));
  env.commit('Initial');
  env.command('rm','-q','gone.md');
  env.put('metadata.bin',Buffer.from([1,0,3]));
  env.put('large.txt','étiquette file\n'.repeat(70000));
  env.put('-dash.txt','dash\n');
  const {review}=request(env,stack);
  const response=request(env,work(review));
  const rows=Object.fromEntries(response.files.map(f=>[f.path,f]));
  assert.equal(rows['gone.md'].status,'deleted');
  assert.equal(rows['metadata.bin'].binary,true);
  assert.equal(rows['large.txt'].additions,0);
  assert.match(request(env,patch(review,'-dash.txt')).text,/\+dash/);
  const long=request(env,patch(review,'large.txt'));
  assert.equal(long.cut,true);
  assert.ok(Buffer.byteLength(long.text)<=1048576);
  assert.ok(long.text.endsWith('+étiquette file\n'));
  assert.ok(!long.text.includes('�'));
}));

// Include the native host startup, authorization and every Git subprocess.
// Warmups are excluded. Repeat on a quiet host before comparing revisions.
if (process.env.VROOM_GIT_BENCH === '1') {
  test('measure a branch with one commit, working edits and an untracked file',async()=>project(env=>{
    env.put('note.md','Hold\n');
    env.commit('Baseline');
    env.command('switch','-qc','billing');
    env.put('note.md','Ready for review\n');
    const first=env.commit('Clear the billing check');
    env.put('note.md','Ready for review\nShip on Friday\n');
    env.put('changes.txt','Release notes\n');
    const {review}=request(env,stack);
    const direct={...patch(review),from:first};
    const inputs=[stack,{...work(review),from:first},direct,{...direct,op:'queued'}];
    const samples={stack:[],files:[],patch:[],queued:[]};
    const warmups=2, trials=20;
    for(let i=-warmups;i<trials;i++) {
      let reference;
      for(const q of inputs) {
        const start=process.hrtime.bigint();
        const result=request(env,q);
        const us=Math.round(Number(process.hrtime.bigint()-start)/1e3);
        assert.ok(Number.isSafeInteger(us) && us>0);
        if(q.op==='stack') {
          assert.equal(result.review,review);
          assert.equal(result.revisions[1].revision,first);
        } else if(q.op==='files') {
          assert.deepEqual(result.files.map(f=>[f.path,f.additions,f.deletions]),
            [['changes.txt',1,0],['note.md',2,1]]);
        } else if(q.op==='patch') {
          assert.match(result.text,/\+Ship on Friday\n/);
          reference=result;
        } else assert.deepEqual(result,reference);
        if(i>=0) samples[q.op].push(us);
      }
    }
    console.log('Git review samples '+JSON.stringify({warmups,trials,unit:'us',samples}));
  }));
}

async function discussion(run) {
  return project(env=>{
    env.put('a.txt','one\ntwo\n');
    env.commit('Base');
    env.command('switch','-qc','topic');
    env.put('a.txt','one\n2\nthree\n');
    env.commit('Change');
    env.put('a.txt','one\n2\nthree\nfour\n');
    const anchor={op:'comment',path:'a.txt',side:'new',line:2,end_line:3,body:'Check'};
    return run(env,anchor);
  });
}

test('review comments survive restarts with a shared anchor and a stable thread',async()=>discussion((env,anchor)=>{
  const stack=request(env,{op:'repository'});
  assert.equal(stack.kind,'repository');
  const {review,revisions}=stack.stack;
  const start=request(env,{...anchor,agent:true});
  const reply=request(env,{op:'reply',comment:start,body:'First'});
  const nested=request(env,{op:'reply',agent:true,comment:reply,body:'Next'});
  const draft=request(env,{...anchor,from:'working',to:'working',review,
    quote:['four'],line:4,end_line:2,body:'Line four'});
  const rows=request(env,{op:'list'});
  assert.deepEqual(rows.map(c=>[c.comment,c.parent,c.author.kind,c.state]),[
    [start,'','agent','open'],[reply,start,'person','draft'],
    [nested,start,'agent','open'],[draft,'','person','draft']]);
  assert.deepEqual(rows[0].anchor.quote,['2','three']);
  assert.deepEqual(rows[0].anchor.range,{from:revisions.at(-1).revision,to:'working'});
  assert.deepEqual(rows[2].anchor,rows[0].anchor);
  assert.equal(rows[3].anchor.end_line,4);
  assert.ok(rows.every((r,i)=>i===0||r.at>rows[i-1].at));
  assert.ok(!JSON.stringify(rows).includes(env.mount));
  request(env,{op:'resolve',comment:nested,resolved:true});
  assert.deepEqual(request(env,{op:'list'}).map(c=>c.state),['resolved','draft','resolved','draft']);
  request(env,{op:'edit',agent:true,comment:start,body:'Ready'});
  assert.equal(request(env,{op:'list'})[0].body,'Ready');
  request(env,{op:'remove',agent:true,comment:start});
  assert.deepEqual(request(env,{op:'list'}).map(c=>c.comment),[draft]);
}));

test('comment reads, writes and queue commits require a fresh grant and a matching scope',async()=>discussion((env,anchor)=>{
  const id=request(env,anchor);
  const list={op:'list'};
  const edit={op:'edit',comment:id,body:'Do not commit'};
  for(const mode of ['removed','expired','denied','unreadable','moved','no-author','disabled']){
    request(env,{...list,mode},true);
    request(env,{...edit,mode},true);
  }
  for(const mode of ['rotate','removed','tools','agent','moved','expired']){
    request(env,{...list,mode,after:3},true);
    request(env,{...edit,mode,after:3},true);
  }
  assert.equal(request(env,list)[0].body,'Check');
  for(const scope of [{product:'shop'},{room:'87ea42c1-c4ba-4309-9ab5-8104afec5cc8'}]){
    assert.deepEqual(request(env,{...list,...scope}),[]);
    request(env,{...edit,...scope},true);
  }
  const ben=request(env,{...anchor,person:'ben',body:'Separate'});
  const send={op:'send',request:'review-1'};
  request(env,{...send,mode:'no-model'},true);
  request(env,{...send,resume:true,mode:'no-context'},true);
  request(env,{...send,resume:true,agent:true},true);
  assert.deepEqual(request(env,list).map(r=>r.state),['draft','draft']);
  assert.equal(request(env,{...send,resume:true}),1);
  assert.equal(request(env,{...send,resume:true}),1);
  assert.deepEqual(request(env,list).map(r=>[r.comment,r.state]),[[id,'open'],[ben,'draft']]);
}));

test('comment quotes reject stale selections, unsafe paths, secret text and oversized drafts',async()=>discussion((env,anchor)=>{
  const {review}=request(env,stack);
  for(const invalid of [{path:'../a.txt'},{path:'/a.txt'},{path:'a//b'},{path:'.git/config'},
    {path:'.env',quote:['supplied']},{line:99},{line:0},{side:'outside'},{quote:['a'.repeat(4001)]},
    {quote:Array(51).fill('x')},{body:''},{body:'a'.repeat(8001)},
    {from:'working',to:'working',review:'stale'},{from:'HEAD',to:'working',review}]){
    request(env,{...anchor,...invalid},true);
  }
  if(process.platform!=='win32'){
    symlinkSync('a.txt',join(env.root,'other.txt'));
    request(env,{...anchor,path:'other.txt'},true);
  }
  env.put('secrets.txt','Authorization: Bearer example-test-token-0123456789\n');
  request(env,{...anchor,path:'secrets.txt',line:1,end_line:1},true);
  assert.deepEqual(request(env,{op:'list'}),[]);
}));
